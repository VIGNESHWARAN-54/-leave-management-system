# End-to-End Project Workflow — LeaveFlow

## Architecture & Workflow Diagram

```mermaid
flowchart TD
    U["Employee / Manager / HR (S3 Static Site + Cognito)"] -->|JWT Token| APIGW["Amazon API Gateway"]
    APIGW -->|POST /leaves| SubmitLambda["Lambda: leave-submit-handler"]

    SubmitLambda -->|1. Check overlap| DDBReq[("DynamoDB: leave_requests")]
    SubmitLambda -->|2. Check quota| DDBBal[("DynamoDB: leave_balances")]
    SubmitLambda -->|Read rules| DDBCfg[("DynamoDB: leave_config")]

    SubmitLambda -->|Insufficient balance or overlap| AutoRej["Status: AUTO_REJECTED + SES Email"]
    SubmitLambda -->|Valid request| StartSF["Write PENDING_MANAGER + Start Step Functions"]

    StartSF --> SNS_Mgr["Step Functions Wait-for-Token: SNS Email to Manager (Signed Link, 48h timeout)"]
    SNS_Mgr -->|Manager clicks Approve/Reject Link| EmailAPI["GET /leaves/email-action (HMAC Verified)"]
    EmailAPI --> DecisionLambda["Lambda: SendTaskSuccess / SendTaskFailure"]

    DecisionLambda -->|Rejected or 48h Timeout| FinalRej["Mark REJECTED + SES Email (Balance unchanged)"]
    DecisionLambda -->|Manager Approved| CheckDays{"days > 5?"}

    CheckDays -->|No <= 5 days| Finalize["Lambda: leave-finalize-handler"]
    CheckDays -->|Yes > 5 days| SNS_HR["Step Functions Wait-for-Token: SNS Email to HR Admin"]
    SNS_HR -->|HR Approves| Finalize
    SNS_HR -->|HR Rejects| FinalRej

    Finalize -->|Atomic Decrement| DDBBal
    Finalize -->|Set APPROVED| DDBReq
    Finalize -->|Confirmation| SES_Done["SES Email: Leave Approved"]

    EB["EventBridge Weekly Cron"] --> WeeklyLambda["Lambda: leave-weekly-carryforward"]
    WeeklyLambda --> DDBBal
    WeeklyLambda --> SES_Summary["SES Weekly Balance Summary"]
```

## Step-by-Step Operational Flow

1. **Authentication (S3 + Cognito):**
   - Users open the React static site hosted on **Amazon S3**.
   - **Amazon Cognito** authenticates users via Hosted UI (OAuth2 + PKCE) and assigns them to `Employee`, `Manager`, or `HR_Admin` groups.
2. **Dynamic Leave Configuration (`leave_config`):**
   - Leave types (`sick`, `casual`, `earned`, `unpaid`) and quotas are read directly from DynamoDB `leave_config`—HR Admin can update quotas from the UI with zero code edits.
3. **Leave Application, Conflict Detection & Quota Check:**
   - Employee submits a leave request via `POST /leaves`.
   - `leave-submit-handler` validates:
     - **Conflict Detection:** Queries `leave_requests` for overlapping `APPROVED` dates for that employee.
     - **Quota Enforcement:** Reads `leave_balances` (`PK: employee_id`, `SK: <leave_type>#<year>`).
     - If either check fails → immediately saves as `AUTO_REJECTED` with a clear reason and notifies the employee via **SES**.
   - If valid → writes `PENDING_MANAGER` to `leave_requests` (**without decrementing balance yet**), sends an **SES** submission email, and starts **AWS Step Functions**.
4. **Multi-Level Approval (AWS Step Functions + SNS + Signed Email Links):**
   - Step Functions pauses (`waitForTaskToken`) with a **48-hour timeout** and publishes an **SNS** notification to the Manager containing an HMAC-signed Approve/Reject link (`GET /leaves/email-action?request_id=...&action=approve&token=...`).
   - Manager can approve/reject either from that email link or from the **Manager & HR Console** in the web app.
   - If **days <= 5**, Manager approval goes straight to **Final Approval**.
   - If **days > 5**, Step Functions branches to a second `waitForTaskToken` state and notifies **HR Admin** via SNS.
5. **Final Approval & Atomic Balance Decrement:**
   - Only when the final approver (Manager for <= 5 days, HR Admin for > 5 days) approves does `leave-finalize-handler` decrement `leave_balances.remaining` (and increment `used`), mark `leave_requests.status = APPROVED`, and send the final **SES** confirmation email. This prevents double counting or stuck balances if rejected/timed out.
6. **Live Absence Calendar & Reporting (Manager/HR Console):**
   - Managers & HR view who is off each day on the **Team Absence Calendar**, act on pending approvals, and export filtered **CSV Leave Reports**.
7. **Weekly Carry-Forward & Summary (EventBridge + SES):**
   - Every Monday, **Amazon EventBridge** invokes `leave-weekly-carryforward` to credit eligible carry-forward balances according to `leave_config` and email balance summaries via **SES**.
