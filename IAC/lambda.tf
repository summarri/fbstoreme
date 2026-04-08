# ─── Lambda Deployment Packages ─────────────────────────────────────────────
# Zip each Python file individually — keeps packages small and independent.

data "archive_file" "auto_off" {
  type        = "zip"
  source_file = "${path.module}/lambda/auto_off.py"
  output_path = "${path.module}/lambda/auto_off.zip"
}

data "archive_file" "auto_on" {
  type        = "zip"
  source_file = "${path.module}/lambda/auto_on.py"
  output_path = "${path.module}/lambda/auto_on.zip"
}

data "archive_file" "auto_destroy" {
  type        = "zip"
  source_file = "${path.module}/lambda/auto_destroy.py"
  output_path = "${path.module}/lambda/auto_destroy.zip"
}

# ─── Lambda: auto_off ───────────────────────────────────────────────────────
# Triggered nightly at 12:00 AM PH time (16:00 UTC) by EventBridge Scheduler.

resource "aws_lambda_function" "auto_off" {
  function_name    = "${var.project}-auto-off"
  description      = "Scale EKS to 0 and stop RDS at 12AM PH time"
  role             = aws_iam_role.lambda.arn
  handler          = "auto_off.handler"
  runtime          = "python3.12"
  filename         = data.archive_file.auto_off.output_path
  source_code_hash = data.archive_file.auto_off.output_base64sha256
  timeout          = 60

  environment {
    variables = {
      EKS_CLUSTER_NAME    = var.eks_cluster_name
      EKS_NODE_GROUP_NAME = "${var.project}-nodes"
      RDS_IDENTIFIER      = aws_db_instance.main.identifier
      SNS_TOPIC_ARN       = aws_sns_topic.alerts.arn
    }
  }

  depends_on = [aws_cloudwatch_log_group.lambda_auto_off]

  tags = {
    Name = "${var.project}-auto-off"
  }
}

# ─── Lambda: auto_on ────────────────────────────────────────────────────────
# Manual trigger only for now (invoke from AWS Console → Test button).
# EventBridge scheduler wiring will be added in a later phase.

resource "aws_lambda_function" "auto_on" {
  function_name    = "${var.project}-auto-on"
  description      = "Start RDS and scale EKS to 1 - manual trigger"
  role             = aws_iam_role.lambda.arn
  handler          = "auto_on.handler"
  runtime          = "python3.12"
  filename         = data.archive_file.auto_on.output_path
  source_code_hash = data.archive_file.auto_on.output_base64sha256
  timeout          = 60

  environment {
    variables = {
      EKS_CLUSTER_NAME    = var.eks_cluster_name
      EKS_NODE_GROUP_NAME = "${var.project}-nodes"
      RDS_IDENTIFIER      = aws_db_instance.main.identifier
      SNS_TOPIC_ARN       = aws_sns_topic.alerts.arn
    }
  }

  tags = {
    Name = "${var.project}-auto-on"
  }
}

# ─── Lambda: auto_destroy ───────────────────────────────────────────────────
# Triggered by SNS when budget hits $45.
# Stops EC2 (node group to 0) and RDS to halt all per-hour charges.

resource "aws_lambda_function" "auto_destroy" {
  function_name    = "${var.project}-auto-destroy"
  description      = "Emergency stop: scale EKS to 0 and stop RDS when budget is breached"
  role             = aws_iam_role.lambda.arn
  handler          = "auto_destroy.handler"
  runtime          = "python3.12"
  filename         = data.archive_file.auto_destroy.output_path
  source_code_hash = data.archive_file.auto_destroy.output_base64sha256
  timeout          = 120

  environment {
    variables = {
      EKS_CLUSTER_NAME    = var.eks_cluster_name
      EKS_NODE_GROUP_NAME = "${var.project}-nodes"
      RDS_IDENTIFIER      = aws_db_instance.main.identifier
      SNS_TOPIC_ARN       = aws_sns_topic.alerts.arn
    }
  }

  depends_on = [aws_cloudwatch_log_group.lambda_auto_destroy]

  tags = {
    Name = "${var.project}-auto-destroy"
  }
}

# Allow EventBridge Scheduler to invoke auto_off
resource "aws_lambda_permission" "eventbridge_invoke_auto_off" {
  statement_id  = "AllowEventBridgeInvoke"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.auto_off.function_name
  principal     = "scheduler.amazonaws.com"
  source_arn    = aws_scheduler_schedule.auto_off.arn
}
