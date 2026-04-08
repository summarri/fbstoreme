# ─── RDS Credentials Secret ─────────────────────────────────────────────────
# Stores the auto-generated DB password alongside connection details.
# The FileBrowser pod reads this at startup via IRSA — no hardcoded credentials.

resource "aws_secretsmanager_secret" "postgres" {
  name                    = "${var.project}/postgres"
  description             = "RDS PostgreSQL connection details for FileBrowser"
  kms_key_id              = aws_kms_key.main.arn
  recovery_window_in_days = 0 # immediate delete — OK for learning environment

  tags = {
    Name = "${var.project}-postgres-secret"
  }
}

resource "aws_secretsmanager_secret_version" "postgres" {
  secret_id = aws_secretsmanager_secret.postgres.id

  secret_string = jsonencode({
    host     = aws_db_instance.main.address
    port     = 5432
    dbname   = var.rds_db_name
    username = var.rds_username
    password = random_password.rds.result
    # Full connection string for direct use in config.yaml
    url = "postgres://${var.rds_username}:${random_password.rds.result}@${aws_db_instance.main.address}:5432/${var.rds_db_name}?sslmode=require"
  })
}

# ─── App Secret ─────────────────────────────────────────────────────────────
# Stores the JWT signing key used for session tokens.
# Auto-generated 32-byte random key.

resource "random_password" "jwt_key" {
  length  = 32
  special = false # base64-safe characters only
}

resource "aws_secretsmanager_secret" "app" {
  name                    = "${var.project}/app"
  description             = "FileBrowser application secrets (JWT key)"
  kms_key_id              = aws_kms_key.main.arn
  recovery_window_in_days = 0

  tags = {
    Name = "${var.project}-app-secret"
  }
}

resource "aws_secretsmanager_secret_version" "app" {
  secret_id = aws_secretsmanager_secret.app.id

  secret_string = jsonencode({
    jwt_key = random_password.jwt_key.result
  })
}
