# ─── Outputs ────────────────────────────────────────────────────────────────
# Run `terraform output` after apply to get these values.
# Sensitive outputs are marked sensitive=true — use `terraform output -raw <name>` to view.

output "eks_cluster_name" {
  description = "EKS cluster name — used in kubeconfig and CI/CD"
  value       = aws_eks_cluster.main.name
}

output "eks_cluster_endpoint" {
  description = "EKS API server endpoint"
  value       = aws_eks_cluster.main.endpoint
}

output "eks_cluster_ca" {
  description = "EKS cluster certificate authority data (base64)"
  value       = aws_eks_cluster.main.certificate_authority[0].data
  sensitive   = true
}

output "kubeconfig_command" {
  description = "Run this command to configure kubectl for this cluster"
  value       = "aws eks update-kubeconfig --region ${var.aws_region} --name ${aws_eks_cluster.main.name}"
}

output "ecr_repository_url" {
  description = "ECR repository URL — use this in Docker build/push commands"
  value       = aws_ecr_repository.app.repository_url
}

output "s3_userfiles_bucket" {
  description = "S3 bucket name for user files"
  value       = aws_s3_bucket.userfiles.bucket
}

output "rds_endpoint" {
  description = "RDS PostgreSQL endpoint hostname"
  value       = aws_db_instance.main.address
}

output "rds_connection_string" {
  description = "Full PostgreSQL connection string (sslmode=require for RDS)"
  value       = "postgres://${var.rds_username}:PASSWORD@${aws_db_instance.main.address}:5432/${var.rds_db_name}?sslmode=require"
  sensitive   = false
}

output "postgres_secret_arn" {
  description = "Secrets Manager ARN for RDS credentials (contains full connection URL)"
  value       = aws_secretsmanager_secret.postgres.arn
}

output "app_secret_arn" {
  description = "Secrets Manager ARN for app secrets (JWT key)"
  value       = aws_secretsmanager_secret.app.arn
}

output "filebrowser_pod_role_arn" {
  description = "IAM role ARN for the FileBrowser pod (IRSA) — annotate the K8s service account with this"
  value       = aws_iam_role.filebrowser_pod.arn
}

output "github_actions_role_arn" {
  description = "IAM role ARN for GitHub Actions OIDC — set as AWS_ROLE_ARN in GitHub Actions workflow"
  value       = aws_iam_role.github_actions.arn
}

output "kms_key_arn" {
  description = "KMS key ARN used for encryption across all services"
  value       = aws_kms_key.main.arn
}

output "sns_alerts_arn" {
  description = "SNS topic ARN for general alerts"
  value       = aws_sns_topic.alerts.arn
}

output "lambda_auto_on_name" {
  description = "Lambda function name to manually turn on the app — invoke from AWS Console"
  value       = aws_lambda_function.auto_on.function_name
}

output "lambda_auto_off_name" {
  description = "Lambda function name for manual/scheduled off"
  value       = aws_lambda_function.auto_off.function_name
}

output "vpc_id" {
  description = "VPC ID"
  value       = aws_vpc.main.id
}

output "public_subnet_ids" {
  description = "Public subnet IDs"
  value       = aws_subnet.public[*].id
}

output "node_port_access_note" {
  description = "How to access the app during the 15-day EKS learning phase"
  value       = "Access via http://<EC2-NODE-PUBLIC-IP>:30080 — get node IP with: kubectl get nodes -o wide"
}
