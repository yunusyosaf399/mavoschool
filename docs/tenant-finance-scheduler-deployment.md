# MavoSchool tenant monthly finance scheduler

This pilot is opt-in and disabled by default. It reuses the school-scoped manual generation transactions for tuition, transport, teacher salary and recurring expenses. It never writes cash movements.

## Deployment and configuration

- Project: `mavoschool-c37c3`. Confirm the project and service account before deploying.
- The existing platform deployment workflow deploys Firestore rules only. It does not deploy Cloud Functions or activate the schedule.
- Configure `TENANT_FINANCE_ENABLED=true` and `TENANT_FINANCE_SCHEDULER_ENABLED=true` in the Functions environment only after staging validation. Salary and expense execution also require `TENANT_SALARY_ENABLED=true` and `TENANT_EXPENSES_ENABLED=true` respectively.
- Targeted deployment: `firebase deploy --only functions:tenantDirectory,functions:generateTenantMonthlyFinance --project mavoschool-c37c3`. Confirm that all other tenant feature flags and existing service configuration are retained. The scheduled function requires the appropriate billing plan, IAM and Cloud Scheduler setup. Do not deploy the legacy root scheduler as a substitute.
- Flutter build flags: `TENANT_FINANCE_UI=true`, `TENANT_FINANCE_SCHEDULER_UI=true` and the relevant salary/expense UI flags. Saving schedules requires a verified active owner. No school is automatically enrolled; enabling a schedule opts that school in.

## Operational behavior and limits

The shared scheduled function checks every ten minutes; it rotates through up to five opted-in schools per invocation. Each school advances up to 50 roster rows per enabled fee/salary category and up to five recurring plans per visit. This is a conservative pilot limit, not a guarantee of ten-minute completion per school. Benchmark and scale dispatch before broad commercial deployment. The worker checks active school status and current schedule inside each write transaction. Existing bills are preserved; run progress and bill creation are atomic. New enrollment or rate setup behind an already completed scan requires manual generation for that month. Missed runs catch up in the same local month; after that, use manual current/previous Pakistan month generation. Eastern time zones cannot generate a future Pakistan accounting month.

The scheduler screen displays a recent school heartbeat and the latest 30 job records; a stale heartbeat indicates no recent check, not proof of an outage. Failed batches retain their cursor; the next eligible visit retries. Inspect Cloud Logging for aggregate failures. Missing setup counts are not cash or errors; configure rates and run manual generation. Settings changes use revision checks and plan timestamps. Up to 300 plan edits can be committed at once, with a 500-plan active cap.

Before enabling production, test two independent schools, disabled and suspended schools, manual/automatic overlap, partial-run recovery, month-end and local-time boundaries, and missing rates. Confirm no writes occur in finance_ledger. Verify actual scheduled invocations and billing costs. No production deployment has been performed by this source change.
