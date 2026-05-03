# ─── Outputs ────────────────────────────────────────────────────────────────

output "instance_id" {
  description = "EC2 instance ID — used by Lambda and SSM deploy"
  value       = aws_instance.app.id
}

output "elastic_ip" {
  description = "Elastic IP address — point your DNS A record here"
  value       = aws_eip.app.public_ip
}

output "app_url" {
  description = "App URL once DNS is pointed at the Elastic IP"
  value       = "https://${var.domain_name}"
}

output "ssh_note" {
  description = "Access the instance via SSM (no SSH key needed)"
  value       = "aws ssm start-session --target ${aws_instance.app.id} --region ${var.aws_region}"
}

output "ecr_repository_url" {
  description = "ECR repository URL — used in Docker build/push commands"
  value       = aws_ecr_repository.app.repository_url
}

output "s3_userfiles_bucket" {
  description = "S3 bucket name for user files"
  value       = aws_s3_bucket.userfiles.bucket
}

output "app_secret_arn" {
  description = "Secrets Manager ARN for app secrets (JWT key)"
  value       = aws_secretsmanager_secret.app.arn
}

output "github_actions_role_arn" {
  description = "IAM role ARN for GitHub Actions OIDC — set as AWS_ROLE_ARN in GitHub Actions"
  value       = aws_iam_role.github_actions.arn
}

output "kms_key_arn" {
  description = "KMS key ARN used for encryption"
  value       = aws_kms_key.main.arn
}

output "sns_alerts_arn" {
  description = "SNS topic ARN for general alerts"
  value       = aws_sns_topic.alerts.arn
}

output "lambda_auto_on_name" {
  description = "Lambda to manually start the EC2 instance"
  value       = aws_lambda_function.auto_on.function_name
}

output "auto_on_function_url" {
  description = "HTTPS endpoint for the Cloudflare Worker to wake the EC2 (set as AUTO_ON_LAMBDA_URL Worker secret)"
  value       = aws_lambda_function_url.auto_on.function_url
}

output "lambda_auto_off_name" {
  description = "Lambda to manually/scheduled stop the EC2 instance"
  value       = aws_lambda_function.auto_off.function_name
}

output "vpc_id" {
  description = "VPC ID"
  value       = aws_vpc.main.id
}
