# Puppet + EKS Operations Platform

A DevOps portfolio platform that provisions private AWS infrastructure with Terraform, runs a containerized Release API on EKS, reconciles an EC2 operations host with Puppet, and collects metrics and traces with an open-source observability stack.

## Project overview

The Release API exposes health, readiness and metrics endpoints. Kubernetes manages its rolling deployments and CPU autoscaling. Puppet maintains the operations host and repairs configuration drift. Grafana Alloy collects application and node telemetry for Prometheus and Tempo, with dashboards in Grafana.

- **Infrastructure** — Terraform provisions the VPC, EKS, ECR, IAM roles and private operations host.
- **Delivery** — GitHub Actions builds the Docker image. Optional OIDC publishing pushes immutable commit tags to ECR. The verified deployment used a direct ECR push.
- **Operations** — Puppet runs on a systemd timer, Kubernetes manages replicas, and Prometheus evaluates alert rules.
- **Evidence** — The [live verification record](#live-verification-record) lists the checks performed on the Sydney development cluster.

### Grafana screenshots

These screenshots use the repository's dashboard in a local Grafana demo with synthetic Prometheus metrics. They illustrate the panels and are separate from the [live verification results](#live-verification-record).

![Grafana application panels with synthetic request, error, latency and replica metrics](docs/images/grafana-application-demo.png)

![Grafana infrastructure panels with synthetic node and Puppet host metrics](docs/images/grafana-infrastructure-demo.png)

### Grafana dashboard

The [Release Operations dashboard](observability/dashboards/release-ops.json) includes request rate, server error rate, p95 latency, HPA replicas, node CPU and memory, and Puppet host availability. The error-rate panel has no samples when no 5xx responses have been recorded. The [live verification record](#live-verification-record) confirms the dashboard was provisioned and telemetry was received.

### Explore the code

| Directory | What to inspect |
| --- | --- |
| [infra](infra) | Terraform networking, EKS, IAM, ECR and SSM |
| [puppet](puppet) | Host configuration and private metrics proxy |
| [app](app) | Release API, Dockerfile and OpenTelemetry instrumentation |
| [k8s](k8s) | Deployment, probes, HPA and optional scaling resources |
| [observability](observability) | Alloy configuration, Helm values, dashboards and alert rules |
| [scripts](scripts) | Deployment, installation, verification and teardown |

## Architecture

```mermaid
flowchart LR
  Dev[Developer] --> GH[GitHub Actions]
  GH -->|Optional OIDC image push| ECR[Private ECR]
  Operator[Operator] -->|restricted API access| EKS[EKS control plane]
  EKS --> Nodes[Private managed nodes]
  Nodes -->|pull image| ECR
  Nodes --> App[Release API pods]
  Operator -->|Session Manager| Ops[Private EC2 operations host]
  Ops --> Puppet[Puppet local catalog + systemd timer]
  Puppet --> Exporter[Local node exporter / auditd / chrony / journal policy]
  EKS --> Logs[CloudWatch control plane logs]
  App -->|OTLP and metrics| Alloy[Grafana Alloy]
  Nodes -->|Node metrics| Alloy
  Exporter -->|Private metrics proxy| Alloy
  Alloy -->|Remote write| Prom[Prometheus]
  Alloy -->|Traces| Tempo[Tempo]
  Grafana --> Prom
  Grafana --> Tempo
```

Two Availability Zones contain private subnets for workers and the operations host. A shared NAT gateway provides outbound access. The operations host is accessed through Systems Manager and permits private metrics access from the EKS cluster security group. Puppet owns its OS configuration; EKS manages worker lifecycle.

## What is included

| Area | Implementation |
| --- | --- |
| Infrastructure | VPC, routing, NAT, EKS managed nodes, IAM, ECR, SSM host, CloudWatch logs and status alarm |
| Puppet | Idempotent package, file and service resources; systemd reconciliation every 30 minutes; local exporter, audit and time services |
| Delivery | Docker image running as nonroot, GitHub Actions build and OIDC publishing, immutable commit tags |
| Kubernetes | Two replicas, rolling updates, probes, resource limits, restricted pod security, disruption budget and topology spreading |
| Operations | Deployment and rollback commands, drift exercise, troubleshooting and teardown below |
| State | Optional versioned, encrypted S3 backend with native lock files |

This is a portfolio reference architecture. A single NAT gateway and single operations host introduce availability dependencies. The service is internal by default. Before a public production launch, add authenticated ingress, alert routing, network policies, recovery exercises, and organization specific security controls. Monitoring storage is ephemeral by default. The CloudWatch alarm has no notification action until you attach an SNS topic or other action.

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

Push this directory as the root of a GitHub repository. Pull requests build the image; pushes to `main` build and publish it under the full commit SHA when all three AWS variables are configured. Until then, the publishing job is skipped and the build summary explains how to enable it. Re-running a successful publish for the same SHA may fail because tags are immutable. Deploy the published SHA using the command below from an authorized operator machine. The workflow does not automatically deploy to the cluster.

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
docker buildx build --platform linux/amd64 --provenance=false --sbom=false \
  --push -t "$ECR_URL:$SHA" app
bash scripts/deploy.sh "$ECR_URL:$SHA"
```

This example publishes a single Linux AMD64 image. The build disables attestations for this simple publishing path. For production, retain and verify provenance using a registry and deployment process that supports image indexes. If the tag already exists, use a new commit SHA because the repository has immutable tags.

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

If Phase 2 is installed, follow its teardown procedure first. Then follow the Phase 1 teardown procedure before deleting the namespace or cluster.

Remove any additional Kubernetes resources that create AWS load balancers before destroying infrastructure. Review the destroy plan and confirm only the intended environment is targeted:

```bash
kubectl delete namespace release-ops
terraform -chdir=infra plan -destroy -out=destroy.tfplan
terraform -chdir=infra apply destroy.tfplan
```

ECR repositories containing images cannot be destroyed by default. After confirming the repository is disposable, delete its images or repository explicitly, then recreate the destroy plan. The state bucket is separate and protected by `prevent_destroy`; retain it until its state and versions have been safely retired. Check AWS billing and remaining resources after teardown.

## Phase roadmap

| Phase | Scope | Status |
| --- | --- | --- |
| 1 | Scaling and load balancing | Implemented, scaling controllers verified |
| 2 | OpenTelemetry, Alloy, Prometheus, Grafana and Tempo | Deployed and verified |
| 3 | WireGuard and private access | Planned |
| 4 | Puppet roles, Linux hardening and Packer | Planned |
| 5 | CodePipeline and CodeBuild | Planned |
| 6 | GPU workloads on EKS and EC2 | Planned |
| 7 | Lambda and cost automation | Planned |
| 8 | Incident drills and final documentation | Planned |

## Phase 1 — Scaling and load balancing

```mermaid
flowchart LR
  Client --> ALB[Optional public ALB]
  VPCClient[VPC client] --> NLB[Optional internal NLB]
  ALB --> Service[Release API service]
  NLB --> Pods[Release API pods]
  Service --> Pods
  Metrics[Metrics server] --> HPA[CPU HPA]
  HPA --> Pods
  Pods -->|Pending pods| CA[Cluster Autoscaler]
  CA --> ASG[Worker group]
  Controller[AWS Load Balancer Controller] --> ALB
  Controller --> NLB
```

The HPA targets 60% of requested CPU with 2 to 12 replicas. Cluster Autoscaler discovers the managed node group's Auto Scaling group and can add workers when pods cannot be scheduled. Terraform leaves the desired worker count to the autoscaler. The sample uses IRSA roles scoped to the controller service accounts and restricts scaling permissions to the tagged group.

An ALB handles HTTP routing and supports TLS termination with an ACM certificate in the cluster region. This example uses pod IP targets and an HTTP health check on `/healthz`. Without a certificate the opt-in ALB listens on HTTP and limits inbound access to `admin_cidrs`. For HTTPS, set `alb_domain` and `alb_certificate_arn`, then point DNS at the ALB. The HTTP listener redirects to HTTPS.

An NLB handles TCP traffic and can serve clients that need a stable network endpoint. The optional NLB is internal, uses pod IP targets and checks `/healthz` over HTTP. Its source range is the VPC CIDR. Reach it from the VPC, for example through the SSM operations host.

### Install

Use Terraform, AWS CLI, Helm 3, kubectl and Python 3. Start with the provisioning and application deployment instructions above. The example targets Kubernetes 1.35 and Cluster Autoscaler 1.35. Check the [autoscaler compatibility guidance](https://github.com/kubernetes/autoscaler/tree/master/cluster-autoscaler) before changing Kubernetes versions. For another minor version, set `CA_IMAGE_TAG` to a published matching autoscaler image tag when running the install script.

In `infra/terraform.tfvars`, enable only the options you intend to use. The defaults keep extra workers and both load balancers off.

```hcl
enable_cluster_scale_out = true
enable_alb               = true
enable_nlb               = true
```

```bash
terraform -chdir=infra fmt -check -recursive
terraform -chdir=infra validate
terraform -chdir=infra plan -out=phase1.tfplan
terraform -chdir=infra apply phase1.tfplan
aws eks update-kubeconfig --region "$(terraform -chdir=infra output -raw region)" --name "$(terraform -chdir=infra output -raw cluster_name)"
bash scripts/install-phase1.sh
```

The install script checks the current cluster endpoint, installs pinned Helm charts and applies the HPA. It creates the ingress and TCP service for enabled options. To turn either off, delete its Kubernetes resource and wait for AWS to remove the load balancer before disabling the option. Existing installations of these controllers need a migration plan to avoid conflicting Helm releases. Review [controller upgrade instructions](https://kubernetes-sigs.github.io/aws-load-balancer-controller/latest/deploy/installation/) when upgrading chart versions or CRDs.

The controller IAM policy is vendored from the [v3.8.0 upstream release](https://github.com/kubernetes-sigs/aws-load-balancer-controller/blob/v3.8.0/docs/install/iam_policy.json). Update the policy and chart together. Keep an existing cluster on its current supported version when upgrading this project.

### Verification

Run these commands after deploying the release API and installing Phase 1.

```bash
kubectl -n kube-system rollout status deployment/metrics-server
kubectl -n kube-system get deployments
kubectl -n release-ops get hpa,pods,svc,ingress
kubectl -n release-ops top pods
kubectl -n kube-system logs deployment/cluster-autoscaler-aws-cluster-autoscaler --tail=80
```

Expected results include available controller deployments, CPU values from `top`, and an HPA with a CPU target of 60%. Enabled load balancers should eventually show hostnames in the ingress or service output. Check controller logs if the address stays pending.

```bash
kubectl -n kube-system logs deployment/aws-load-balancer-controller --tail=80
kubectl -n release-ops get ingress release-api
kubectl -n release-ops get service release-api-tcp
```

For a CPU exercise, install [hey](https://github.com/rakyll/hey) and use the ALB URL when enabled. Alternatively, port-forward the service and use `http://localhost:8080/`. Port forwarding selects one pod and may not produce enough average CPU to scale. Temporarily lower the target for the exercise and restore it afterward.

```bash
kubectl -n release-ops patch hpa release-api --type merge -p '{"spec":{"metrics":[{"type":"Resource","resource":{"name":"cpu","target":{"type":"Utilization","averageUtilization":1}}}]}}'
# In another terminal, with port-forward running or using the ALB URL
hey -z 5m -c 100 http://localhost:8080/
kubectl -n release-ops get hpa -w
# Stop the watch, then restore the configured target
kubectl apply -f k8s/hpa.yaml
```

To demonstrate node scaling deterministically, enable worker scale-out and apply the CPU reservation workload. It requests one CPU per pod and runs four replicas. This exercise can launch two additional billable workers.

```bash
kubectl apply -f k8s/scale-test.yaml
kubectl -n release-ops get pods -l app=capacity-test -w
# In another terminal
kubectl get nodes
kubectl -n kube-system logs deployment/cluster-autoscaler-aws-cluster-autoscaler --tail=100
kubectl -n release-ops delete deployment capacity-test
kubectl get nodes -w
```

Expect pending pods when capacity is insufficient, followed by new ready nodes if EC2 capacity and quotas allow. After removing the workload, eligible empty nodes can scale in after the autoscaler delay. This may take more than ten minutes. HPA scale-in also waits for its five minute stabilization window.

Capture the HPA before and during load, node counts and autoscaler logs during scale-out and scale-in, and the ingress and TCP service hostnames when enabled. Record the actual results and timestamps.

### Cost and security

Illustrative US East pricing in USD, excluding traffic, taxes and discounts. Check the [EKS](https://aws.amazon.com/eks/pricing/), [EC2](https://aws.amazon.com/ec2/pricing/on-demand/), [ELB](https://aws.amazon.com/elasticloadbalancing/pricing/) and [VPC](https://aws.amazon.com/vpc/pricing/) pricing pages for current rates.

| Resource | Approximate hourly cost | Control |
| --- | --- | --- |
| EKS control plane | $0.10 in standard support | Destroy cluster when finished |
| Additional t3.medium worker | $0.0416 each plus EBS | `enable_cluster_scale_out` defaults to false |
| Public ALB | $0.0225 plus LCU and public IPv4 charges | `enable_alb` defaults to false |
| Internal NLB | $0.0225 plus NLCU charges | `enable_nlb` defaults to false |
| Existing NAT gateway | Hourly and per GB charges | Single gateway in the base infrastructure |

The public ALB uses the operator CIDRs. Prefer ACM and HTTPS for any sustained use. The NLB stays in private subnets. Kubernetes controllers use separate IAM roles. CPU autoscaling uses resource metrics.

### Phase 1 teardown

Remove the capacity test and load balancers while the controller is still running. The uninstall script waits for load balancer finalizers, removes the HPA and uninstalls the three Helm releases.

```bash
kubectl -n release-ops delete deployment capacity-test --ignore-not-found
bash scripts/uninstall-phase1.sh
kubectl -n release-ops get ingress,svc
kubectl get nodes
```

Confirm AWS has deleted the load balancers. If workers are still above two, wait for scale-in or use the EKS node group scaling configuration to return the desired size to two before reducing the maximum. Set all three options to false and review the Terraform plan. For full teardown, continue with the earlier Teardown section.

### Verification limits

Terraform formatting and validation passed. The autoscaler and load balancer controller charts rendered locally with example values. The development cluster's scaling controllers and Phase 2 monitoring were checked live. Optional load balancers and node scale-out require separate verification when enabled. The commands above describe the checks to run in another environment.

### Final cost check

- Confirm the ALB and NLB are absent in EC2 Load Balancers.
- Confirm the worker group, EC2 operations host, NAT gateway and associated Elastic IP are gone after full teardown.
- Check EBS volumes, CloudWatch logs, ECR images and the separately managed state bucket for retained charges.
- Review Cost Explorer after billing data arrives.

## Phase 2 — Observability

Grafana Alloy receives OpenTelemetry metrics and traces from the Release API and scrapes the API and EKS node exporters. Alloy writes metrics to Prometheus and traces to Tempo. Grafana provides the Release Operations dashboard and access to both data sources. Prometheus evaluates error-rate, crash-loop and node-readiness alert rules. Notification routing is not configured.

```mermaid
flowchart LR
  API[Release API] -->|OTLP HTTP| Alloy[Grafana Alloy]
  API -->|Prometheus scrape| Alloy
  Nodes[EKS node exporters] -->|Scrape| Alloy
  Ops[Puppet host exporter] -->|Private proxy| Alloy
  Alloy -->|Remote write| Prom[Prometheus]
  KSM[kube-state-metrics] -->|Scrape| Prom
  Alloy -->|OTLP gRPC| Tempo[Tempo]
  Grafana --> Prom
  Grafana --> Tempo
```

The Puppet host keeps its exporter on localhost. A systemd socket proxy exposes port 19100 to the EKS cluster security group. Systems Manager reapplies the Puppet manifest every 30 minutes. Set `enable_host_metrics = false` to omit the association and ingress rule.

### Install

Use the existing Terraform state and EKS context. Install Helm 3, Python 3, OpenSSL, AWS CLI and kubectl. Check available node capacity first. The monitoring components require additional CPU and memory, and may need more workers. Review your instance quotas and costs before enabling Phase 1 scale-out.

```bash
terraform -chdir=infra fmt -check -recursive
terraform -chdir=infra validate
terraform -chdir=infra plan -out=phase2.tfplan
# Review the plan before applying it
terraform -chdir=infra apply phase2.tfplan
bash scripts/install-phase2.sh
```

Deploy the new application image to enable OTLP. The GitHub Actions image workflow publishes the main commit when its AWS variables are configured. Use a checkout of that same commit for the manual build below. If the workflow published the tag, skip the build command.

```bash
REGION=$(terraform -chdir=infra output -raw region)
ECR_URL=$(terraform -chdir=infra output -raw ecr_url)
SHA=$(git rev-parse HEAD)
aws ecr get-login-password --region "$REGION" | docker login --username AWS --password-stdin "${ECR_URL%%/*}"
# Run only if this tag is missing from ECR
docker buildx build --platform linux/amd64 --provenance=false --sbom=false --push -t "$ECR_URL:$SHA" app
bash scripts/deploy.sh "$ECR_URL:$SHA"
```

The install script creates a random Grafana administrator password in the `grafana-admin` Kubernetes Secret. Grafana is internal and can be accessed through port forwarding.

```bash
kubectl -n monitoring get pods,svc
kubectl -n release-ops rollout status deployment/release-api
kubectl -n monitoring port-forward svc/grafana 3000:80
# In another terminal, retrieve the password
kubectl -n monitoring get secret grafana-admin -o jsonpath='{.data.admin-password}' | base64 -d
```

Open [Grafana](http://localhost:3000) and sign in as `admin`. Open the Release Operations dashboard. In Explore, select Tempo and search for service `release-api` after generating API traffic.

### Live verification record

On 2026-12-21, Phase 2 was deployed to the development EKS cluster in Sydney. The Release API image was published directly to ECR with tag `601af9885b63531a15eb50e92d3deb4599007720`. The GitHub Actions build passed and its publish job was skipped because the AWS workflow variables were unconfigured.

| Check | Observed result |
| --- | --- |
| Release API rollout | 2 of 2 replicas ready |
| Monitoring releases | Alloy, Prometheus, Grafana and Tempo ready |
| EKS node scrapes | 2 healthy nodes |
| Puppet host scrape | Healthy |
| Application telemetry | Request counter samples and 20 traces returned |
| HPA metrics | 2 current replicas |
| Grafana | Release Operations dashboard found by UID |
| Prometheus rules | ReleaseApiHighErrorRate, PodCrashLooping and NodeNotReady loaded |

This was a development verification with ephemeral monitoring storage. Alert notification routing and automated AWS image publishing remain unconfigured.

### Verification commands

```bash
kubectl -n monitoring get pods
kubectl -n release-ops get hpa,pods
kubectl -n monitoring port-forward svc/prometheus 9090:9090
# In another terminal
curl -fsS --get --data-urlencode 'query=release_http_requests_total' http://localhost:9090/api/v1/query
curl -fsS --get --data-urlencode 'query=up{job="eks-node"}' http://localhost:9090/api/v1/query
curl -fsS http://localhost:9090/api/v1/rules
```

Expect ready monitoring pods, request counter samples after an export interval, one healthy scrape per EKS node, and the three configured alert rules. If results are empty, check Alloy and application logs and generate requests. For the Puppet host, check `up{job="puppet-host"}` and the Systems Manager association execution status. If pods are pending, inspect `kubectl describe pod` for capacity or volume errors.

### Storage and cost

Prometheus retains up to six hours in an ephemeral volume by default. Tempo and Grafana also use ephemeral storage. To persist Prometheus, set `enable_prometheus_storage = true` in `infra/terraform.tfvars`, review and apply the plan, then rerun the install script. This adds the EBS CSI add-on and a 10 GiB encrypted gp3 volume. Budget roughly $0.002/hour for storage in Sydney, plus any provisioned performance charges. Check current [EBS pricing](https://aws.amazon.com/ebs/pricing/). Existing EKS, NAT and worker charges continue. Additional workers and load balancers remain separately controlled by Phase 1 options.

### Phase 2 teardown

Back up any data you need before uninstalling. The default command stops if it finds a Prometheus PVC. The explicit data deletion option removes the PVC and its backing volume under the configured Delete reclaim policy.

```bash
bash scripts/uninstall-phase2.sh
# Only when you intend to delete stored metrics
bash scripts/uninstall-phase2.sh --delete-data
kubectl -n monitoring get pvc
```

If storage was enabled, set `enable_prometheus_storage = false` and review the Terraform plan after deleting the PVC. The monitoring namespace and storage class are left in place. Remove them if they are dedicated to this project. The Puppet proxy remains on the operations host until removed or the host is destroyed. To remove it from a retained host, first set `enable_host_metrics = false` and apply the reviewed Terraform plan, then run the following command.

```bash
aws ssm send-command \
  --instance-ids "$(terraform -chdir=infra output -raw ops_instance_id)" \
  --document-name AWS-RunShellScript \
  --parameters 'commands=["systemctl disable --now node-exporter-proxy.socket; systemctl stop node-exporter-proxy.service || true; rm -f /etc/systemd/system/node-exporter-proxy.socket /etc/systemd/system/node-exporter-proxy.service; systemctl daemon-reload"]' \
  --region "$(terraform -chdir=infra output -raw region)"
```

Check the command execution status in Systems Manager. For full infrastructure teardown, follow the Teardown instructions above and check the AWS cost checklist.


## Teardown verification — 2026-12-22

The project infrastructure was destroyed using the reviewed Terraform plan.

~~~text
Apply complete! Resources: 0 added, 0 changed, 44 destroyed.
~~~

Follow-up AWS checks found no EKS clusters, project VPCs, active project NAT gateways, project Elastic IPs, project volumes, project log groups or project alarms in Sydney. The Terraform state contained no managed AWS resources after teardown.

Cost Explorer showed EKS, EC2 Other, EC2 compute and ECR as the largest estimated month-to-date usage charges. Credits offset much of the recorded usage. Billing data can lag deletion.

Unrelated model artifacts, container images and Terraform state were retained for review. The current credentials could not inspect all regions or Savings Plans. Account-wide zero billing has not been verified.
