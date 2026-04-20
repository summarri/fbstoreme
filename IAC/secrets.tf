# ─── App Secret ─────────────────────────────────────────────────────────────
# Stores the JWT signing key used for session tokens.
# Auto-generated 32-byte random key.
# The EC2 instance reads this at startup via the instance role.

resource "random_password" "jwt_key" {
  length  = 32
  special = false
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
