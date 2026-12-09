resource "random_string" "suffix" {
  length  = 6
  upper   = false
  special = false
}

resource "aws_cognito_user_pool" "main" {
  name                     = "${var.project_name}-user-pool"
  username_attributes      = ["email"]
  auto_verified_attributes = ["email"]

  schema {
    name                = "employee_id"
    attribute_data_type = "String"
    mutable             = true
    required            = false

    string_attribute_constraints {
      min_length = 1
      max_length = 64
    }
  }

  password_policy {
    minimum_length    = 8
    require_lowercase = true
    require_numbers   = true
    require_symbols   = false
    require_uppercase = true
  }

  tags = {
    Project = var.project_name
  }
}

resource "aws_cognito_user_pool_domain" "main" {
  domain       = var.cognito_domain_prefix != "" ? var.cognito_domain_prefix : "${var.project_name}-auth-${random_string.suffix.result}"
  user_pool_id = aws_cognito_user_pool.main.id
}

resource "aws_cognito_user_pool_client" "spa" {
  name         = "${var.project_name}-spa-client"
  user_pool_id = aws_cognito_user_pool.main.id

  generate_secret                      = false
  allowed_oauth_flows_user_pool_client = true
  allowed_oauth_flows                  = ["code"]
  allowed_oauth_scopes                 = ["openid", "email", "profile"]
  supported_identity_providers         = ["COGNITO"]

  callback_urls = [
    "http://localhost:5173/"
  ]

  logout_urls = [
    "http://localhost:5173/"
  ]

  explicit_auth_flows = [
    "ALLOW_USER_SRP_AUTH",
    "ALLOW_REFRESH_TOKEN_AUTH",
    "ALLOW_USER_PASSWORD_AUTH"
  ]
}

resource "aws_cognito_user_group" "employee" {
  name         = "Employee"
  user_pool_id = aws_cognito_user_pool.main.id
  description  = "Standard employees applying for leave"
}

resource "aws_cognito_user_group" "manager" {
  name         = "Manager"
  user_pool_id = aws_cognito_user_pool.main.id
  description  = "Managers who review leave requests"
}

resource "aws_cognito_user_group" "hr_admin" {
  name         = "HR_Admin"
  user_pool_id = aws_cognito_user_pool.main.id
  description  = "HR Administrators for >5 day escalations and rule configuration"
}

# Pre-create test users in Cognito and assign them to groups
resource "aws_cognito_user" "test_employee" {
  count        = var.employee_email != "" ? 1 : 0
  user_pool_id = aws_cognito_user_pool.main.id
  username     = var.employee_email
  password     = var.default_user_password

  attributes = {
    email                = var.employee_email
    email_verified       = "true"
    name                 = "Test Employee"
    "custom:employee_id" = "EMP-101"
  }

  lifecycle {
    ignore_changes = [password]
  }
}

resource "aws_cognito_user_in_group" "test_employee_group" {
  count        = var.employee_email != "" ? 1 : 0
  user_pool_id = aws_cognito_user_pool.main.id
  group_name   = aws_cognito_user_group.employee.name
  username     = aws_cognito_user.test_employee[0].username
}

resource "aws_cognito_user" "test_manager" {
  user_pool_id = aws_cognito_user_pool.main.id
  username     = var.manager_email
  password     = var.default_user_password

  attributes = {
    email                = var.manager_email
    email_verified       = "true"
    name                 = "Manager"
    "custom:employee_id" = "MGR-201"
  }

  lifecycle {
    ignore_changes = [password]
  }
}

resource "aws_cognito_user_in_group" "test_manager_group" {
  user_pool_id = aws_cognito_user_pool.main.id
  group_name   = aws_cognito_user_group.manager.name
  username     = aws_cognito_user.test_manager.username
}

resource "aws_cognito_user" "test_hr" {
  user_pool_id = aws_cognito_user_pool.main.id
  username     = var.hr_email
  password     = var.default_user_password

  attributes = {
    email                = var.hr_email
    email_verified       = "true"
    name                 = "HR Admin"
    "custom:employee_id" = "HR-301"
  }

  lifecycle {
    ignore_changes = [password]
  }
}

resource "aws_cognito_user_in_group" "test_hr_group" {
  user_pool_id = aws_cognito_user_pool.main.id
  group_name   = aws_cognito_user_group.hr_admin.name
  username     = aws_cognito_user.test_hr.username
}
