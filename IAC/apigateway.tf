# ─── API Gateway HTTP API: wake endpoint ─────────────────────────────────────
# Replaces Lambda Function URL which does not support public NONE auth in this
# account. API Gateway invokes Lambda using its own service principal, bypassing
# Lambda Function URL restrictions entirely.
#
# The Cloudflare Worker calls POST /wake — no AWS auth required.
# The Lambda token check (X-Invoke-Token) still provides application-level auth.

resource "aws_apigatewayv2_api" "wake" {
  name          = "${var.project}-wake"
  protocol_type = "HTTP"
  description   = "Public HTTP endpoint for Cloudflare Worker to wake the EC2"
}

resource "aws_apigatewayv2_integration" "auto_on" {
  api_id                 = aws_apigatewayv2_api.wake.id
  integration_type       = "AWS_PROXY"
  integration_uri        = aws_lambda_function.auto_on.invoke_arn
  payload_format_version = "2.0"
}

resource "aws_apigatewayv2_route" "wake" {
  api_id    = aws_apigatewayv2_api.wake.id
  route_key = "POST /wake"
  target    = "integrations/${aws_apigatewayv2_integration.auto_on.id}"
}

resource "aws_apigatewayv2_stage" "default" {
  api_id      = aws_apigatewayv2_api.wake.id
  name        = "$default"
  auto_deploy = true
}

# Allow API Gateway to invoke the Lambda function
resource "aws_lambda_permission" "apigw_invoke_auto_on" {
  statement_id  = "AllowAPIGatewayInvoke"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.auto_on.function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_apigatewayv2_api.wake.execution_arn}/*/*/wake"
}

output "wake_api_url" {
  description = "Public HTTPS endpoint for the Cloudflare Worker to wake the EC2 — set as AUTO_ON_LAMBDA_URL Worker secret"
  value       = "${trim(aws_apigatewayv2_stage.default.invoke_url, "/")}/wake"
}
