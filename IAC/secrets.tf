# ─── App Secret ─────────────────────────────────────────────────────────────
# Stores the JWT signing key used for session tokens.
# Auto-generated 32-byte random key.
# The EC2 instance reads this at startup via the instance role.

resource "random_password" "jwt_key" {
  length  = 32
  special = false
}

resource "random_password" "lambda_invoke_secret" {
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
    jwt_key              = random_password.jwt_key.result
    lambda_invoke_secret = random_password.lambda_invoke_secret.result
  })
}

# ─── Cloudflare Credentials ───────────────────────────────────────────────────
# Stores the R2 API token and Cloudflare account ID needed by pre-shutdown.sh
# and post-boot.sh. Values must be populated manually after Cloudflare R2 setup:
#   aws secretsmanager put-secret-value \
#     --secret-id fbstoreme/cloudflare \
#     --secret-string '{"r2_token":"<token>","account_id":"<id>"}'

resource "aws_secretsmanager_secret" "cloudflare" {
  name                    = "${var.project}/cloudflare"
  description             = "Cloudflare R2 token and account ID for snapshot sync"
  kms_key_id              = aws_kms_key.main.arn
  recovery_window_in_days = 0

  tags = {
    Name = "${var.project}-cloudflare-secret"
  }
}

resource "aws_secretsmanager_secret_version" "cloudflare" {
  secret_id = aws_secretsmanager_secret.cloudflare.id

  secret_string = jsonencode({
    r2_token   = "REPLACE_ME"
    account_id = "REPLACE_ME"
    dns_token  = "REPLACE_ME"   # Cloudflare API token: Zone:DNS:Edit on cloudfabric.dev
  })

  lifecycle {
    ignore_changes = [secret_string]
  }
}
