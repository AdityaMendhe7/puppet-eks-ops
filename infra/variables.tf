variable "region" {
  type    = string
  default = "us-east-1"
}

variable "name" {
  type    = string
  default = "puppet-eks-ops"
  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{2,23}$", var.name))
    error_message = "Use 3–24 lowercase letters, digits and hyphens, starting with a letter."
  }
}

variable "environment" {
  type    = string
  default = "dev"
}

variable "admin_cidrs" {
  description = "Trusted public CIDRs allowed to reach the EKS API, e.g. your public IP /32."
  type        = list(string)
  validation {
    condition     = length(var.admin_cidrs) > 0 && alltrue([for c in var.admin_cidrs : can(cidrnetmask(c)) && c != "0.0.0.0/0"])
    error_message = "Provide at least one restricted IPv4 CIDR."
  }
}

variable "kubernetes_version" {
  description = "An EKS version in standard support in the selected region."
  type        = string
}

variable "node_instance_type" {
  type    = string
  default = "t3.medium"
}

variable "github_oidc_provider_arn" {
  description = "Existing GitHub Actions OIDC provider ARN; empty disables the publishing role."
  type        = string
  default     = ""
}

variable "github_repository" {
  description = "GitHub owner/repository allowed to publish from main."
  type        = string
  default     = ""
  validation {
    condition     = var.github_repository == "" || can(regex("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", var.github_repository))
    error_message = "Use owner/repository."
  }
}
