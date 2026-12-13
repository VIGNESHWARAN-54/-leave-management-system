# LeaveFlow — Balance Logic & Quota Enforcement Walkthrough

## 1. Overview
LeaveFlow enforces leave quotas dynamically without hardcoded limits, prevents double counting across multi-level approvals, detects overlapping approved dates, and automates carry-forward credits and weekly balance summaries.

---

## 2. DynamoDB Data Model for Balances & Rules

| Table | Keys | Key Attributes | Purpose |
|---|---|---|---|
| **`leave_config`** | PK: `leave_type` (`S`) | `display_name`, `annual_quota`, `carry_forward_allowed`, `max_carry_forward`, `requires_hr_over_days` (`5`), `color`, `description` | Dynamic leave policy rules (HR editable without code changes) |
| **`leave_balances`** | PK: `employee_id` (`S`)<br>SK: `balance_key` (`S`: `<type>#<year>`) | `allocated`, `carry_forward`, `used`, `remaining`, `carry_forward_applied`, `last_carry_forward_check`, `employee_email` | One balance record per leave type per year per employee |
| **`leave_requests`** | PK: `employee_id` (`S`)<br>SK: `request_id` (`S`)<br>GSI: `status-index` | `leave_type`, `start_date`, `end_date`, `days`, `status`, `requires_hr_approval`, `rejection_reason`, `task_token` | Application state, conflict checking & approval tracking |

### Default Seeded Leave Rules (`leave_config`)
| `leave_type` | `annual_quota` | `carry_forward_allowed` | `max_carry_forward` | `requires_hr_over_days` |
|---|---|---|---|---|
| `sick` | `12` | `false` | `0` | `5` |
| `casual` | `10` | `false` | `0` | `5` |
| `earned` | `18` | `true` | `8` | `5` |
| `unpaid` | `30` | `false` | `0` | `5` |

