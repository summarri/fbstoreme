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

# ─── EKS ────────────────────────────────────────────────────────────────────

variable "eks_cluster_name" {
  description = "EKS cluster name"
  type        = string
  default     = "storeme-cluster"
}

variable "eks_cluster_version" {
  description = "Kubernetes version for EKS cluster"
  type        = string
  default     = "1.32"
}

variable "eks_node_instance_type" {
  description = "EC2 instance type for EKS worker nodes"
  type        = string
  default     = "t3.medium"
}

# ─── RDS ────────────────────────────────────────────────────────────────────

variable "rds_instance_class" {
  description = "RDS instance class"
  type        = string
  default     = "db.t3.micro"
}

variable "rds_db_name" {
  description = "PostgreSQL database name"
  type        = string
  default     = "filebrowser"
}

variable "rds_username" {
  description = "PostgreSQL master username — cannot be: admin, postgres, master, root, superuser"
  type        = string
  default     = "filebrowser"

  validation {
    condition     = !contains(["admin", "postgres", "master", "root", "superuser"], var.rds_username)
    error_message = "RDS master username cannot be a reserved word (admin, postgres, master, root, superuser)."
  }
}

variable "rds_allocated_storage" {
  description = "RDS allocated storage in GB"
  type        = number
  default     = 20
}

# ─── Budget & Alerts ────────────────────────────────────────────────────────

variable "budget_limit_amount" {
  description = "Budget limit in USD — auto-destroy triggers at 100% of this value"
  type        = string
  default     = "45"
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
