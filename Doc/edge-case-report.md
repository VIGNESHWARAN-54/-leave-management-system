# LeaveFlow — Edge Case Report

**Project:** Smart Leave & Absence Management Engine (LeaveFlow)  
**Region:** `ap-south-2` (AWS Serverless Architecture)  
**Primary Sources Verified:**
- `backend/lambdas/submit-handler/index.mjs`
- `backend/lambdas/decision-handler/index.mjs`
- `backend/lambdas/finalize-handler/index.mjs`
- `step-functions/leave-approval.asl.json`

---

## Executive Summary

| Edge Case | Trigger Condition | Enforcing Component | Resulting Status | Balance Impact | Employee Notification |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **1. Insufficient Balance (Submit)** | `balance.remaining < days` | `leaveflow-submit-handler` | `AUTO_REJECTED` | None (no deduction) | SES email: *Auto-Rejected (Insufficient Balance)* |
| **1b. Insufficient Balance (Concurrent Race)** | Two valid pending requests approved concurrently; `remaining < :d` fails at finalization | `leaveflow-finalize-handler` (`ConditionExpression`) | `REJECTED` | None (atomic guard prevents negative balance) | SES email: *Rejected* (`Insufficient remaining balance at final approval time.`) |
| **2. Overlapping Dates** | Existing `APPROVED` leave overlaps (`aStart <= bEnd && aEnd >= bStart`) | `leaveflow-submit-handler` | `AUTO_REJECTED` | None (no deduction) | SES email: *Auto-Rejected (Date Conflict)* |
| **3. Manager / HR Inaction (48 Hours)** | No `SendTaskSuccess` callback within `172800` seconds | AWS Step Functions (`TimeoutSeconds: 172800`) → `MarkTimedOut` → `leaveflow-finalize-handler` | `REJECTED` | None (`task_token` removed, balance untouched) | SES email: *Rejected* (`Auto-rejected due to approver inaction after 48 hours`) |
| **4. Late / Invalid Email Link** | Approver clicks link after finalization/timeout, for wrong stage, or with tampered HMAC token | `leaveflow-decision-handler` | Unchanged (`409` or `403`) | None | N/A (HTTP `403` / `409` returned to caller) |

---

## 1. Insufficient Leave Balance

### 1.1 Submission-Time Quota Check (`submit-handler/index.mjs`)
1. `calcDays(start_date, end_date)` calculates inclusive UTC calendar days (`Math.round((e - s) / 86400000) + 1`). Invalid date ranges (`days <= 0`) immediately return HTTP `400` (`End date must be on or after start date.`).
2. `submit-handler` loads the dynamic leave policy from `leave_config` (`CONFIG_TABLE`) and retrieves (or initializes) the employee's yearly record in `leave_balances` (`BALANCES_TABLE`) using key `{ employee_id, balance_key: "${leave_type}#${year}" }`.
3. It checks:
   ```js
   if (balance.remaining < days)
   ```
4. **System Behavior when `remaining < days`:**
   - **No Workflow Started:** AWS Step Functions (`StartExecutionCommand`) is **not** invoked, and no SNS notification is sent to Manager or HR.
   - **No Balance Deduction:** `leave_balances` remains unchanged.
   - **Audit Record Created:** A record is written to `leave_requests` with:
     - `status`: `'AUTO_REJECTED'`
     - `requires_hr_approval`: `false`
     - `manager_decision`: `'SKIPPED'`
     - `hr_decision`: `'SKIPPED'`
     - `rejection_reason`: ``Insufficient ${cfg.display_name} balance: requested ${days} day(s), available ${balance.remaining} day(s).``
   - **Employee Notified:** Amazon SES sends an email with subject ``Leave Request ${requestId} Auto-Rejected (Insufficient Balance)`` containing `autoRejected.rejection_reason`.
   - **API Response:** Returns HTTP `200` with the saved `autoRejected` JSON object so the frontend displays the rejection reason immediately.

### 1.2 Concurrent Approval Race-Condition Guard (`finalize-handler/index.mjs`)
Because balances are deducted only upon **final approval** (so pending or rejected requests never lock quota prematurely), an employee with `5` days remaining could submit two separate `4`-day requests on different dates while both are `PENDING_MANAGER`.
- When the first request is approved, `finalize-handler` executes an atomic DynamoDB conditional update on `leave_balances`:
  ```js
  UpdateExpression: 'SET used = used + :d, remaining = remaining - :d',
  ConditionExpression: 'remaining >= :d',
  ExpressionAttributeValues: { ':d': request.days }
  ```
