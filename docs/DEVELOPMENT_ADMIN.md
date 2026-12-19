# Development IT administrator and production lock

Owner creates an IT administrator in Users. Accounts default to no bulk reset
permission. Open Account & permissions to explicitly grant it_reset or suspend
the account. Open Development administration in the owner's dashboard to enable
Development mode. Missing mode denies IT access. Production is a one-way lock
in Firestore rules; it revokes all IT operational access and all reset operations,
including for the owner. It does not delete any data. Owner still manages school.

IT gets existing owner-style business rules for school operational modules while
development is active; rules continue validating business operations. Only the
fixed owner can provision/manage accounts, change production mode, access the
AI vault, export backups in the app, and configure sensitive automation.
Some existing services use owner-specific UID checks (AI, notification/admin
services, backup); these are deliberately not elevated. R2 files remain
controlled by existing Firestore-backed authorization.

Reset: select categories, preview up to 100 existing records (including nested
subcollections), verify an offline backup, pause schedulers and all other data
entry, and type DELETE DEVELOPMENT DATA. The server stores a one-use preview
for ten minutes, binds it to the caller, checks the account and mode again in
the same transaction as deletion, and verifies document update times. A changed
record aborts the whole batch. Repeat preview and confirmation until no records
remain. No automatic retry or background destructive job. Core reset requires
all groups selected to reduce dangling references. Linked accounts may need
reassignment after reset. Auth accounts, role docs, credential vault, mode,
audit logs, registration counters, external object storage and protected
configuration remain intact. This is a Firestore test-data reset, not a full
backup/restore or R2 purge. Owner can inspect audit records. Do not run it
against real school data; prefer a separate development Firebase project.

Deploy Firestore rules and the updated schoolPortal HTTPS function after
review/testing; the Android build alone does not deploy them.

```powershell
firebase deploy --only firestore:rules,functions:schoolPortal --project suffah-high-school
```

Check the security test suite and emulator before deploying. Verify old owner,
principal, teacher and parent workflows, IT denial without mode, account
suspension, permission denial, reset preview/commit, and production lock.
