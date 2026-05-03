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

# ─── Bootstrap Scripts ───────────────────────────────────────────────────────
# Uploaded once by Terraform; downloaded by EC2 userdata on every boot.
# Stored under bootstrap/ prefix so lifecycle rules (90-day IA transition) don't
# affect them — lifecycle filter prefix "" covers all objects, so these are small
# and infrequently accessed.

resource "aws_s3_object" "ebs_mount_script" {
  bucket = aws_s3_bucket.userfiles.id
  key    = "bootstrap/scripts/ebs-mount.sh"
  source = "${path.module}/scripts/ebs-mount.sh"
  etag   = filemd5("${path.module}/scripts/ebs-mount.sh")
}

resource "aws_s3_object" "pre_shutdown_script" {
  bucket = aws_s3_bucket.userfiles.id
  key    = "bootstrap/scripts/pre-shutdown.sh"
  source = "${path.module}/scripts/pre-shutdown.sh"
  etag   = filemd5("${path.module}/scripts/pre-shutdown.sh")
}

resource "aws_s3_object" "post_boot_script" {
  bucket = aws_s3_bucket.userfiles.id
  key    = "bootstrap/scripts/post-boot.sh"
  source = "${path.module}/scripts/post-boot.sh"
  etag   = filemd5("${path.module}/scripts/post-boot.sh")
}

# ─── Terraform State Bucket ─────────────────────────────────────────────────
# This bucket must be created MANUALLY before running terraform init.
# See BOOTSTRAP.md for the one-time setup command.
# It is referenced here only as a data source for documentation purposes.

data "aws_s3_bucket" "terraform_state" {
  bucket = "fbstoreme-terraform-state"
}
