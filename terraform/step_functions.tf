resource "aws_sfn_state_machine" "leave_approval" {
  name     = "${var.project_name}-approval-workflow"
  role_arn = aws_iam_role.sfn_exec.arn
  type     = "STANDARD"

  definition = templatefile("${path.module}/../step-functions/leave-approval.asl.json", {
    DecisionLambdaArn = aws_lambda_function.decision_handler.arn
    FinalizeLambdaArn = aws_lambda_function.finalize_handler.arn
  })

  tags = {
    Project = var.project_name
  }
}
