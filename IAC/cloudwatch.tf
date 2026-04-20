# ─── SNS Topic for Alerts ───────────────────────────────────────────────────

resource "aws_sns_topic" "alerts" {
  name = "${var.project}-alerts"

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

# App logs — EC2 instance system journal (via CloudWatch agent on k3s node)
resource "aws_cloudwatch_log_group" "app" {
  name              = "/ec2/${var.project}/filebrowser"
  retention_in_days = 7

  tags = {
    Name = "${var.project}-app-logs"
  }
}

resource "aws_cloudwatch_log_group" "lambda_auto_off" {
  name              = "/aws/lambda/${var.project}-auto-off"
  retention_in_days = 7
}

resource "aws_cloudwatch_log_group" "lambda_auto_destroy" {
  name              = "/aws/lambda/${var.project}-auto-destroy"
  retention_in_days = 7
}

# ─── CloudWatch Alarms ──────────────────────────────────────────────────────

# EC2 CPU — alert if instance is under sustained high load
resource "aws_cloudwatch_metric_alarm" "ec2_cpu" {
  alarm_name          = "${var.project}-ec2-cpu-high"
  alarm_description   = "EC2 CPU above 85% for 10 minutes"
  namespace           = "AWS/EC2"
  metric_name         = "CPUUtilization"
  statistic           = "Average"
  period              = 300
  evaluation_periods  = 2
  threshold           = 85
  comparison_operator = "GreaterThanThreshold"

  dimensions = {
    InstanceId = aws_instance.app.id
  }

  alarm_actions = [aws_sns_topic.alerts.arn]
  ok_actions    = [aws_sns_topic.alerts.arn]

  tags = {
    Name = "${var.project}-ec2-cpu-alarm"
  }
}

# Inactivity alarm — hibernate after 30 minutes of no traffic
# Uses NetworkIn < 50KB per 5-minute period × 6 periods (30 min).
# Background traffic (SSM, k3s internals) stays well below this threshold.
resource "aws_cloudwatch_metric_alarm" "ec2_inactivity" {
  alarm_name          = "${var.project}-ec2-inactivity"
  alarm_description   = "No HTTP traffic for 30 minutes — hibernate EC2"
  namespace           = "AWS/EC2"
  metric_name         = "NetworkIn"
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 6
  threshold           = 50000
  comparison_operator = "LessThanThreshold"

  dimensions = {
    InstanceId = aws_instance.app.id
  }

  alarm_actions             = [aws_sns_topic.inactivity_trigger.arn]
  insufficient_data_actions = []
  ok_actions                = []

  tags = {
    Name = "${var.project}-inactivity-alarm"
  }
}

# Dedicated SNS topic for inactivity → Lambda trigger (no email subscription)
resource "aws_sns_topic" "inactivity_trigger" {
  name = "${var.project}-inactivity-trigger"

  tags = {
    Name = "${var.project}-inactivity-trigger"
  }
}

resource "aws_sns_topic_subscription" "inactivity_auto_off" {
  topic_arn = aws_sns_topic.inactivity_trigger.arn
  protocol  = "lambda"
  endpoint  = aws_lambda_function.auto_off.arn
}

# EC2 StatusCheck — alert on instance or system health failures
resource "aws_cloudwatch_metric_alarm" "ec2_status" {
  alarm_name          = "${var.project}-ec2-status"
  alarm_description   = "EC2 instance or system status check failed"
  namespace           = "AWS/EC2"
  metric_name         = "StatusCheckFailed"
  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = 2
  threshold           = 0
  comparison_operator = "GreaterThanThreshold"

  dimensions = {
    InstanceId = aws_instance.app.id
  }

  alarm_actions = [aws_sns_topic.alerts.arn]

  tags = {
    Name = "${var.project}-ec2-status-alarm"
  }
}
