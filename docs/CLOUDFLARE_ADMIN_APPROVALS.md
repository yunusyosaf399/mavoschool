# Cloudflare school administration and correction approvals

The separate suffah-school-admin Worker uses verified Firebase ID tokens and a
server-only service account. Deploy through GitHub Actions with CLOUDFLARE_API_TOKEN,
CLOUDFLARE_ACCOUNT_ID and FIREBASE_ADMIN_SERVICE_ACCOUNT (preferred) or the existing
FIREBASE_NOTIFICATION_SERVICE_ACCOUNT. The account needs Firestore data read/write
access for the school project. Never place credentials in Flutter. The client derives
the new workers.dev hostname from the existing suffah-student-files Worker URL,
or uses the GitHub repository variable SCHOOL_ADMIN_WORKER_URL if configured.
The Worker binds the existing suffah-school-files R2 bucket read-only by API design.

Development: owner enables mode and explicit IT reset permission. Load school-data
collections, select a collection, preview up to 12 exact document paths, verify
backup and confirm DELETE DEVELOPMENT DATA. Repeat until collection is empty, then
move to the next. Nested subcollections are visited before parents, including
missing ancestors. Service requests are bounded for the free Worker plan. This is
not a database drop; accounts, counters, secrets, mode, audit and protected settings
remain. R2 files are listed but not deleted. Pause schedulers and other writes first.
A reset does not automatically clear authentication accounts or cached data.

Production is one-way. IT gets the dedicated explorer and requests dashboard,
not owner modules. Owner can suspend accounts as before. The Worker rechecks the
mode and account in the same Firestore transaction as any reset, so an old preview
cannot bypass production mode. For production corrections, one existing allowed
business field per request; owner reviews IT requests, owner/principal reviews
teacher requests (principal academic permission applies). Requests are immutable
from clients; worker checks the record version and approval authority in the same
transaction as the requested change. Status pending, applied, rejected or conflict.
No self approval. Requesters and reviewers can refresh their dashboard and view
their own history. Request lists currently show up to 100 matching records.

Teacher first-time attendance/marks and classwork creation remain normal.
Existing mark and attendance edits require approval in production; teacher can
request a correction by long-pressing a recorded mark, editing attendance or
using the corrections explorer. Classwork supports instructions/coverage updates
and archive, not raw deletion or changes to identity-derived title/date keys.
Draft marks may be removed with approval, submitted/released marks only corrected;
closed formal terms remain immutable. Attendance deletion clears status and
synchronizes the parent projection. Student name edits synchronize search name
and existing name projections. Existing historical copies and finance snapshots
are not rewritten. Protected account, relationship, financial and configuration
fields cannot be edited with the generic production editor. No blanket deletion
or arbitrary raw-field editing in production. Owner/principal existing ordinary
domain-specific workflows are preserved; this is not a global freeze on admin
business operations.

Deploy new rules only after the emulator/security suite passes:
firebase deploy --only firestore:rules --project suffah-high-school
No Firebase Cloud Functions deployment or Blaze subscription is required.
Verify in a separate test project with backups before enabling production.
Worker deployment does not deploy Firestore rules; until new rules are published,
old teacher clients may still be able to edit academic data directly.
