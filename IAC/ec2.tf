# ─── EC2 Instance: k3s single-node ──────────────────────────────────────────
# t3.small: 2 vCPU / 2 GB RAM — sufficient for k3s + filebrowser.
# Two EBS volumes attached:
#   /dev/sdf → /data  (10 GB) — bolt database, config, trash/versions sidecars
#   /dev/sdg → /srv   (20 GB) — user-uploaded files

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

  # Hibernate: saves RAM to EBS on stop, resumes in ~25s vs ~90s cold boot.
  # Requires: encrypted root volume, ec2-hibinit-agent in userdata, root >= RAM size.
  hibernation = true

  # Root volume — OS only, no app data here.
  # Must be at least RAM size (2GB for t3.small) + OS headroom. 20GB is sufficient.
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
    aws_region      = var.aws_region
    ecr_registry    = "${data.aws_caller_identity.current.account_id}.dkr.ecr.${var.aws_region}.amazonaws.com"
    project         = var.project
    domain          = var.domain_name
    app_secret_name = "${var.project}/app"
  }))

  # Replace instance (not in-place update) when user_data changes
  user_data_replace_on_change = false

  tags = {
    Name = "${var.project}-k3s"
  }

  depends_on = [
    aws_iam_role_policy_attachment.app_ecr,
    aws_iam_role_policy_attachment.app_ssm,
    aws_iam_role_policy_attachment.app_policy,
  ]
}

# ─── EBS: data volume (/data — bolt db + sidecars) ──────────────────────────

resource "aws_ebs_volume" "data" {
  availability_zone = aws_instance.app.availability_zone
  size              = var.ec2_data_volume_size
  type              = "gp3"
  encrypted         = true
  kms_key_id        = aws_kms_key.main.arn

  tags = {
    Name = "${var.project}-data"
  }
}

resource "aws_volume_attachment" "data" {
  device_name  = "/dev/sdf"
  volume_id    = aws_ebs_volume.data.id
  instance_id  = aws_instance.app.id
  force_detach = true
}

# ─── EBS: userfiles volume (/srv — user uploads) ────────────────────────────

resource "aws_ebs_volume" "userfiles" {
  availability_zone = aws_instance.app.availability_zone
  size              = var.ec2_userfiles_volume_size
  type              = "gp3"
  encrypted         = true
  kms_key_id        = aws_kms_key.main.arn

  tags = {
    Name = "${var.project}-userfiles"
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
