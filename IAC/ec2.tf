# ─── EC2 Instance: k3s single-node ──────────────────────────────────────────
# t3.small: 2 vCPU / 2 GB RAM — sufficient for k3s + filebrowser.
# Two EBS volumes attached as separate resources (never inline) so they survive
# any EC2 replacement without data loss.

data "aws_ami" "al2023" {
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = ["al2023-ami-2023*-x86_64"]
  }

  filter {
    name   = "state"
    values = ["available"]
  }
}

resource "aws_instance" "app" {
  ami                    = data.aws_ami.al2023.id
  instance_type          = var.ec2_instance_type
  subnet_id              = aws_subnet.public[0].id
  vpc_security_group_ids = [aws_security_group.app.id]
  iam_instance_profile   = aws_iam_instance_profile.app.name

  hibernation = true

  # [S3] Prevent accidental termination via console, CLI, or Terraform.
  # Must be set to false explicitly before any intentional termination.
  disable_api_termination = true

  root_block_device {
    volume_type           = "gp3"
    volume_size           = 20
    delete_on_termination = true
    encrypted             = true

    tags = {
      Name = "${var.project}-root"
    }
  }

  user_data = base64encode(templatefile("${path.module}/userdata.sh.tpl", {
    aws_region          = var.aws_region
    ecr_registry        = "${data.aws_caller_identity.current.account_id}.dkr.ecr.${var.aws_region}.amazonaws.com"
    project             = var.project
    domain              = var.domain_name
    app_secret_name     = "${var.project}/app"
    s3_userfiles_bucket = aws_s3_bucket.userfiles.bucket
  }))

  user_data_replace_on_change = false

  # [S1] AMI and user_data changes never force EC2 replacement.
  # Update AMI intentionally by removing ami from ignore_changes, running
  # terraform apply, then adding it back.
  lifecycle {
    ignore_changes = [ami, user_data]
  }

  tags = {
    Name = "${var.project}-k3s"
  }

  depends_on = [
    aws_iam_role_policy_attachment.app_ecr,
    aws_iam_role_policy_attachment.app_ssm,
    aws_iam_role_policy_attachment.app_policy,
  ]
}

# ─── EBS: data volume (/data — bolt db + config) ─────────────────────────────
# Pinned to ap-southeast-1a so the volume ID never changes across EC2 replacements.

resource "aws_ebs_volume" "data" {
  availability_zone = "${var.aws_region}a"
  size              = var.ec2_data_volume_size
  type              = "gp3"
  encrypted         = true
  kms_key_id        = aws_kms_key.main.arn

  tags = {
    Name = "${var.project}-data"
  }

  # [S2] This volume and the data on it must never be destroyed by Terraform.
  # To intentionally delete: remove this block, run terraform apply, then
  # manually delete from AWS console.
  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_volume_attachment" "data" {
  device_name  = "/dev/sdf"
  volume_id    = aws_ebs_volume.data.id
  instance_id  = aws_instance.app.id
  force_detach = true
}

# ─── EBS: userfiles volume (/srv — user uploads) ─────────────────────────────
# Pinned to ap-southeast-1a to match the data volume and EC2 subnet.

resource "aws_ebs_volume" "userfiles" {
  availability_zone = "${var.aws_region}a"
  size              = var.ec2_userfiles_volume_size
  type              = "gp3"
  encrypted         = true
  kms_key_id        = aws_kms_key.main.arn

  tags = {
    Name = "${var.project}-userfiles"
  }

  # [S2] Same protection as data volume above.
  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_volume_attachment" "userfiles" {
  device_name  = "/dev/sdg"
  volume_id    = aws_ebs_volume.userfiles.id
  instance_id  = aws_instance.app.id
  force_detach = true
}

# ─── Elastic IP ─────────────────────────────────────────────────────────────

resource "aws_eip" "app" {
  instance = aws_instance.app.id
  domain   = "vpc"

  tags = {
    Name = "${var.project}-eip"
  }
}

# ─── EBS Snapshot Policy [S6] ────────────────────────────────────────────────
# Daily snapshots of both data volumes. Retains last 7 days.
# Even if volumes are wiped, you restore from yesterday's snapshot.

resource "aws_iam_role" "dlm" {
  name = "${var.project}-dlm-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "dlm.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "dlm" {
  role       = aws_iam_role.dlm.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSDataLifecycleManagerServiceRole"
}

resource "aws_dlm_lifecycle_policy" "ebs_backup" {
  description        = "Daily_snapshots_of_StoreMe_data_volumes_7_day_retention"
  execution_role_arn = aws_iam_role.dlm.arn
  state              = "ENABLED"

  policy_details {
    resource_types = ["VOLUME"]

    target_tags = {
      Project = var.project
    }

    schedule {
      name = "daily-7-day-retention"

      create_rule {
        interval      = 24
        interval_unit = "HOURS"
        times         = ["03:00"]
      }

      retain_rule {
        count = 7
      }

      copy_tags = true
    }
  }
}
