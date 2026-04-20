variable "aws_region" {
  description = "AWS region"
  type        = string
  default     = "ap-southeast-1"
}

variable "environment" {
  description = "Environment name"
  type        = string
  default     = "learning"
}

variable "project" {
  description = "Project name used as prefix for all resources"
  type        = string
  default     = "fbstoreme"
}

# ─── VPC ────────────────────────────────────────────────────────────────────

variable "vpc_cidr" {
  description = "VPC CIDR block"
  type        = string
  default     = "10.0.0.0/16"
}

# ─── EC2 / k3s ──────────────────────────────────────────────────────────────

variable "ec2_instance_type" {
  description = "EC2 instance type for the k3s node"
  type        = string
  default     = "t3.small"
}

variable "ec2_data_volume_size" {
  description = "EBS data volume size in GB (bolt DB, sidecars)"
  type        = number
  default     = 10
}

variable "ec2_userfiles_volume_size" {
  description = "EBS userfiles volume size in GB (user uploads)"
  type        = number
  default     = 20
}

variable "domain_name" {
  description = "Public domain name for the app (used in Traefik Ingress and ACME)"
  type        = string
  default     = "storeme.cloudfabric.dev"
}

# ─── Budget & Alerts ────────────────────────────────────────────────────────

variable "budget_limit_amount" {
  description = "Budget limit in USD — auto-destroy triggers at 100% of this value"
  type        = string
  default     = "30"
}

variable "alert_email" {
  description = "Email address to receive budget and CloudWatch alerts"
  type        = string
  # No default — must be set in terraform.tfvars
}

# ─── Scheduling ─────────────────────────────────────────────────────────────

variable "auto_off_schedule" {
  description = "Cron expression (UTC) for auto-off. 12am PH (PST+8) = 16:00 UTC"
  type        = string
  default     = "cron(0 16 * * ? *)"
}

# ─── GitHub Actions ─────────────────────────────────────────────────────────

variable "github_repo" {
  description = "GitHub repository in org/repo format for OIDC trust policy"
  type        = string
  default     = "summarri/fbstoreme"
}
