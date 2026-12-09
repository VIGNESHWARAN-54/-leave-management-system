# AWS Resource Configuration Guide (Step-by-Step)

Follow these steps in the **AWS Management Console** (recommended region: `us-east-1` so SES, Cognito, Step Functions, and S3 stay in one place). Once you complete them, share the created resource IDs/URLs and we will generate the Lambda functions, Step Functions state machine, DynamoDB schema scripts, and connect the frontend to your live AWS environment.

---

## 1. DynamoDB Tables (3 Tables)

Open **AWS Console → DynamoDB → Create table**:

1. **`leave_requests`**
   - **Partition key (PK):** `employee_id` (String)
   - **Sort key (SK):** `request_id` (String)
   - **Capacity mode:** On-demand
   - **Global Secondary Index (GSI):** Create GSI `status-index`
     - Partition key: `status` (String)
     - Sort key: `created_at` (String)
     - *(Used by Manager/HR console to query all `PENDING_MANAGER`, `PENDING_HR`, and `APPROVED` leaves efficiently.)*

2. **`leave_balances`**
   - **Partition key (PK):** `employee_id` (String)
   - **Sort key (SK):** `balance_key` (String — format `<leave_type>#<year>`, e.g., `sick#2026`, `earned#2026`)
   - **Capacity mode:** On-demand

3. **`leave_config`**
   - **Partition key (PK):** `leave_type` (String — e.g., `sick`, `casual`, `earned`, `unpaid`)
   - **Capacity mode:** On-demand
   - *(Stores `annual_quota`, `carry_forward_allowed`, `max_carry_forward`, `requires_hr_over_days` so HR can change rules without code changes.)*

---

## 2. Amazon Cognito (Authentication + Roles)

Open **AWS Console → Amazon Cognito → Create user pool**:

1. **Sign-in options:** Email
2. **Password policy & MFA:** Cognito defaults (MFA optional for dev/demo)
3. **Custom attribute:** Add custom attribute `employee_id` (String)
4. **App client:**
   - App type: **Public client** (Single-page application / S3 static site)
   - Don't generate a client secret
   - Enable **Cognito Hosted UI**
   - Allowed callback URLs:
     - `http://localhost:5173/` (for local Node.js testing)
     - `http://<your-s3-bucket-website-endpoint>/` (for S3 static hosting)
   - Allowed sign-out URLs: same two URLs
   - OAuth 2.0 grant types: **Authorization code grant**
   - OpenID Connect scopes: `openid`, `email`, `profile`
5. **User Groups (for RBAC):**
   - Create group `Employee`
   - Create group `Manager`
   - Create group `HR_Admin`
6. **Create 3 test users** and assign them to `Employee`, `Manager`, and `HR_Admin`.
7. **Save these values:**
   - `User Pool ID`
   - `App Client ID`
   - `Cognito Hosted UI Domain` (e.g., `https://leaveflow-xxx.auth.us-east-1.amazoncognito.com`)

---

## 3. Amazon SES (Email Notifications)

Open **AWS Console → Amazon Simple Email Service (SES)**:

1. If your account is in **SES Sandbox**, go to **Verified identities → Create identity → Email address**.
2. Verify:
   - Sender email (e.g., your email used as `FROM_EMAIL`)
   - Employee test email(s)
   - Manager / HR Admin test email(s)
3. Click the verification link sent to each inbox.

---

## 4. Amazon SNS (Manager & HR Approval Alerts)

Open **AWS Console → Amazon SNS → Topics → Create topic**:

1. Create Standard topic: `leave-manager-notifications`
   - Add an **Email** subscription with your Manager's email and confirm the subscription email.
2. Create Standard topic: `leave-hr-notifications`
   - Add an **Email** subscription with your HR Admin's email and confirm it.
3. **Save both Topic ARNs.**

---

## 5. AWS Lambda Functions (Create Placeholders or Wait for Code)

