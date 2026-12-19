# Suffah High School — Cloudflare automation

The independent Worker in cloudflare/school-automation scans active accounts and
writes private notice records using the existing Firestore database. Android
notifications reuse the existing push_devices registrations. It does not change
fees, attendance, marks, salaries, stock or student records. Chat/call Workers
and their routes are unaffected. No Firebase Cloud Functions deployment is needed.

## Deploy from Windows

1. Pull main, then deploy rules and indexes (not functions).
   Wait for the new indexes to finish building in Firestore before enabling all categories.

    git pull origin main
    flutter pub get
    firebase deploy --only firestore:rules,firestore:indexes --project suffah-high-school

2. Install and test the Worker. If already logged into Wrangler, skip login.

    cd cloudflare/school-automation
    npm install
    npm test
    npx wrangler login
    npx wrangler deploy

3. Configure FCM_SERVICE_ACCOUNT as a Cloudflare **secret**, not a variable or
   repository file. Prefer a dedicated Google service account with Cloud
   Datastore User and Firebase Cloud Messaging API Admin roles on the school
   project. The existing matching service account used for the chat Worker
   can also be used if it has these roles. Enable FCM HTTP v1 if necessary.
   In the Cloudflare dashboard open suffah-school-automation, Settings,
   Variables and Secrets, add the secret FCM_SERVICE_ACCOUNT and paste the
   service account JSON privately. Or use PowerShell with a local file outside
   the repository:

    Get-Content -Raw "C:\private\firebase-service-account.json" | npx wrangler secret put FCM_SERVICE_ACCOUNT

   Never commit service-account keys, paste them into chat, or distribute them
   with the Flutter app. Firestore server credentials bypass client security
   rules; restrict access to them.

4. Run or rebuild the updated school app. Owner: Dashboard settings →
   Automation & notifications. Start with syllabus deadlines and revisions,
   enable school automation, save, and check Worker status. Enable other
   categories after the first scan succeeds. Enable Android push only after
   testing the inbox and notification permissions on a signed-in device.

5. To monitor the Worker:

    npx wrangler tail

   The Worker has no public HTTP API; Cron Triggers are the execution path.
   It is scheduled every minute and processes one active account per invocation,
   starting a new cycle at the configured Pakistan time. After the daily scan
   completes, subsequent invocations check settings/status and return. First
   deployment before the configured start waits until start time. With 500 active
   accounts, a complete scan needs approximately 500 successful minute ticks.
   It is not immediate on attendance submission or payment. Temporary failures
   retry up to three times before recording a failed account and continuing;
   failed accounts are checked again on the next cycle. Owner status shows
   processed accounts, failed accounts and push failures. An interruption can
   delay the cycle; notices already created are preserved.

## Notification policy

The owner controls all 13 categories. Monthly fee reminder day and overdue day
are configurable reminder policy, not school fee deadlines stored in bills.
Only unpaid/partial monthly tuition and transport bills are considered, not
one-time charges. The overdue/low-stock/contract reminder interval is an
epoch-aligned calendar bucket rather than a timer measured from each send.
Attendance checks today and yesterday. Newly published examinations and classwork,
released results and older salary changes use a today/yesterday window, so a
prolonged outage can miss one-off alerts. Result notices require a released paper
and an actual numeric mark for a linked current-class child. The Worker does
not infer a child's score or send it as push data. Revision notices check
published plans and stable revision IDs. Historical revisions can generate a
notice the first time the category is enabled. Syllabus deadline notices are a
daily summary for assigned teachers/administrators. Homework and assignments
also check the next day due date. Fee and salary notices are generic;
users must open the actual school records.

Firestore creation is conditional on the notice ID not already existing. A
successful inbox write remains even if a push fails. Push is best effort, and
is not automatically retried after the notice was saved. Android data-only
messages are validated against the locally registered account before displaying
a generic private notification. Windows uses the in-app inbox; no closed-app
Windows push is provided. Existing academic notices remain readable separately.

## Free-tier limits

Cloudflare Free has 50 external subrequests and 10 ms CPU per invocation. The
Worker caps external requests at 43, reserves requests for state persistence,
limits source queries to 600 rows, and handles one recipient at a time.
Firestore reads/writes also count toward Spark quotas. Cloudflare and Firebase
free-tier fit must be measured on the real school dataset; not guaranteed.
Large accounts, school-wide plan scans and high-volume sources may hit CPU or
read caps. Inspect logs and the owner status, then narrow categories or adjust
the design rather than ignoring failures. No credentials or private student
details are logged. FCM itself does not require Firebase Blaze.
