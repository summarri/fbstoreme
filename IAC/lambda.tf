# ─── Lambda Deployment Packages ─────────────────────────────────────────────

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
  description      = "Stop EC2 instance at 12AM PH time"
  role             = aws_iam_role.lambda.arn
  handler          = "auto_off.handler"
  runtime          = "python3.12"
  filename         = data.archive_file.auto_off.output_path
  source_code_hash = data.archive_file.auto_off.output_base64sha256
  timeout          = 60

  environment {
    variables = {
      EC2_INSTANCE_ID      = aws_instance.app.id
      SNS_TOPIC_ARN        = aws_sns_topic.alerts.arn
      S3_USERFILES_BUCKET  = aws_s3_bucket.userfiles.bucket
    }
  }

  depends_on = [aws_cloudwatch_log_group.lambda_auto_off]

  tags = {
    Name = "${var.project}-auto-off"
  }
}

# ─── Lambda: auto_on ────────────────────────────────────────────────────────
# Manual trigger — invoke from AWS Console → Test button.

resource "aws_lambda_function" "auto_on" {
  function_name    = "${var.project}-auto-on"
  description      = "Start EC2 instance — manual trigger or Cloudflare Worker wake"
  role             = aws_iam_role.lambda.arn
  handler          = "auto_on.handler"
  runtime          = "python3.12"
  filename         = data.archive_file.auto_on.output_path
  source_code_hash = data.archive_file.auto_on.output_base64sha256
  timeout          = 30   # HTTP path returns immediately; EventBridge path does the actual start

  environment {
    variables = {
      EC2_INSTANCE_ID      = aws_instance.app.id
      SNS_TOPIC_ARN        = aws_sns_topic.alerts.arn
      LAMBDA_INVOKE_SECRET = random_password.lambda_invoke_secret.result
      WAKE_FLAG_PARAM      = "/storeme/wake-requested"
    }
  }

  tags = {
    Name = "${var.project}-auto-on"
  }
}

# ─── Lambda: auto_destroy ───────────────────────────────────────────────────
# Triggered by SNS when budget limit is hit.

resource "aws_lambda_function" "auto_destroy" {
  function_name    = "${var.project}-auto-destroy"
  description      = "Emergency stop: stop EC2 when budget is breached"
  role             = aws_iam_role.lambda.arn
  handler          = "auto_destroy.handler"
  runtime          = "python3.12"
  filename         = data.archive_file.auto_destroy.output_path
  source_code_hash = data.archive_file.auto_destroy.output_base64sha256
  timeout          = 60

  environment {
    variables = {
      EC2_INSTANCE_ID = aws_instance.app.id
      SNS_TOPIC_ARN   = aws_sns_topic.alerts.arn
    }
  }

  depends_on = [aws_cloudwatch_log_group.lambda_auto_destroy]

  tags = {
    Name = "${var.project}-auto-destroy"
  }
}

# Allow EventBridge Scheduler to invoke auto_off (nightly schedule)
resource "aws_lambda_permission" "eventbridge_invoke_auto_off" {
  statement_id  = "AllowEventBridgeInvoke"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.auto_off.function_name
  principal     = "scheduler.amazonaws.com"
  source_arn    = aws_scheduler_schedule.auto_off.arn
}

# ─── Lambda Function URL: auto_on ────────────────────────────────────────────
# HTTPS endpoint the Cloudflare Worker calls to wake the EC2 on first request.
# auth_type = NONE because the Worker cannot sign AWS SigV4; rate-limiting and
# idempotency are handled inside the Worker (one call per cool-down window).
resource "aws_lambda_function_url" "auto_on" {
  function_name      = aws_lambda_function.auto_on.function_name
  authorization_type = "NONE"
}

# Required for NONE auth: explicitly grants public invocation of the Function URL.
# Without this policy, AWS returns 403 before the Lambda handler even runs,
# regardless of authorization_type = "NONE" on the URL resource itself.
resource "aws_lambda_permission" "auto_on_function_url_public" {
  statement_id           = "FunctionURLAllowPublicAccess"
  action                 = "lambda:InvokeFunctionUrl"
  function_name          = aws_lambda_function.auto_on.function_name
  principal              = "*"
  function_url_auth_type = "NONE"
}

# ─── EventBridge: EC2 stopped → auto_on ─────────────────────────────────────
# Fires the instant the instance reaches 'stopped' (after hibernation finishes).
# auto_on checks the SSM wake flag — starts only if a user triggered a wake.

resource "aws_cloudwatch_event_rule" "ec2_stopped" {
  name        = "${var.project}-ec2-stopped"
  description = "Trigger auto_on when EC2 reaches stopped state after hibernation"

  event_pattern = jsonencode({
    source      = ["aws.ec2"]
    detail-type = ["EC2 Instance State-change Notification"]
    detail = {
      state       = ["stopped"]
      instance-id = [aws_instance.app.id]
    }
  })
}

resource "aws_cloudwatch_event_target" "ec2_stopped_auto_on" {
  rule      = aws_cloudwatch_event_rule.ec2_stopped.name
  target_id = "auto-on"
  arn       = aws_lambda_function.auto_on.arn
}

resource "aws_lambda_permission" "eventbridge_ec2_stopped" {
  statement_id  = "AllowEventBridgeEC2Stopped"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.auto_on.function_name
  principal     = "events.amazonaws.com"
  source_arn    = aws_cloudwatch_event_rule.ec2_stopped.arn
}

# Allow SNS inactivity topic to invoke auto_off (30-min no-traffic trigger)
resource "aws_lambda_permission" "sns_invoke_auto_off" {
  statement_id  = "AllowSNSInactivityInvoke"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.auto_off.function_name
  principal     = "sns.amazonaws.com"
  source_arn    = aws_sns_topic.inactivity_trigger.arn
}
