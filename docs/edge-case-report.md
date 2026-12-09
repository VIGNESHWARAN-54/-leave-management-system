# Edge Case & Resilience Report

## 1. Insufficient Balance on Submission
- **Scenario:** Employee requests 15 days of `casual` leave when `remaining` is `8`.
- **Handling:** `leave-submit-handler` compares `balance.remaining < days` before starting Step Functions.
- **Result:** Request is saved in `leave_requests` with `status = "AUTO_REJECTED"`, `rejection_reason = "Insufficient Casual Leave balance: requested 15 day(s), available 8 day(s)."`, an **SES** rejection email is sent, and `leave_balances` is untouched.
- **Race-Condition Guard:** Even if two concurrent requests pass submission before either is approved, `leave-finalize-handler` uses DynamoDB `ConditionExpression: remaining >= :d` on final approval so balance can never go negative.

## 2. Overlapping Approved Dates
- **Scenario:** Employee already has an `APPROVED` leave from `2026-06-10` to `2026-06-14` and submits another request for `2026-06-12` to `2026-06-15`.
- **Handling:** `leave-submit-handler` queries `leave_requests` by `employee_id` and checks `startA <= endB && endA >= startB` against all `APPROVED` records.
- **Result:** Duplicate/overlapping submission is saved as `AUTO_REJECTED` with the conflicting `request_id` and date range in `rejection_reason`, and notified via **SES**.

## 3. Manager (or HR) Inaction After 48 Hours
- **Scenario:** Manager does not click Approve/Reject in the SNS email link or web console within 48 hours.
- **Handling:** Both `WaitForManagerApproval` and `WaitForHRApproval` states in [leave-approval.asl.json](file:///d:/AWS%20Cloud%20Intern/Month-2/Task-1/step-functions/leave-approval.asl.json) set `"TimeoutSeconds": 172800` (48 hours) with a `Catch` block on `"States.Timeout"`.
- **Result:** Step Functions automatically routes to `MarkTimedOut` → `leave-finalize-handler` sets `status = "REJECTED"`, `rejection_reason = "Auto-rejected due to approver inaction after 48 hours"`, deletes `task_token`, leaves `leave_balances` untouched, and emails the employee via **SES**.

## 4. Invalid or Reused Email Approval Links
- **Scenario:** Someone tampers with query parameters or clicks an already-processed signed email link.
- **Handling:** `leave-decision-handler` verifies the HMAC-SHA256 signature (`crypto.timingSafeEqual`) against `employee_id:request_id:stage` and checks `status` is still `PENDING_MANAGER` or `PENDING_HR`.
- **Result:** Tampered links return `403 Forbidden`; already-finalized requests return `409 Conflict` without re-triggering Step Functions or double-counting balances.
