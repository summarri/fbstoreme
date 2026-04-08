# Single CMK used for RDS, S3, ECR, Secrets Manager, and CloudWatch logs.
# Annual rotation enabled — AWS automatically creates new key material yearly.

resource "aws_kms_key" "main" {
  description             = "${var.project} main encryption key"
  deletion_window_in_days = 7
  enable_key_rotation     = true

  tags = {
    Name = "${var.project}-main-key"
  }
}

resource "aws_kms_alias" "main" {
  name          = "alias/${var.project}-main"
  target_key_id = aws_kms_key.main.key_id
}
