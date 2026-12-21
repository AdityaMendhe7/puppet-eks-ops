output "cluster_name" {
  value = aws_eks_cluster.main.name
}

output "region" {
  value = var.region
}

output "ecr_url" {
  value = aws_ecr_repository.app.repository_url
}

output "ops_instance_id" {
  value = aws_instance.ops.id
}

output "publisher_role_arn" {
  value = try(aws_iam_role.publisher[0].arn, null)
}
