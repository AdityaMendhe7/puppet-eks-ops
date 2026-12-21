# Puppet + EKS Operations Platform

A production-oriented DevOps portfolio project: provision AWS infrastructure with Terraform, deliver a container through GitHub Actions and ECR, run it on EKS, and reconcile an EC2 operations host with Puppet.

## Architecture

```mermaid
flowchart LR
  Dev[Developer] --> GH[GitHub Actions]
  GH -->|OIDC + image push| ECR[Private ECR]
  Operator[Operator] -->|restricted API access| EKS[EKS control plane]
  EKS --> Nodes[Private managed nodes]
  Nodes -->|pull image| ECR
  Nodes --> App[Release API pods]
  Operator -->|Session Manager| Ops[Private EC2 operations host]
  Ops --> Puppet[Puppet local catalog + systemd timer]
  Puppet --> Exporter[Local node exporter / auditd / chrony / journal policy]
  EKS --> Logs[CloudWatch control plane logs]
```

Two Availability Zones contain private subnets for workers and the operations host. A shared NAT gateway provides outbound access. The operations host has no inbound rules and is accessed through Systems Manager. Puppet owns its OS configuration; EKS manages worker lifecycle. The API is a small stateless release metadata service with health, readiness and Prometheus endpoints.

## What is included

| Area | Implementation |
| --- | --- |
| Infrastructure | VPC, routing, NAT, EKS managed nodes, IAM, ECR, SSM host, CloudWatch logs and status alarm |
| Puppet | Idempotent package, file and service resources; systemd reconciliation every 30 minutes; local exporter, audit and time services |
| Delivery | Docker image running as nonroot, GitHub Actions build and OIDC publishing, immutable commit tags |
| Kubernetes | Two replicas, rolling updates, probes, resource limits, restricted pod security, disruption budget and topology spreading |
| Operations | Deployment and rollback commands, drift exercise, troubleshooting and teardown below |
| State | Optional versioned, encrypted S3 backend with native lock files |

This is a portfolio reference architecture. A single NAT gateway and single operations host are cost conscious choices and introduce availability dependencies. The service is internal by default. Before a public production launch, add authenticated ingress, application telemetry collection and alert routing, network policies, recovery exercises, and organization specific security controls. The CloudWatch alarm has no notification action until you attach an SNS topic or other action.

## Prerequisites

