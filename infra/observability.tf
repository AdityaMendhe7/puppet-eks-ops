resource "aws_security_group_rule" "host_metrics" {
  count                    = var.enable_host_metrics ? 1 : 0
  type                     = "ingress"
  from_port                = 19100
  to_port                  = 19100
  protocol                 = "tcp"
  security_group_id        = aws_security_group.ops.id
  source_security_group_id = aws_eks_cluster.main.vpc_config[0].cluster_security_group_id
  description              = "Puppet metrics proxy from EKS nodes"
}

resource "aws_ssm_association" "host_metrics" {
  count               = var.enable_host_metrics ? 1 : 0
  name                = "AWS-RunShellScript"
  association_name    = "${var.name}-host-metrics"
  schedule_expression = "rate(30 minutes)"
  targets {
    key    = "InstanceIds"
    values = [aws_instance.ops.id]
  }
  parameters = {
    commands = <<-COMMANDS
      set -eu
      install -d -m 0750 /etc/puppet-ops
      printf '%s' '${base64encode(file("${path.module}/../puppet/observability.pp"))}' | base64 -d > /etc/puppet-ops/observability.pp
      chmod 0640 /etc/puppet-ops/observability.pp
      /usr/bin/puppet apply /etc/puppet-ops/observability.pp
    COMMANDS
  }
}

data "aws_iam_policy_document" "ebs_csi_trust" {
  count = var.enable_prometheus_storage ? 1 : 0
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.eks.arn]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.oidc_host}:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.oidc_host}:sub"
      values   = ["system:serviceaccount:kube-system:ebs-csi-controller-sa"]
    }
  }
}

resource "aws_iam_role" "ebs_csi" {
  count              = var.enable_prometheus_storage ? 1 : 0
  name               = "${var.name}-ebs-csi"
  assume_role_policy = data.aws_iam_policy_document.ebs_csi_trust[0].json
}

resource "aws_iam_role_policy_attachment" "ebs_csi" {
  count      = var.enable_prometheus_storage ? 1 : 0
  role       = aws_iam_role.ebs_csi[0].name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonEBSCSIDriverPolicy"
}

resource "aws_eks_addon" "ebs_csi" {
  count                    = var.enable_prometheus_storage ? 1 : 0
  cluster_name             = aws_eks_cluster.main.name
  addon_name               = "aws-ebs-csi-driver"
  service_account_role_arn = aws_iam_role.ebs_csi[0].arn
  depends_on               = [aws_iam_role_policy_attachment.ebs_csi]
}

output "observability_config" {
  value = {
    host_metrics = var.enable_host_metrics
    ops_ip       = aws_instance.ops.private_ip
    storage      = var.enable_prometheus_storage
    tags         = { Project = var.name, Env = var.environment, Owner = var.owner, CostCenter = var.cost_center }
  }
}
