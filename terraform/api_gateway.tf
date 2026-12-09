resource "aws_apigatewayv2_api" "http_api" {
  name          = "${var.project_name}-http-api"
  protocol_type = "HTTP"

  cors_configuration {
    allow_origins = [
      "http://localhost:5173",
      "http://${aws_s3_bucket_website_configuration.frontend.website_endpoint}"
    ]
    allow_methods = ["GET", "POST", "PUT", "OPTIONS"]
    allow_headers = ["Content-Type", "Authorization"]
    max_age       = 300
  }
}

resource "aws_apigatewayv2_stage" "default" {
  api_id      = aws_apigatewayv2_api.http_api.id
  name        = "$default"
  auto_deploy = true
}

resource "aws_apigatewayv2_authorizer" "cognito" {
  api_id           = aws_apigatewayv2_api.http_api.id
  authorizer_type  = "JWT"
  identity_sources = ["$request.header.Authorization"]
  name             = "${var.project_name}-cognito-jwt"

  jwt_configuration {
    audience = [aws_cognito_user_pool_client.spa.id]
    issuer   = "https://${aws_cognito_user_pool.main.endpoint}"
  }
}

# Integrations
resource "aws_apigatewayv2_integration" "query" {
  api_id                 = aws_apigatewayv2_api.http_api.id
  integration_type       = "AWS_PROXY"
  integration_uri        = aws_lambda_function.query_handler.invoke_arn
  payload_format_version = "2.0"
}

resource "aws_apigatewayv2_integration" "submit" {
  api_id                 = aws_apigatewayv2_api.http_api.id
  integration_type       = "AWS_PROXY"
  integration_uri        = aws_lambda_function.submit_handler.invoke_arn
  payload_format_version = "2.0"
}

resource "aws_apigatewayv2_integration" "decision" {
  api_id                 = aws_apigatewayv2_api.http_api.id
  integration_type       = "AWS_PROXY"
  integration_uri        = aws_lambda_function.decision_handler.invoke_arn
  payload_format_version = "2.0"
}

resource "aws_apigatewayv2_integration" "carry_forward" {
  api_id                 = aws_apigatewayv2_api.http_api.id
  integration_type       = "AWS_PROXY"
  integration_uri        = aws_lambda_function.weekly_carryforward.invoke_arn
  payload_format_version = "2.0"
}

# Protected Routes (Cognito JWT)
locals {
  query_routes = [
    "GET /config",
    "PUT /config/{leave_type}",
    "GET /balances",
    "GET /leaves",
    "GET /leaves/all"
  ]
}

resource "aws_apigatewayv2_route" "query_routes" {
  for_each           = toset(local.query_routes)
  api_id             = aws_apigatewayv2_api.http_api.id
  route_key          = each.value
  target             = "integrations/${aws_apigatewayv2_integration.query.id}"
  authorization_type = "JWT"
  authorizer_id      = aws_apigatewayv2_authorizer.cognito.id
}

resource "aws_apigatewayv2_route" "submit_leave" {
  api_id             = aws_apigatewayv2_api.http_api.id
  route_key          = "POST /leaves"
  target             = "integrations/${aws_apigatewayv2_integration.submit.id}"
  authorization_type = "JWT"
  authorizer_id      = aws_apigatewayv2_authorizer.cognito.id
}

resource "aws_apigatewayv2_route" "decision_ui" {
  api_id             = aws_apigatewayv2_api.http_api.id
  route_key          = "POST /leaves/{request_id}/decision"
  target             = "integrations/${aws_apigatewayv2_integration.decision.id}"
  authorization_type = "JWT"
  authorizer_id      = aws_apigatewayv2_authorizer.cognito.id
}

resource "aws_apigatewayv2_route" "carry_forward_admin" {
  api_id             = aws_apigatewayv2_api.http_api.id
  route_key          = "POST /admin/carry-forward"
  target             = "integrations/${aws_apigatewayv2_integration.carry_forward.id}"
  authorization_type = "JWT"
  authorizer_id      = aws_apigatewayv2_authorizer.cognito.id
}

# Public Signed-Token Route (Manager/HR email link secured by HMAC SHA-256)
resource "aws_apigatewayv2_route" "email_action" {
  api_id    = aws_apigatewayv2_api.http_api.id
  route_key = "GET /leaves/email-action"
  target    = "integrations/${aws_apigatewayv2_integration.decision.id}"
}

# Lambda Permissions for API Gateway
resource "aws_lambda_permission" "apigw_query" {
  statement_id  = "AllowAPIGatewayQuery"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.query_handler.function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_apigatewayv2_api.http_api.execution_arn}/*/*"
}

resource "aws_lambda_permission" "apigw_submit" {
  statement_id  = "AllowAPIGatewaySubmit"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.submit_handler.function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_apigatewayv2_api.http_api.execution_arn}/*/*"
}

resource "aws_lambda_permission" "apigw_decision" {
  statement_id  = "AllowAPIGatewayDecision"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.decision_handler.function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_apigatewayv2_api.http_api.execution_arn}/*/*"
}

resource "aws_lambda_permission" "apigw_carry_forward" {
  statement_id  = "AllowAPIGatewayCarryForward"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.weekly_carryforward.function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_apigatewayv2_api.http_api.execution_arn}/*/*"
}
