data "aws_iam_policy_document" "github_trust" {
  count = var.github_oidc_provider_arn == "" ? 0 : 1
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [var.github_oidc_provider_arn]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = ["repo:${var.github_repository}:ref:refs/heads/main"]
    }
  }
}

resource "aws_iam_role" "publisher" {
  count              = var.github_oidc_provider_arn == "" ? 0 : 1
  name               = "${var.name}-publisher"
  assume_role_policy = data.aws_iam_policy_document.github_trust[0].json
  lifecycle {
    precondition {
      condition     = var.github_repository != ""
      error_message = "Set github_repository when enabling the OIDC publishing role."
    }
  }
}

data "aws_iam_policy_document" "publish" {
  statement {
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }
  statement {
    actions = [
      "ecr:BatchCheckLayerAvailability", "ecr:CompleteLayerUpload",
      "ecr:GetDownloadUrlForLayer", "ecr:BatchGetImage", "ecr:InitiateLayerUpload",
      "ecr:PutImage", "ecr:UploadLayerPart"
    ]
    resources = [aws_ecr_repository.app.arn]
  }
}

resource "aws_iam_role_policy" "publish" {
  count  = var.github_oidc_provider_arn == "" ? 0 : 1
  name   = "publish-image"
  role   = aws_iam_role.publisher[0].id
  policy = data.aws_iam_policy_document.publish.json
}
