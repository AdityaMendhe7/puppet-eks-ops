resource "aws_iam_openid_connect_provider" "eks" {
  url            = aws_eks_cluster.main.identity[0].oidc[0].issuer
  client_id_list = ["sts.amazonaws.com"]
}

locals {
  oidc_host = trimprefix(aws_eks_cluster.main.identity[0].oidc[0].issuer, "https://")
  controllers = {
    autoscaler = "cluster-autoscaler"
    lbc        = "aws-load-balancer-controller"
  }
}

data "aws_iam_policy_document" "controller_trust" {
  for_each = local.controllers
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
      values   = ["system:serviceaccount:kube-system:${each.value}"]
    }
  }
}

resource "aws_iam_role" "controller" {
  for_each           = local.controllers
  name               = "${var.name}-${each.key}"
  assume_role_policy = data.aws_iam_policy_document.controller_trust[each.key].json
}

data "aws_iam_policy_document" "autoscaler" {
  statement {
    actions = [
      "autoscaling:DescribeAutoScalingGroups", "autoscaling:DescribeAutoScalingInstances",
      "autoscaling:DescribeLaunchConfigurations", "autoscaling:DescribeScalingActivities",
      "autoscaling:DescribeTags", "ec2:DescribeImages", "ec2:DescribeInstanceTypes",
      "ec2:DescribeLaunchTemplateVersions", "ec2:GetInstanceTypesFromInstanceRequirements",
      "eks:DescribeNodegroup"
    ]
    resources = ["*"]
  }
  statement {
    actions   = ["autoscaling:SetDesiredCapacity", "autoscaling:TerminateInstanceInAutoScalingGroup"]
    resources = ["*"]
    condition {
      test     = "StringEquals"
      variable = "autoscaling:ResourceTag/k8s.io/cluster-autoscaler/${var.name}"
      values   = ["owned"]
    }
    condition {
      test     = "StringEquals"
      variable = "autoscaling:ResourceTag/k8s.io/cluster-autoscaler/enabled"
      values   = ["true"]
    }
  }
}

resource "aws_iam_role_policy" "autoscaler" {
  name   = "scale-cluster"
  role   = aws_iam_role.controller["autoscaler"].id
  policy = data.aws_iam_policy_document.autoscaler.json
}

resource "aws_iam_role_policy" "lbc" {
  name   = "load-balancer-controller"
  role   = aws_iam_role.controller["lbc"].id
  policy = jsonencode(jsondecode(file("${path.module}/lbc-iam-policy-v3.8.0.json")))
}

resource "aws_autoscaling_group_tag" "discovery" {
  for_each               = toset(["enabled", var.name])
  autoscaling_group_name = aws_eks_node_group.main.resources[0].autoscaling_groups[0].name
  tag {
    key                 = "k8s.io/cluster-autoscaler/${each.key}"
    value               = each.key == "enabled" ? "true" : "owned"
    propagate_at_launch = false
  }
}

resource "aws_autoscaling_group_tag" "ownership" {
  for_each = {
    Project    = var.name
    Env        = var.environment
    Owner      = var.owner
    CostCenter = var.cost_center
  }
  autoscaling_group_name = aws_eks_node_group.main.resources[0].autoscaling_groups[0].name
  tag {
    key                 = each.key
    value               = each.value
    propagate_at_launch = true
  }
}
