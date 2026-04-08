# ─── AWS Budget ─────────────────────────────────────────────────────────────
# Hard cap at $45. Three alert thresholds:
#   70% ($31.50) → email warning
#   90% ($40.50) → email + SMS warning
#   100% ($45)   → email + triggers auto-destroy Lambda

resource "aws_budgets_budget" "storeme" {
  name              = "${var.project}-15day-budget"
  budget_type       = "COST"
  limit_amount      = var.budget_limit_amount
  limit_unit        = "USD"
  time_unit         = "MONTHLY"

  # Budget notifications
  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 70
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_email_addresses = [var.alert_email]
  }

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 90
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_email_addresses = [var.alert_email]
    subscriber_sns_topic_arns  = [aws_sns_topic.alerts.arn]
  }

  # At 100% — email + SNS which triggers auto-destroy Lambda
  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_email_addresses = [var.alert_email]
    subscriber_sns_topic_arns  = [aws_sns_topic.budget_breach.arn]
  }
}

# ─── Dedicated SNS topic for budget breach → Lambda trigger ─────────────────
# Separate from general alerts so we can wire it directly to auto-destroy Lambda.

resource "aws_sns_topic" "budget_breach" {
  name = "${var.project}-budget-breach"

  tags = {
    Name = "${var.project}-budget-breach"
  }
}

resource "aws_sns_topic_subscription" "budget_breach_email" {
  topic_arn = aws_sns_topic.budget_breach.arn
  protocol  = "email"
  endpoint  = var.alert_email
}

# Wire budget breach SNS → auto-destroy Lambda
resource "aws_sns_topic_subscription" "budget_breach_lambda" {
  topic_arn = aws_sns_topic.budget_breach.arn
  protocol  = "lambda"
  endpoint  = aws_lambda_function.auto_destroy.arn
}

# Allow SNS to invoke the auto-destroy Lambda
resource "aws_lambda_permission" "sns_invoke_auto_destroy" {
  statement_id  = "AllowSNSInvoke"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.auto_destroy.function_name
  principal     = "sns.amazonaws.com"
  source_arn    = aws_sns_topic.budget_breach.arn
}