*(Terraform seeds `leave_config` once using `lifecycle { ignore_changes = [item] }` in [dynamodb.tf](file:///d:/AWS%20Cloud%20Intern/Month-2/Task-1/terraform/dynamodb.tf) so HR updates are never overwritten on future applies.)*

---

## 3. Balance Calculation Formula & Live Config Sync
For every `(employee_id, leave_type, year)` record in `leave_balances`:

$$\text{remaining} = \max\bigl(0,\; \text{allocated} + \text{carry\_forward} - \text{used}\bigr)$$

### How HR Rule Changes Propagate Without Code Changes
1. HR Admin updates `annual_quota` in the UI (`PUT /config/{leave_type}`).
2. `leaveflow-query-handler` updates `leave_config` and immediately scans `leave_balances` for current-year records of that `leave_type`, recalculating `allocated` and `remaining`.
3. Additionally, both `GET /balances` ([query-handler](file:///d:/AWS%20Cloud%20Intern/Month-2/Task-1/backend/lambdas/query-handler/index.mjs)) and `POST /leaves` ([submit-handler](file:///d:/AWS%20Cloud%20Intern/Month-2/Task-1/backend/lambdas/submit-handler/index.mjs)) verify `Number(bal.allocated) === Number(cfg.annual_quota)` and auto-sync if `leave_config` was edited directly in DynamoDB.

---

## 4. Quota Enforcement & Conflict Detection on Submission (`submit-handler`)
When an employee submits a leave request (`POST /leaves`):

1. **Duration Validation:**
   - Computes inclusive days: `days = (end_date - start_date) + 1`. Rejects `days <= 0`.
2. **Policy Lookup:**
   - Fetches the leave rule from `leave_config` (`leave_type`). Unknown types return `400`.
3. **Conflict Detection (Overlapping Approved Dates):**
   - Queries `leave_requests` for `employee_id` and checks all records with `status === "APPROVED"` using interval overlap: `start_date <= r.end_date && end_date >= r.start_date`.
   - If any overlap exists → saves `status = "AUTO_REJECTED"` with the conflicting `request_id` and date range, sends an **SES** email, and **does not start Step Functions**.
4. **Balance Initialization & Quota Enforcement:**
   - Reads `leave_balances` (`employee_id`, `<leave_type>#<year>`). If absent, initializes a record using `cfg.annual_quota`.
   - Checks `balance.remaining < days`:
     - If insufficient → saves `status = "AUTO_REJECTED"` (`"Insufficient <Type> balance: requested X day(s), available Y day(s)"`), sends an **SES** email, and **does not start Step Functions**.
5. **Valid Submission (`PENDING_MANAGER`):**
   - Saves request with `requires_hr_approval = days > (cfg.requires_hr_over_days ?? 5)`.
   - **`leave_balances` is NOT decremented yet.**
   - Starts AWS Step Functions (`leaveflow-approval-workflow`) and sends an **SES** confirmation email.

---

## 5. Preventing Double Counting (Deferred Atomic Decrement)
- While a request is `PENDING_MANAGER` or `PENDING_HR`, `leave_balances.used` and `leave_balances.remaining` remain unchanged. The UI computes `pending_days` dynamically from active pending requests so employees see both remaining and pending days separately.
- **Only** when Step Functions reaches `FinalizeApproval` (`leaveflow-finalize-handler`) does the system deduct the balance using an **atomic DynamoDB conditional update** ([finalize-handler](file:///d:/AWS%20Cloud%20Intern/Month-2/Task-1/backend/lambdas/finalize-handler/index.mjs)):

```text
UpdateExpression:    SET used = used + :d, remaining = remaining - :d
ConditionExpression: remaining >= :d
```

- **Concurrent Race-Condition Protection:** If two 8-day requests are submitted simultaneously when `remaining = 10`, both pass initial submission. When the first is approved, `remaining` atomically drops to `2`. When the second reaches `FinalizeApproval`, `ConditionExpression: remaining >= 8` fails safely—the request is marked `REJECTED` (`"Insufficient remaining balance at final approval time"`) and the balance never goes negative.
- **Rejections & 48-Hour Timeouts:** If Manager rejects, HR Admin rejects, or Step Functions times out after `172800` seconds (48 hours), `MarkRejectedByApprover` / `MarkTimedOut` marks the request `REJECTED` without touching `leave_balances`.

---

## 6. Weekly Carry-Forward & Balance Summaries (`weekly-carryforward`)
Triggered every Monday at `09:00 UTC` via **Amazon EventBridge Scheduler** (`cron(0 9 ? * MON *)`), or manually by HR Admin (`POST /admin/carry-forward`):

1. Scans `leave_config` and `leave_balances`.
2. For each current-year record where `cfg.carry_forward_allowed === true` and `!bal.carry_forward_applied`:
   - Looks up prior-year balance (`<employee_id>::<leave_type>#<year-1>`).
   - Calculates `eligibleCf = Math.min(Math.max(0, prevBal.remaining || 0), cfg.max_carry_forward)`.
   - Credits `delta = Math.max(0, eligibleCf - (bal.carry_forward || 0))` into `carry_forward` and `remaining`, and sets `carry_forward_applied = true` so subsequent weekly runs are idempotent and never double-credit.
3. Sends each employee with a stored `employee_email` a weekly balance summary email via **Amazon SES** listing `remaining`, `used`, and `carry_forward` per leave type.

---

## 7. Worked Scenarios

| Scenario | Initial Balance | Request | Outcome | Final Balance |
|---|---|---|---|---|
| **A. Normal Approval (3d Sick)** | `allocated: 12, used: 0, remaining: 12` | `3` days Sick | `PENDING_MANAGER` → Manager approves → `APPROVED` | `used: 3, remaining: 9` |
| **B. Insufficient Balance** | `remaining: 9` | `12` days Sick | Immediately `AUTO_REJECTED` + SES email (Step Functions skipped) | `used: 3, remaining: 9` (unchanged) |
| **C. Concurrent Approval Guard** | `remaining: 10` | Two separate `8`-day requests | 1st approves (`remaining → 2`); 2nd fails `ConditionExpression` → `REJECTED` | `remaining: 2` (never negative) |
| **D. Year-End Carry-Forward** | 2025 Earned `remaining: 10`; 2026 `allocated: 18` | Weekly EventBridge job | `max_carry_forward: 8` caps credit at `+8` (`carry_forward_applied = true`) | `allocated: 18, carry_forward: 8, remaining: 26` |