*(Skip manual IAM role creation — when creating each Lambda function in the AWS Console, keep **"Create a new role with basic Lambda permissions"** selected.)*

You will need 5 lightweight Node.js / Python Lambda functions (we will write the exact code for all 5 right after you confirm your AWS setup):

1. `leave-submit-handler` (checks overlap + `leave_balances`, auto-rejects or writes `leave_requests`, starts Step Functions, sends SES)
2. `leave-decision-handler` (handles Manager/HR Approve/Reject from UI or signed email token link, sends `SendTaskSuccess` / `SendTaskFailure` to Step Functions)
3. `leave-finalize-handler` (invoked by Step Functions on final approval: atomically decrements `leave_balances` & updates `leave_requests` + sends SES)
4. `leave-query-handler` (GET `/config`, PUT `/config/{type}`, GET `/balances`, GET `/leaves`, GET `/leaves/all`)
5. `leave-weekly-carryforward` (triggered weekly by EventBridge: credits carry-forward balances & emails balance summary via SES)

---

## 6. AWS Step Functions (State Machine)

Open **AWS Console → Step Functions → Create state machine**:

*(Keep **"Create a new role for this state machine"** selected so AWS auto-creates it.)*

- Type: **Standard** (supports `waitForTaskToken` callbacks for up to 1 year and 48-hour timeouts!)
- Flow:
  1. **Notify Manager (`waitForTaskToken`)** with `HeartbeatSeconds` / `TimeoutSeconds: 172800` (48 hours)
  2. **Manager Decision Choice:** Approved → Check `days > 5` | Rejected or 48h Timeout → Mark Rejected + SES
  3. **If `days > 5`:** **Notify HR Admin (`waitForTaskToken`)**
  4. **Final Approval Lambda:** Decrement `leave_balances`, set status `APPROVED`, send SES confirmation.

*(We will provide the exact ASL JSON definition after you confirm your ARNs.)*

---

## 7. Amazon API Gateway

Open **AWS Console → API Gateway → Create API → HTTP API (or REST API)**:

1. Create a **JWT Authorizer** (for HTTP API) or **Cognito Authorizer** (for REST API) linked to your Cognito User Pool + App Client.
2. Routes (protected by Cognito Authorizer):
   - `GET /config`
   - `PUT /config/{leave_type}`
   - `GET /balances`
   - `GET /leaves`
   - `GET /leaves/all`
   - `POST /leaves`
   - `POST /leaves/{request_id}/decision`
3. Public signed-token route (NO Cognito login required — secured by HMAC SHA-256 signature + expiry in URL):
   - `GET /leaves/email-action`
4. Enable **CORS** for `http://localhost:5173` and your S3 static website URL (`*` headers, `GET,POST,PUT,OPTIONS`).
5. **Save the Invoke URL** (e.g., `https://xxxxxxxxxx.execute-api.us-east-1.amazonaws.com/prod`).

---

## 8. Amazon EventBridge (Weekly Schedule)

Open **AWS Console → Amazon EventBridge → Rules (or EventBridge Scheduler) → Create schedule**:

- Schedule expression: `cron(0 9 ? * MON *)` (Every Monday at 09:00 UTC)
- Target: `leave-weekly-carryforward` Lambda function.

---

## 9. Amazon S3 (Static Website Hosting for Node.js Build)

Open **AWS Console → S3 → Create bucket**:

1. Bucket name: e.g., `leaveflow-frontend-<your-initials>`
2. Uncheck **Block all public access** (for static website hosting; or keep private if using CloudFront OAC)
3. Enable **Properties → Static website hosting**
   - Index document: `index.html`
   - Error document: `index.html` (required for SPA routing)
4. Add Bucket Policy allowing `s3:GetObject` on `arn:aws:s3:::<bucket-name>/*` for public read.
5. After `npm run build` in `frontend/`, upload the contents of `frontend/dist/` to this bucket.
