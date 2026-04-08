# ─── SNS Topic for Alerts ───────────────────────────────────────────────────

resource "aws_sns_topic" "alerts" {
  name = "${var.project}-alerts"
  # kms_master_key_id omitted - SNS with KMS also requires key policy changes

  tags = {
    Name = "${var.project}-alerts"
  }
}

resource "aws_sns_topic_subscription" "email" {
  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "email"
  endpoint  = var.alert_email
}

# ─── CloudWatch Log Groups ──────────────────────────────────────────────────

# EKS control plane logs
resource "aws_cloudwatch_log_group" "eks" {
  name              = "/aws/eks/${var.eks_cluster_name}/cluster"
  retention_in_days = 7 # keep low for cost - learning environment
  # kms_key_id omitted - uses CloudWatch default AWS-managed key.
  # Using a CMK requires a key policy granting logs.amazonaws.com access,
  # which adds complexity not needed for the learning phase.

  tags = {
    Name = "${var.project}-eks-logs"
  }
}

# FileBrowser application logs (pod stdout/stderr)
resource "aws_cloudwatch_log_group" "app" {
  name              = "/eks/${var.project}/filebrowser"
  retention_in_days = 7

  tags = {
    Name = "${var.project}-app-logs"
  }
}

# Lambda function logs
resource "aws_cloudwatch_log_group" "lambda_auto_off" {
  name              = "/aws/lambda/${var.project}-auto-off"
  retention_in_days = 7
}

resource "aws_cloudwatch_log_group" "lambda_auto_destroy" {
  name              = "/aws/lambda/${var.project}-auto-destroy"
  retention_in_days = 7
}

# ─── CloudWatch Alarms ──────────────────────────────────────────────────────

# RDS CPU — alert if DB is unexpectedly high (could indicate runaway query)
resource "aws_cloudwatch_metric_alarm" "rds_cpu" {
  alarm_name          = "${var.project}-rds-cpu-high"
  alarm_description   = "RDS CPU above 80% for 5 minutes"
  namespace           = "AWS/RDS"
  metric_name         = "CPUUtilization"
  statistic           = "Average"
  period              = 300
  evaluation_periods  = 1
  threshold           = 80
  comparison_operator = "GreaterThanThreshold"

  dimensions = {
    DBInstanceIdentifier = aws_db_instance.main.identifier
  }

  alarm_actions = [aws_sns_topic.alerts.arn]
  ok_actions    = [aws_sns_topic.alerts.arn]

  tags = {
    Name = "${var.project}-rds-cpu-alarm"
  }
}

# RDS running outside scheduled hours — safety net for unexpected auto-start
resource "aws_cloudwatch_metric_alarm" "rds_unexpected_run" {
  alarm_name          = "${var.project}-rds-unexpected-run"
  alarm_description   = "RDS has active connections outside expected hours - may have auto-started"
  namespace           = "AWS/RDS"
  metric_name         = "DatabaseConnections"
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 3
  threshold           = 0
  comparison_operator = "GreaterThanThreshold"

  dimensions = {
    DBInstanceIdentifier = aws_db_instance.main.identifier
  }

  alarm_actions = [aws_sns_topic.alerts.arn]

  tags = {
    Name = "${var.project}-rds-unexpected-alarm"
  }
}

# EKS node CPU — alert if node is under unexpected load
resource "aws_cloudwatch_metric_alarm" "node_cpu" {
  alarm_name          = "${var.project}-node-cpu-high"
  alarm_description   = "EKS node CPU above 85% for 10 minutes"
  namespace           = "AWS/EC2"
  metric_name         = "CPUUtilization"
  statistic           = "Average"
  period              = 300
  evaluation_periods  = 2
  threshold           = 85
  comparison_operator = "GreaterThanThreshold"

  dimensions = {
    AutoScalingGroupName = "${var.project}-nodes"
  }

  alarm_actions = [aws_sns_topic.alerts.arn]

  tags = {
    Name = "${var.project}-node-cpu-alarm"
  }
}
