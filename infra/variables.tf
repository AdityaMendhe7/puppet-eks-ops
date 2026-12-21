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

variable "owner" {
  type    = string
  default = "platform"
}

variable "cost_center" {
  type    = string
  default = "portfolio"
}

variable "enable_cluster_scale_out" {
  description = "Allow two extra t3.medium workers. About $0.0416 per worker hour in us-east-1, plus EBS."
  type        = bool
  default     = false
}

variable "enable_alb" {
  description = "Create a public ALB. About $0.0225/hour plus LCU and IPv4 charges."
  type        = bool
  default     = false
}

variable "enable_nlb" {
  description = "Create an internal NLB. About $0.0225/hour plus NLCU charges."
  type        = bool
  default     = false
}

variable "enable_prometheus_storage" {
  description = "Persist 10 GiB of Prometheus data on gp3. Roughly $0.002/hour in Sydney for storage, plus provisioned performance."
  type        = bool
  default     = false
}

variable "enable_host_metrics" {
  description = "Configure the Puppet host's private metrics proxy and permit access from EKS nodes."
  type        = bool
  default     = true
}

variable "alb_domain" {
  description = "DNS hostname for the ALB HTTPS listener."
  type        = string
  default     = ""
}

variable "alb_certificate_arn" {
  description = "Regional ACM certificate ARN for the ALB. Set alb_domain when provided."
  type        = string
  default     = ""
  validation {
    condition     = var.alb_certificate_arn == "" || var.alb_domain != ""
    error_message = "Set alb_domain when using an ACM certificate."
  }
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
