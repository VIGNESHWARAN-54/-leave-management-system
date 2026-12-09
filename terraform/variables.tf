variable "aws_region" {
  description = "AWS region to deploy all LeaveFlow resources"
  type        = string
  default     = "ap-south-2"
}

variable "project_name" {
  description = "Prefix used for naming AWS resources"
  type        = string
  default     = "leaveflow"
}

variable "from_email" {
  description = "Verified SES sender email address"
  type        = string
}

variable "employee_email" {
  description = "Test employee email address (for Cognito user + SES verification)"
  type        = string
  default     = ""
}

variable "manager_email" {
  description = "Manager email address for SNS approval alerts and Cognito user"
  type        = string
}

variable "hr_email" {
  description = "HR Admin email address for SNS escalation alerts (>5 days) and Cognito user"
  type        = string
}

variable "default_user_password" {
  description = "Initial password for Terraform-created Cognito test users"
  type        = string
  sensitive   = true
  default     = "LeaveFlow@2026"
}

variable "cognito_domain_prefix" {
  description = "Globally unique Cognito Hosted UI domain prefix (lowercase letters, numbers, hyphens)"
  type        = string
  default     = ""
}

variable "s3_bucket_name" {
  description = "Optional globally unique S3 bucket name for static frontend hosting"
  type        = string
  default     = ""
}
