output "phase1_config" {
  value = {
    cluster             = aws_eks_cluster.main.name
    region              = var.region
    vpc                 = aws_vpc.main.id
    autoscaler_role     = aws_iam_role.controller["autoscaler"].arn
    lbc_role            = aws_iam_role.controller["lbc"].arn
    enable_alb          = var.enable_alb
    enable_nlb          = var.enable_nlb
    alb_domain          = var.alb_domain
    alb_certificate_arn = var.alb_certificate_arn
    admin_cidrs         = var.admin_cidrs
    tags                = { Project = var.name, Env = var.environment, Owner = var.owner, CostCenter = var.cost_center }
  }
}
