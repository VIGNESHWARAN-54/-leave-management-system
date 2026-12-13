# 1. leave_requests table (PK: employee_id, SK: request_id + GSI status-index)
resource "aws_dynamodb_table" "leave_requests" {
  name         = "leave_requests"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "employee_id"
  range_key    = "request_id"

  attribute {
    name = "employee_id"
    type = "S"
  }

  attribute {
    name = "request_id"
    type = "S"
  }

  attribute {
    name = "status"
    type = "S"
  }

  attribute {
    name = "created_at"
    type = "S"
  }

  global_secondary_index {
    name            = "status-index"
    hash_key        = "status"
    range_key       = "created_at"
    projection_type = "ALL"
  }

  tags = {
    Project = var.project_name
  }
}

# 2. leave_balances table (PK: employee_id, SK: balance_key = <leave_type>#<year>)
resource "aws_dynamodb_table" "leave_balances" {
  name         = "leave_balances"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "employee_id"
  range_key    = "balance_key"

  attribute {
    name = "employee_id"
    type = "S"
  }

  attribute {
    name = "balance_key"
    type = "S"
  }

  tags = {
    Project = var.project_name
  }
}

# 3. leave_config table (PK: leave_type) — dynamic rules without hardcoding
resource "aws_dynamodb_table" "leave_config" {
  name         = "leave_config"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "leave_type"

  attribute {
    name = "leave_type"
    type = "S"
  }

  tags = {
    Project = var.project_name
  }
}

# Seed default leave types into leave_config
locals {
  default_leave_rules = {
    sick = {
      leave_type            = { S = "sick" }
      display_name          = { S = "Sick Leave" }
      annual_quota          = { N = "12" }
      carry_forward_allowed = { BOOL = false }
      max_carry_forward     = { N = "0" }
      requires_hr_over_days = { N = "5" }
      color                 = { S = "#ef4444" }
      description           = { S = "Medical recovery, doctor appointments, and health emergencies." }
    }
    casual = {
      leave_type            = { S = "casual" }
      display_name          = { S = "Casual Leave" }
      annual_quota          = { N = "10" }
      carry_forward_allowed = { BOOL = false }
      max_carry_forward     = { N = "0" }
      requires_hr_over_days = { N = "5" }
      color                 = { S = "#f59e0b" }
      description           = { S = "Short-notice personal matters and errands." }
    }
    earned = {
      leave_type            = { S = "earned" }
      display_name          = { S = "Earned / Annual Leave" }
      annual_quota          = { N = "18" }
      carry_forward_allowed = { BOOL = true }
      max_carry_forward     = { N = "8" }
      requires_hr_over_days = { N = "5" }
      color                 = { S = "#3b82f6" }
      description           = { S = "Planned vacations and extended personal time off." }
    }
    unpaid = {
      leave_type            = { S = "unpaid" }
      display_name          = { S = "Unpaid Leave (LOP)" }
      annual_quota          = { N = "30" }
      carry_forward_allowed = { BOOL = false }
      max_carry_forward     = { N = "0" }
      requires_hr_over_days = { N = "5" }
      color                 = { S = "#8b5cf6" }
      description           = { S = "Loss-of-pay leave when paid quotas are exhausted." }
    }
  }
}

resource "aws_dynamodb_table_item" "seed_leave_config" {
  for_each   = local.default_leave_rules
  table_name = aws_dynamodb_table.leave_config.name
  hash_key   = aws_dynamodb_table.leave_config.hash_key
  item       = jsonencode(each.value)

  # Seed once on creation; never overwrite HR Admin quota edits on future applies
  lifecycle {
    ignore_changes = [item]
  }
}
