# SES verified email identities (automatically deduplicates identical addresses)
locals {
  ses_emails = toset(compact([
    var.from_email,
    var.employee_email,
    var.manager_email,
    var.hr_email
  ]))
}

resource "aws_ses_email_identity" "verified_emails" {
  for_each = local.ses_emails
  email    = each.value
}

# SNS Topic for Manager Approval Notifications
resource "aws_sns_topic" "manager_notifications" {
  name = "${var.project_name}-manager-notifications"
}

resource "aws_sns_topic_subscription" "manager_email" {
  topic_arn = aws_sns_topic.manager_notifications.arn
  protocol  = "email"
  endpoint  = var.manager_email
}

# SNS Topic for HR Admin Escalation Notifications (>5 days)
resource "aws_sns_topic" "hr_notifications" {
  name = "${var.project_name}-hr-notifications"
}

resource "aws_sns_topic_subscription" "hr_email" {
  topic_arn = aws_sns_topic.hr_notifications.arn
  protocol  = "email"
  endpoint  = var.hr_email
}
