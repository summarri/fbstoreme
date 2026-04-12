# RDS PostgreSQL — db.t3.micro, single-AZ, stopped when not in use.
# Passwords are auto-generated and stored in Secrets Manager (see secrets.tf).
# skip_final_snapshot and deletion_protection=false are intentional
# for the 15-day learning environment.

resource "random_password" "rds" {
  length  = 24
  special = false  # alphanumeric only — avoids URL percent-encoding issues in postgres connection string
}

resource "aws_db_subnet_group" "main" {
  name       = "${var.project}-db-subnet-group"
  subnet_ids = aws_subnet.public[*].id

  tags = {
    Name = "${var.project}-db-subnet-group"
  }
}

resource "aws_db_instance" "main" {
  identifier     = "${var.project}-postgres"
  engine         = "postgres"
  engine_version = "17.9"
  instance_class = var.rds_instance_class

  allocated_storage = var.rds_allocated_storage
  storage_type      = "gp3"

  db_name  = var.rds_db_name
  username = var.rds_username
  password = random_password.rds.result

  db_subnet_group_name   = aws_db_subnet_group.main.name
  vpc_security_group_ids = [aws_security_group.rds.id]

  # Not publicly accessible — only reachable from EKS nodes via security group
  publicly_accessible = false

  # Learning environment settings — change for production
  skip_final_snapshot = true
  deletion_protection = false

  backup_retention_period = 3
  backup_window           = "03:00-04:00"
  maintenance_window      = "sun:04:00-sun:05:00"

  storage_encrypted            = true
  kms_key_id                   = aws_kms_key.main.arn
  auto_minor_version_upgrade   = false
  allow_major_version_upgrade  = true

  # Performance Insights disabled — not needed for learning, saves cost
  performance_insights_enabled = false

  tags = {
    Name = "${var.project}-postgres"
  }
}