- When the second request reaches `FinalizeApproval`, `remaining` is now `1 < 4`, so DynamoDB rejects the conditional write (`ConditionalCheckFailedException`).
- `finalize-handler` catches the error, leaves `leave_balances` untouched (guaranteeing `remaining` can never become negative), sets `leave_requests.status = 'REJECTED'`, removes `task_token`, sets `rejection_reason = 'Insufficient remaining balance at final approval time.'`, and notifies the employee via SES.

### How to Test & Verify
1. Log in as Employee (`EMP-101`) and check remaining balance (e.g., `Casual Leave` = `10` days left).
2. Submit a leave request for `12` days (exceeding `remaining`).
3. **Expected Outcome:**
   - UI shows the request immediately under Leave History with status `AUTO_REJECTED` and reason `Insufficient Casual Leave balance: requested 12 day(s), available 10 day(s).`
   - `leave_balances` remains `remaining: 10`, `used: 0`.
   - No new execution appears in AWS Step Functions (`leaveflow-approval-workflow`).
   - Employee receives the SES auto-rejection email.

---

## 2. Overlapping Leave Dates

### 2.1 Conflict Detection Logic (`submit-handler/index.mjs`)
Before checking leave balance, `submit-handler` queries `leave_requests` (`REQUESTS_TABLE`) for all requests belonging to `employee_id`:
```js
function overlaps(aStart, aEnd, bStart, bEnd) {
  return aStart <= bEnd && aEnd >= bStart;
}

const conflict = (existingReqs.Items || []).find(
  (r) => r.status === 'APPROVED' && overlaps(start_date, end_date, r.start_date, r.end_date)
);
```

### 2.2 Key Rules & Edge Scenarios Covered
- **Inclusive Interval Math (`aStart <= bEnd && aEnd >= bStart`):** Catches exact duplicate date ranges, single-day boundary overlaps (end date equals existing start date), partial overlaps, ranges completely inside an approved leave, and ranges completely enclosing an approved leave.
- **Scoped to `APPROVED` Requests:** Only existing `status === 'APPROVED'` items trigger a conflict. Previously `REJECTED` or `AUTO_REJECTED` requests do not block re-applying for those dates.
- **Order of Evaluation:** Overlap validation executes **before** the balance check, ensuring date conflicts are reported clearly even if balance is low or sufficient.

### 2.3 System Behavior when Overlap is Detected
- **No Workflow Started & No Balance Deducted:** Step Functions is skipped and `leave_balances` is untouched.
- **Audit Record Created:** `leave_requests` stores the request with:
  - `status`: `'AUTO_REJECTED'`
  - `requires_hr_approval`: `false`
  - `manager_decision`: `'SKIPPED'`
  - `hr_decision`: `'SKIPPED'`
  - `rejection_reason`: ``Overlaps with already approved leave ${conflict.request_id} (${conflict.start_date} to ${conflict.end_date}).``
- **Employee Notified:** Amazon SES sends an email with subject ``Leave Request ${requestId} Auto-Rejected (Date Conflict)`` containing `autoRejected.rejection_reason`.
- **API Response:** Returns HTTP `200` with the `autoRejected` item.

### How to Test & Verify
1. Submit a short leave request (e.g., `2026-12-22` to `2026-12-23`) as Employee (`EMP-101`) and approve it as Manager (`MGR-201`) so its status becomes `APPROVED`.
2. As Employee (`EMP-101`), submit a second request whose dates touch or overlap (`2026-12-23` to `2026-12-24`).
3. **Expected Outcome:**
   - Status immediately becomes `AUTO_REJECTED` with reason referencing the exact approved `request_id` and date range.
   - `leave_balances` is not deducted for the conflicting request.
   - Employee receives the SES `Auto-Rejected (Date Conflict)` email.

---

## 3. Manager (or HR) Inaction After 48 Hours

