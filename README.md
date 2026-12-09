# LeaveFlow — Serverless Leave Management System on AWS

A full-cycle serverless leave management system built with **React + Vite (Node.js)**, **Terraform**, **AWS Lambda (Node.js 20.x)**, **DynamoDB**, **AWS Step Functions**, **API Gateway (HTTP API)**, **Amazon Cognito**, **SNS**, **SES**, **EventBridge**, and **S3**.

![LeaveFlow Architecture & Workflow](docs/leaveflow-workflow.jpg)

## Key Features
- **Dynamic Leave Rules (`leave_config`):** Annual quotas, carry-forward caps, and HR escalation thresholds stored in DynamoDB (no hardcoding).
- **Quota Enforcement & Conflict Detection:** Auto-rejects submissions with insufficient `leave_balances` or overlapping `APPROVED` dates.
- **Deferred Balance Decrement:** `leave_balances` is decremented atomically only upon final approval (`ConditionExpression: remaining >= :d`).
- **Multi-Level Approval (Step Functions):**
  - `<= 5 days`: Manager approval (`waitForTaskToken` + signed HMAC email link) → Final approval.
  - `> 5 days`: Manager approval → **HR Admin** approval → Final approval.
  - **48-hour Timeout:** Automatic rejection if Manager/HR does not act within 48 hours.
- **Notifications & Scheduled Jobs:** SES emails on submit/approve/reject; weekly EventBridge cron (`cron(0 9 ? * MON *)`) for carry-forward & SES balance summaries.
- **Role-Based Web Frontend (S3 + Cognito):**
  - **Employee Portal:** Balance cards, leave application form, leave history with status badges.
  - **Manager & HR Console:** Pending approvals queue, live monthly team absence calendar, CSV report download, and HR rule editor.

## Repository Structure
- `frontend/` — React + Vite SPA (`npm run build` → `dist/` for S3 static hosting)
- `backend/lambdas/` — 5 AWS Lambda handlers (`submit-handler`, `decision-handler`, `finalize-handler`, `query-handler`, `weekly-carryforward`)
- `step-functions/leave-approval.asl.json` — AWS Step Functions state machine definition
- `terraform/` — Infrastructure as Code for DynamoDB, Cognito, SNS, SES, Lambda, Step Functions, API Gateway, EventBridge, S3, and IAM
- `docs/` — Documentation & deliverables:
  - [Balance Logic & Quota Enforcement Walkthrough](docs/balance-logic-walkthrough.md)
  - [Edge Case & Resilience Report](docs/edge-case-report.md)
  - [End-to-End Project Workflow](docs/project-workflow.md)
  - [AWS Setup Guide](docs/aws-setup-guide.md)

## Quick Deploy
1. Configure `terraform/terraform.tfvars` (see `terraform/terraform.tfvars.example`).
2. Deploy AWS infrastructure:
   ```bash
   cd terraform
   terraform init
   terraform apply
   ```
3. Confirm SES verification and SNS subscription emails.
4. Build & deploy frontend to S3:
   ```bash
   terraform output -raw frontend_env_snippet > ../frontend/.env
   cd ../frontend
   npm install && npm run build
   aws s3 sync dist/ s3://<s3_bucket_name>/ --delete
   ```
