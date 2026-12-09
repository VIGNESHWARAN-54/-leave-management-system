# Balance Logic & Quota Enforcement Walkthrough

## 1. Dynamic Configuration (`leave_config` Table)
- Leave types (`sick`, `casual`, `earned`, `unpaid`) and their annual quotas are stored in DynamoDB **`leave_config`** (`PK: leave_type`).
- Neither the Node.js frontend nor the Lambda handlers hardcode quotas. HR Admins can update `annual_quota` via the UI (`PUT /config/{leave_type}`) without deploying code.

## 2. Balance Storage (`leave_balances` Table)
- Partition Key: `employee_id` (String)
- Sort Key: `balance_key` (String, formatted as `<leave_type>#<year>`, e.g., `earned#2026`)
- Attributes: `allocated`, `carry_forward`, `used`, `remaining`

## 3. Quota Enforcement on Submission (`leave-submit-handler`)
1. Calculate inclusive leave days (`end_date - start_date + 1`).
2. Fetch the rule from `leave_config` for the requested `leave_type`.
3. Fetch the employee's `leave_balances` record for `<leave_type>#<year>` (initializing it from `leave_config.annual_quota` on first request).
4. Check `balance.remaining >= days`:
   - If insufficient → immediately persist the request as **`AUTO_REJECTED`** with `rejection_reason` and send an **SES** notification. Step Functions is **not** started.

## 4. Preventing Double Counting (Deferred Decrement)
- On valid submission, `leave_requests` is saved as `PENDING_MANAGER` and **`leave_balances` is NOT modified**.
- In the UI, pending days are calculated on the fly from `PENDING_MANAGER` / `PENDING_HR` requests and shown separately as `Pending: Xd`.
- **Only** when Step Functions reaches `FinalizeApproval` (`leave-finalize-handler`) does the system run an atomic DynamoDB conditional update:
  ```text
  UpdateExpression: SET used = used + :d, remaining = remaining - :d
  ConditionExpression: remaining >= :d
  ```
- If a request is rejected by the Manager, rejected by HR Admin, or times out after 48 hours, `leave_balances` remains untouched.

## 5. Weekly Carry-Forward (`leave-weekly-carryforward`)
- Triggered weekly by **Amazon EventBridge** (`cron(0 9 ? * MON *)`).
- Inspects `leave_config` where `carry_forward_allowed = true` (e.g., `earned` leave up to `max_carry_forward: 8`), reconciles `leave_balances`, and dispatches weekly balance summary emails via **SES**.