### 3.1 Step Functions Wait-for-Callback Timeout (`step-functions/leave-approval.asl.json`)
Human approvals can take hours or days, which exceeds AWS Lambda's 15-minute maximum execution time. LeaveFlow uses AWS Step Functions (`Standard` workflow) with the `.waitForTaskToken` callback pattern in both approval states:
- **`WaitForManagerApproval`** (`"TimeoutSeconds": 172800`)
- **`WaitForHRApproval`** (`"TimeoutSeconds": 172800`)

(`172,800` seconds = `48 hours`.)

Both states define a `"Catch"` handler for `States.Timeout`:
```json
"Catch": [
  {
    "ErrorEquals": ["States.Timeout"],
    "ResultPath": "$.errorInfo",
    "Next": "MarkTimedOut"
  },
  {
    "ErrorEquals": ["States.TaskFailed"],
    "ResultPath": "$.errorInfo",
    "Next": "MarkRejectedByApprover"
  }
]
```

### 3.2 Timeout Transition & Finalization (`MarkTimedOut` → `finalize-handler/index.mjs`)
1. When 48 hours elapse without `decision-handler` calling `SendTaskSuccessCommand`, Step Functions automatically raises `States.Timeout` and transitions to `MarkTimedOut`.
2. `MarkTimedOut` invokes `leaveflow-finalize-handler` with:
   - `action`: `'REJECT'`
   - `reason`: `'Auto-rejected due to approver inaction after 48 hours'`
   - `request`: `$`
3. Inside `finalize-handler/index.mjs`:
   - Updates `leave_requests`: sets `status = 'REJECTED'`, `rejection_reason = 'Auto-rejected due to approver inaction after 48 hours'`, updates `updated_at`, and executes `REMOVE task_token` so the expired token cannot be reused.
   - Leaves `leave_balances` completely untouched (`used` and `remaining` do not change).
   - Sends an SES email to the employee informing them of the rejection and reason.

### 3.3 Guard Against Late Approvals (`decision-handler/index.mjs`)
If the Manager clicks the old SNS email link or UI Approve button after the 48-hour timeout has already triggered:
- `decision-handler` reads the request from `leave_requests` and validates:
  ```js
  if (req.status !== 'PENDING_MANAGER' && req.status !== 'PENDING_HR') {
    return response(409, { message: `Request ${requestId} is already finalized (${req.status}).` }, isEmailGet);
  }
  ```
- It also checks `if (!req.task_token)` (HTTP `409`: `'Workflow task token is missing or already consumed.'`).
- Because status is already `REJECTED` and `task_token` was removed, late clicks are safely blocked with HTTP `409`.

### How to Test & Verify (Fast Simulation)
Because waiting 48 real hours is impractical during testing:
1. Temporarily inspect `WaitForManagerApproval` in `leaveflow-approval-workflow` and test with a short timeout (e.g., `60` seconds) in a non-production test or verify the state definition (`"TimeoutSeconds": 172800` + `"ErrorEquals": ["States.Timeout"]` → `"Next": "MarkTimedOut"`).
2. Submit a leave request and take no action as Manager until the timeout elapses.
3. **Expected Outcome:**
   - Step Functions execution graph turns green through `WaitForManagerApproval` (caught `States.Timeout`) → `MarkTimedOut` → `End`.
   - `leave_requests` updates to `status: REJECTED`, `rejection_reason: "Auto-rejected due to approver inaction after 48 hours"`, and `task_token` is removed.
   - `leave_balances` remains unchanged.
   - Clicking the old SNS Approve email link returns `409` (`already finalized (REJECTED)`).

---

## 4. Supporting Security Edge Case: Tampered or Wrong-Stage Email Tokens

Because `GET /leaves/email-action` is an unauthenticated HTTP API route (no Cognito JWT required so Managers/HR can act directly from email), `decision-handler/index.mjs` enforces cryptographic and stage checks:
- **HMAC-SHA256 Signature Check:** Signs `${employeeId}:${requestId}:${stage}` with `TOKEN_SECRET` and verifies with constant-time `crypto.timingSafeEqual`. Tampered query parameters or modified `stage`/`decision` values return HTTP `403` (`Invalid or expired signed approval token.`).
- **Stage Mismatch Check:** `stageParam !== currentStage` returns HTTP `403`, preventing a Manager email link from being replayed during the `PENDING_HR` stage.
