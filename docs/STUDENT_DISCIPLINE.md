# Student discipline management

Access **Students → Discipline management**, an admitted student's **Discipline & behavioral history**, or global search for **Discipline management**.

- Active owner and principal accounts can record confidential incidents, dates, categories, factual reports and sources. A report is not a determination of misconduct.
- Append observations, reviewed evidence, student response or documented opportunity to respond, guardian contact, parent meetings, warnings, corrective measures and follow-up dates. Previous entries cannot be rewritten through the application.
- Review and close as not substantiated or resolved. No automatic behavioral score or punitive decision is generated.
- Only the owner can authorize dismissal after documented evidence, student response, guardian contact and corrective measures considered or taken. Authorization does not change enrollment.
- Start dismissal clearance from the authorized discipline case. The exit workflow checks that the decision is still valid for the student's enrollment, all departments have cleared the exit, and outstanding financial balances are zero. It consumes the decision in the same transaction that applies dismissal. Unused approvals can be revoked; reject the pending exit request if revoked. Any pre-existing unlinked pending dismissal request must be rejected and recreated from an approved case.
- Print a confidential internal report using the school's print wizard. Do not distribute raw records to parents or other students. Parent contacts, meetings and follow-up dates are recorded manually; there is no automatic notice delivery or calendar reminder in this implementation.

## Security and limits

Firestore clients (including owner) cannot directly read or write discipline records. The trusted administration Worker checks the active role and case revision. Case history is capped at 60 activities and student history at 200 cases; global list uses pages of 50, search filters the loaded pages. Data is not projected into parent/teacher portals or public documents. Full encrypted production Firestore backups include the new records; recovery counts cover the root collection. Existing historical discipline-related status records are not rewritten.

Only school operators should create or print records with an appropriate legitimate purpose. Follow applicable school policy, due process, safeguarding requirements and record-retention rules. The system does not independently verify evidence or replace a human decision.
