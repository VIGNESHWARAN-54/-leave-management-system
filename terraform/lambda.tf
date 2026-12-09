resource "random_password" "hmac_token_secret" {
  length  = 32
  special = false
}

# Package each Node.js 20.x Lambda function into .build/
data "archive_file" "submit_handler" {
  type        = "zip"
  source_dir  = "${path.module}/../backend/lambdas/submit-handler"
  output_path = "${path.module}/.build/submit-handler.zip"
}

data "archive_file" "decision_handler" {
  type        = "zip"
  source_dir  = "${path.module}/../backend/lambdas/decision-handler"
  output_path = "${path.module}/.build/decision-handler.zip"
}

data "archive_file" "finalize_handler" {
  type        = "zip"
  source_dir  = "${path.module}/../backend/lambdas/finalize-handler"
  output_path = "${path.module}/.build/finalize-handler.zip"
}

data "archive_file" "query_handler" {
  type        = "zip"
  source_dir  = "${path.module}/../backend/lambdas/query-handler"
  output_path = "${path.module}/.build/query-handler.zip"
}

data "archive_file" "weekly_carryforward" {
  type        = "zip"
  source_dir  = "${path.module}/../backend/lambdas/weekly-carryforward"
  output_path = "${path.module}/.build/weekly-carryforward.zip"
}

resource "aws_lambda_function" "submit_handler" {
  function_name    = "${var.project_name}-submit-handler"
  role             = aws_iam_role.lambda_exec.arn
  handler          = "index.handler"
  runtime          = "nodejs20.x"
  timeout          = 15
  filename         = data.archive_file.submit_handler.output_path
  source_code_hash = data.archive_file.submit_handler.output_base64sha256

  environment {
    variables = {
      REQUESTS_TABLE    = aws_dynamodb_table.leave_requests.name
      BALANCES_TABLE    = aws_dynamodb_table.leave_balances.name
      CONFIG_TABLE      = aws_dynamodb_table.leave_config.name
      STATE_MACHINE_ARN = aws_sfn_state_machine.leave_approval.arn
      FROM_EMAIL        = var.from_email
    }
  }
}

resource "aws_lambda_function" "decision_handler" {
  function_name    = "${var.project_name}-decision-handler"
  role             = aws_iam_role.lambda_exec.arn
  handler          = "index.handler"
  runtime          = "nodejs20.x"
  timeout          = 15
  filename         = data.archive_file.decision_handler.output_path
  source_code_hash = data.archive_file.decision_handler.output_base64sha256

  environment {
    variables = {
      REQUESTS_TABLE    = aws_dynamodb_table.leave_requests.name
      MANAGER_TOPIC_ARN = aws_sns_topic.manager_notifications.arn
      HR_TOPIC_ARN      = aws_sns_topic.hr_notifications.arn
      TOKEN_SECRET      = random_password.hmac_token_secret.result
      API_BASE_URL      = aws_apigatewayv2_api.http_api.api_endpoint
    }
  }
}

resource "aws_lambda_function" "finalize_handler" {
  function_name    = "${var.project_name}-finalize-handler"
  role             = aws_iam_role.lambda_exec.arn
  handler          = "index.handler"
  runtime          = "nodejs20.x"
  timeout          = 15
  filename         = data.archive_file.finalize_handler.output_path
  source_code_hash = data.archive_file.finalize_handler.output_base64sha256

  environment {
    variables = {
      REQUESTS_TABLE = aws_dynamodb_table.leave_requests.name
      BALANCES_TABLE = aws_dynamodb_table.leave_balances.name
      FROM_EMAIL     = var.from_email
    }
  }
}

resource "aws_lambda_function" "query_handler" {
  function_name    = "${var.project_name}-query-handler"
  role             = aws_iam_role.lambda_exec.arn
  handler          = "index.handler"
  runtime          = "nodejs20.x"
  timeout          = 15
  filename         = data.archive_file.query_handler.output_path
  source_code_hash = data.archive_file.query_handler.output_base64sha256

  environment {
    variables = {
      REQUESTS_TABLE = aws_dynamodb_table.leave_requests.name
      BALANCES_TABLE = aws_dynamodb_table.leave_balances.name
      CONFIG_TABLE   = aws_dynamodb_table.leave_config.name
    }
  }
}

resource "aws_lambda_function" "weekly_carryforward" {
  function_name    = "${var.project_name}-weekly-carryforward"
  role             = aws_iam_role.lambda_exec.arn
  handler          = "index.handler"
  runtime          = "nodejs20.x"
  timeout          = 30
  filename         = data.archive_file.weekly_carryforward.output_path
  source_code_hash = data.archive_file.weekly_carryforward.output_base64sha256

  environment {
    variables = {
      BALANCES_TABLE = aws_dynamodb_table.leave_balances.name
      CONFIG_TABLE   = aws_dynamodb_table.leave_config.name
      FROM_EMAIL     = var.from_email
    }
  }
}
