output "aws_region" {
  value = var.aws_region
}

output "api_gateway_invoke_url" {
  description = "Paste into VITE_API_BASE_URL or AWS Config modal"
  value       = aws_apigatewayv2_api.http_api.api_endpoint
}

output "cognito_user_pool_id" {
  description = "Paste into VITE_COGNITO_USER_POOL_ID"
  value       = aws_cognito_user_pool.main.id
}

output "cognito_client_id" {
  description = "Paste into VITE_COGNITO_CLIENT_ID"
  value       = aws_cognito_user_pool_client.spa.id
}

output "cognito_hosted_ui_domain" {
  description = "Paste into VITE_COGNITO_DOMAIN"
  value       = "https://${aws_cognito_user_pool_domain.main.domain}.auth.${var.aws_region}.amazoncognito.com"
}

output "s3_bucket_name" {
  description = "Upload frontend/dist/ contents to this S3 bucket"
  value       = aws_s3_bucket.frontend.id
}

output "s3_website_url" {
  description = "Live S3 Static Website URL"
  value       = "http://${aws_s3_bucket_website_configuration.frontend.website_endpoint}/"
}

output "step_functions_state_machine_arn" {
  value = aws_sfn_state_machine.leave_approval.arn
}

output "sns_manager_topic_arn" {
  value = aws_sns_topic.manager_notifications.arn
}

output "sns_hr_topic_arn" {
  value = aws_sns_topic.hr_notifications.arn
}

output "frontend_env_snippet" {
  description = "Ready-to-paste contents for frontend/.env"
  value       = <<-EOT
    VITE_API_BASE_URL=${aws_apigatewayv2_api.http_api.api_endpoint}
    VITE_COGNITO_REGION=${var.aws_region}
    VITE_COGNITO_USER_POOL_ID=${aws_cognito_user_pool.main.id}
    VITE_COGNITO_CLIENT_ID=${aws_cognito_user_pool_client.spa.id}
    VITE_COGNITO_DOMAIN=https://${aws_cognito_user_pool_domain.main.domain}.auth.${var.aws_region}.amazoncognito.com
    VITE_COGNITO_REDIRECT_URI=http://${aws_s3_bucket_website_configuration.frontend.website_endpoint}/
  EOT
}