- AWS account with permission to create the listed resources and pass IAM roles; AWS CLI credentials configured for the intended account.
- Terraform 1.10 or newer, Docker, kubectl compatible with the cluster, and Bash.
- For Session Manager shell access, the AWS Session Manager plugin.
- A public IPv4 CIDR for the operator and an EKS version in standard support in the chosen region. Check the [EKS version calendar](https://docs.aws.amazon.com/eks/latest/userguide/kubernetes-versions.html).

**Cost:** EKS control plane, EC2 instances, EBS, NAT gateway and traffic, public IPv4, ECR and CloudWatch incur charges. Review the AWS pricing calculator for your region before applying. Tear down the environment when finished.

## Provision

Work from this project directory. First confirm your AWS identity:

```bash
aws sts get-caller-identity
cp infra/terraform.tfvars.example infra/terraform.tfvars
```

Edit `infra/terraform.tfvars`: replace the example CIDR with your public IPv4 `/32`, choose the region and supported Kubernetes version, and use a unique name for each environment.

### Remote state (recommended)

Create the backend bucket separately. Choose a globally unique bucket name. The bootstrap state itself starts locally; store it securely and migrate it to an independently managed backend for team use.

```bash
terraform -chdir=state-bootstrap init
terraform -chdir=state-bootstrap apply -var='bucket_name=REPLACE-UNIQUE-BUCKET' -var='region=us-east-1'
cp infra/backend.tf.example infra/backend.tf
cp infra/backend.hcl.example infra/backend.hcl
```

Edit `infra/backend.hcl` to match the bucket and region. Keep state and backend configuration out of Git. If the infrastructure already has local state, use `terraform -chdir=infra init -migrate-state` instead of a fresh initialization and review the migration prompt. Backend access needs S3 state object read/write and lock object read/write/delete permissions. See [S3 backend locking](https://developer.hashicorp.com/terraform/language/backend/s3).

### Create infrastructure

```bash
terraform -chdir=infra init
terraform -chdir=infra plan -out=deploy.tfplan
terraform -chdir=infra apply deploy.tfplan
aws eks update-kubeconfig --region "$(terraform -chdir=infra output -raw region)" --name "$(terraform -chdir=infra output -raw cluster_name)"
```

The principal that creates the cluster receives initial cluster administrator access. Grant other operators appropriate EKS access entries before sharing the environment. Restrict access to saved plans and state. Commit the generated `.terraform.lock.hcl` files when establishing the repository.

## Deliver the application

### GitHub Actions

Create the GitHub Actions OIDC identity provider in your AWS account if it does not exist: provider URL `https://token.actions.githubusercontent.com`, audience `sts.amazonaws.com`. Set `github_oidc_provider_arn` and `github_repository` (`owner/repository`) in `infra/terraform.tfvars`, then review and apply the Terraform plan. The publishing role trusts only that repository's `main` branch.

In GitHub repository **Settings → Secrets and variables → Actions → Variables**, set:

| Variable | Value |
| --- | --- |
| `AWS_ROLE_ARN` | `terraform -chdir=infra output -raw publisher_role_arn` |
| `AWS_REGION` | Terraform region output |
| `ECR_URL` | Terraform `ecr_url` output |

Push this directory as the root of a GitHub repository. Pull requests build the image; pushes to `main` build and publish it under the full commit SHA. Re-running a successful publish for the same SHA may fail because tags are immutable. Deploy the published SHA using the command below from an authorized operator machine. The workflow does not automatically deploy to the cluster.

### Deploy a published image

```bash
ECR_URL=$(terraform -chdir=infra output -raw ecr_url)
SHA=REPLACE_WITH_FULL_40_CHARACTER_COMMIT_SHA
bash scripts/deploy.sh "$ECR_URL:$SHA"
kubectl -n release-ops get pods,svc
kubectl -n release-ops port-forward service/release-api 8080:80
```

Open `http://localhost:8080/`, `/readyz`, or `/metrics` in another terminal. The service is a ClusterIP and has no public load balancer.

For a local image build, authenticate Docker to ECR and push a unique full commit SHA before deploying. Run these commands from the standalone repository root:

```bash
REGION=$(terraform -chdir=infra output -raw region)
ECR_URL=$(terraform -chdir=infra output -raw ecr_url)
SHA=$(git rev-parse HEAD)
REGISTRY=${ECR_URL%%/*}
aws ecr get-login-password --region "$REGION" | docker login --username AWS --password-stdin "$REGISTRY"
docker build --platform linux/amd64 -t "$ECR_URL:$SHA" app
docker push "$ECR_URL:$SHA"
bash scripts/deploy.sh "$ECR_URL:$SHA"
```

The ECR lifecycle policy retains the latest 30 images. Keep a record of deployed and rollback images and adjust retention before older releases expire.

## Puppet operations

Connect without opening SSH:

```bash
INSTANCE=$(terraform -chdir=infra output -raw ops_instance_id)
REGION=$(terraform -chdir=infra output -raw region)
aws ssm start-session --region "$REGION" --target "$INSTANCE"
```

On the host:

```bash
sudo systemctl status puppet-ops.timer
sudo journalctl -u puppet-ops.service --no-pager -n 80
sudo /usr/bin/puppet apply --noop /etc/puppet-ops/site.pp
sudo systemctl start puppet-ops.service
sudo systemctl status prometheus-node-exporter chrony auditd
```

To demonstrate drift, change the journal retention file on the host, then start `puppet-ops.service` and inspect the restored content and journal. The timer also repairs drift on its next run. The exporter listens on loopback port 9100; no public metrics endpoint is exposed. Puppet runs in standalone mode using [puppet apply](https://help.puppet.com/core/current/content/puppetcore/Markdown/apply.htm). The initial manifest is embedded in EC2 user data. Changing `puppet/site.pp` changes user data and Terraform will replace the host; review the plan and preserve any needed logs before applying. For long lived fleets, use a Puppet server or a versioned artifact distribution mechanism for in place updates.

## Runbooks

### Failed deployment

```bash
kubectl -n release-ops rollout status deployment/release-api
kubectl -n release-ops get pods
kubectl -n release-ops describe pod POD_NAME
kubectl -n release-ops logs deployment/release-api --all-pods=true
kubectl -n release-ops rollout history deployment/release-api
kubectl -n release-ops rollout undo deployment/release-api
kubectl -n release-ops rollout status deployment/release-api --timeout=180s
```

For `ImagePullBackOff`, check the image tag exists in ECR, node IAM permissions and private subnet outbound routing. For failed readiness, inspect pod logs and probe responses. After rollback, record the restored image and update the deployment source or next release to avoid reintroducing the failure.

### Host configuration failure

Check `journalctl -u puppet-ops.service`, then run `sudo /usr/bin/puppet apply --noop /etc/puppet-ops/site.pp`. Check package repository access through NAT and service logs. If SSM is offline, inspect EC2 status checks, instance profile and outbound connectivity. Bootstrap logs are in `/var/log/cloud-init-output.log` when host access is available.

### Cluster access

Check the AWS identity, region, EKS access entry and the operator's current public IP against `admin_cidrs`. Update the CIDR through Terraform when your IP changes. Control plane logs are under `/aws/eks/CLUSTER_NAME/cluster` in CloudWatch.

## Teardown

Remove any additional Kubernetes resources that create AWS load balancers before destroying infrastructure. Review the destroy plan and confirm only the intended environment is targeted:

```bash
kubectl delete namespace release-ops
terraform -chdir=infra plan -destroy -out=destroy.tfplan
terraform -chdir=infra apply destroy.tfplan
```

ECR repositories containing images cannot be destroyed by default. After confirming the repository is disposable, delete its images or repository explicitly, then recreate the destroy plan. The state bucket is separate and protected by `prevent_destroy`; retain it until its state and versions have been safely retired. Check AWS billing and remaining resources after teardown.

## Resume and interview notes

After deploying and demonstrating the system, describe the work accurately:

> Built a Terraform provisioned AWS EKS platform with private worker nodes, an OIDC authenticated ECR delivery pipeline, and Puppet driven EC2 configuration reconciliation. Implemented Kubernetes rolling deployments, health probes, resource controls and rollback runbooks.

Be ready to explain why Puppet manages the host while Kubernetes manages containers, how the OIDC trust is scoped, how a failed rollout is diagnosed, and how you would replace the shared NAT and single host for higher availability.
