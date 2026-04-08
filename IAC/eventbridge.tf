# ─── EventBridge Scheduler: Auto-Off ────────────────────────────────────────
# Fires daily at 12:00 AM PH time.
# PH time is UTC+8, so 12:00 AM PH = 16:00 UTC previous day.

resource "aws_scheduler_schedule" "auto_off" {
  name        = "${var.project}-auto-off-schedule"
  description = "Scale EKS to 0 and stop RDS at 12:00 AM PH time (16:00 UTC)"

  flexible_time_window {
    mode = "OFF" # fire exactly at the scheduled time
  }

  schedule_expression          = var.auto_off_schedule # cron(0 16 * * ? *)
  schedule_expression_timezone = "UTC"

  target {
    arn      = aws_lambda_function.auto_off.arn
    role_arn = aws_iam_role.eventbridge_scheduler.arn

    input = jsonencode({
      source    = "eventbridge-scheduler"
      schedule  = "auto-off-12am-ph"
    })

    retry_policy {
      maximum_retry_attempts       = 2
      maximum_event_age_in_seconds = 300
    }
  }
}
