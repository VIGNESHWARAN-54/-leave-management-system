resource "aws_cloudwatch_event_rule" "weekly_carry_forward" {
  name                = "${var.project_name}-weekly-carry-forward"
  description         = "Runs every Monday at 09:00 UTC to apply carry-forward balances and email summaries via SES"
  schedule_expression = "cron(0 9 ? * MON *)"
}

resource "aws_cloudwatch_event_target" "weekly_carry_forward_target" {
  rule      = aws_cloudwatch_event_rule.weekly_carry_forward.name
  target_id = "WeeklyCarryForwardLambda"
  arn       = aws_lambda_function.weekly_carryforward.arn
}

resource "aws_lambda_permission" "allow_eventbridge" {
  statement_id  = "AllowExecutionFromEventBridge"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.weekly_carryforward.function_name
  principal     = "events.amazonaws.com"
  source_arn    = aws_cloudwatch_event_rule.weekly_carry_forward.arn
}
