# ─── User Files Bucket ──────────────────────────────────────────────────────
# Stores all user-uploaded files (images, videos, documents).
# Account ID suffix ensures global uniqueness.

resource "aws_s3_bucket" "userfiles" {
  bucket = "storeme-userfiles-${data.aws_caller_identity.current.account_id}"

  tags = {
    Name = "${var.project}-userfiles"
  }
}

resource "aws_s3_bucket_versioning" "userfiles" {
  bucket = aws_s3_bucket.userfiles.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "userfiles" {
  bucket = aws_s3_bucket.userfiles.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = "aws:kms"
      kms_master_key_id = aws_kms_key.main.arn
    }
    bucket_key_enabled = true # reduces KMS API calls and cost
  }
}

resource "aws_s3_bucket_public_access_block" "userfiles" {
  bucket                  = aws_s3_bucket.userfiles.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_lifecycle_configuration" "userfiles" {
  bucket = aws_s3_bucket.userfiles.id

  rule {
    id     = "transition-old-files"
    status = "Enabled"

    filter {
      prefix = ""
    }

    # Move to cheaper storage class after 90 days
    transition {
      days          = 90
      storage_class = "STANDARD_IA"
    }

    # Clean up old non-current versions after 30 days
    noncurrent_version_expiration {
      noncurrent_days = 30
    }
  }
}

# ─── Terraform State Bucket ─────────────────────────────────────────────────
# This bucket must be created MANUALLY before running terraform init.
# See BOOTSTRAP.md for the one-time setup command.
# It is referenced here only as a data source for documentation purposes.

data "aws_s3_bucket" "terraform_state" {
  bucket = "fbstoreme-terraform-state"
}
