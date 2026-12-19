# Directory recovery and synchronization

The JSON export/recovery CLI is a create-only recovery aid, not a production point-in-time backup or full database replacement. It preserves existing destination records and restores missing records in small transactions. An interrupted restore can leave completed batches; rerun skips them. Review data intended for recovery, because a create-only import can intentionally restore previously deleted records.

## Isolated recovery only
From functions/ with dependencies installed and a loopback Firestore emulator running:
- Preview: `node restore_school_backup.js backup.json demo-suffah-sync`
- Apply: `node restore_school_backup.js backup.json demo-suffah-sync --apply`

Set FIRESTORE_EMULATOR_HOST to 127.0.0.1:8080. Live projects are refused. Never point a recovery tool at production or use the emulator with live credentials.

## Directory consistency
Source directory inserts (students, staff, classes) and affected existing feed invalidation commit together. The old head remains disabled, dirty and rebuildRequired. A subsequent trusted staging publication must read the authoritative source, rewrite all 16 shards, rotate generation and advance the revision floor. It must not enable the feed. Old checkpoint generations cannot be reused. Feed snapshots and journal records are derived data and cannot be restored from backup.

Offline devices cannot learn about a recovery until they reconnect; existing cached rows are not remotely erased by this CLI. Operational queries and authorization remain independent of downloaded directory projections. Production activation is not part of this recovery workflow.

## Scope limitations
JSON covers known Firestore documents, not Firebase Authentication credentials or Cloudflare R2 file contents. Export is paginated, not a transactionally consistent point-in-time snapshot. A create-only restore is not a full database rollback or deletion reconciliation. Production recovery needs a separately reviewed procedure, maintenance controls, verification of authentication and file storage, and a tested rebuild of all affected derived views. Grade policy and DMC paths are supported by the recovery allowlist. Do not copy stale derived synchronization journals into a recovered database.

The Directory recovery validation workflow runs backend and client checkpoint regression tests and an actual isolated Firestore emulator recovery test. It does not publish rules or modify live school data.


## Owner-only client pilot
Android and Windows release workflows now explicitly set both `--dart-define=ATOMIC_DIRECTORY_WRITES=true` and `--dart-define=DIRECTORY_FEED_PILOT=true`, along with the usual Worker URL configuration. Local development commands must pass these flags explicitly; source defaults remain disabled for tests and development. The owner can manually select Refresh directory journal under Storage & synchronization for Students, Staff or Classes. A successful refresh uses the encrypted checkpoint; subsequent explicit refreshes use contiguous events or reconcile a fresh baseline. Return to automatic downloads resumes ordinary local snapshots. A failed journal refresh falls back to the latest available verified operational snapshot; no unverified SDK cache is used. Restart/logout clears session pilot selection. The pilot requires the owner account and a healthy active feed. Do not activate production feeds for older clients that still perform direct directory writes.

The pilot does not replace operational listeners. Its first baseline currently reads the source documents and two heads; it adds journal reads to existing live listener traffic. The database usage dashboard counts observed incremental directory reads separately. There is no verified net read saving yet. Production activation requires a complete writer audit, supported client rollout, publication of the tested rules, a fresh preflight, and a reviewed activation/rollback procedure. No activation command is provided in this step.


## Session listener optimization
Storage & synchronization has an owner-only, session-local Reduce background directory and academic reads option. When enabled, idle shared directory and academic listeners are stopped; matching operational screen subscriptions and explicit Download now requests start their verified live query as needed. Shared screen leases retain a listener until the last consumer closes, followed by a 30-second idle grace period. Read-only examination marks use idle disposal even without this option. Manual download demand expires after 20 seconds if verification does not complete. Logout and account-scope changes reset the option; ordinary startup behavior is unchanged by default.

Finance and attendance prefetch definitions are unchanged. Independent screen queries and authoritative transactions are not replaced with projections. Local copies may be older if their categories are idle; no local copy becomes an editable record. The active shared listener count excludes independent screen queries. This change can reduce background reads but opening an idle category can require another initial query; evaluate net usage on real devices before making it the default.


## Controlled rollout rehearsal and live preflight
The Directory live preflight (read-only) workflow uses the existing school service-account credential and reports only feed metadata, counts, and readiness reasons. It never publishes or enables feeds. A missing staged feed or divergent snapshot is a normal not-ready result; credential or network failures fail the job. The artifact is not an approval to activate.

The isolated emulator rehearsal now tests activation from a clean disabled staging head, refusal when source projections differ, rollback, and reactivation after a mandatory generation rebuild. Activation rechecks source and shards in the same transaction as the head update. Rollback leaves source records alone, disables reads of the journal, and marks the feed dirty and rebuildRequired. The rehearsal helper rejects live projects unless the explicitly dispatched production workflow gate and exact confirmation are supplied.

Known production blockers:
- Previously installed Android and Windows clients still use direct writes for class/staff/admission/promotion changes unless compiled with ATOMIC_DIRECTORY_WRITES. New CI release builds enable it. Enabling a root can deny those writes for principals as well as owners. Roll out and test compatible clients first.
- Review all privileged import and migration entry points, including external scripts and service accounts. The repository's synthetic student seed script now rejects an active or invalid student head and invalidates staging in the same transaction as new students. Never bypass this guard with an old script or a raw Admin SDK import.
- Publish the tested Firestore rules through the verified rules workflow before activating any production feed. Verify the deployed rules and current Worker revision.
- Measure actual reads and extra writes with on-demand mode; do not assume net savings from running an additional journal alongside live queries.

A live activation uses the manual production rollout workflow and a maintenance/rollback plan after all blockers are resolved. A clean read-only preflight by itself is insufficient because it cannot certify the installed client fleet or external IAM writers. Keep production heads disabled for now.


## Compatible release rollout
Install the new signed Android release or replace the complete Windows release directory. Test class creation, staff registration/editing, admission draft and completion, document upload, student edits, and promotion as appropriate in a controlled test account. The Directory staging publication workflow publishes only disabled staging snapshots and checks readiness; it never enables a feed. Existing legacy clients can still write while staging is disabled, so repeat staging publication and preflight after all devices are updated and before any activation. A failed Worker write must not be retried through the legacy direct-write path. Live rules publication and active head switching remain separate gated steps.


## Final controlled production switch
Open Actions → Directory production rollout (manual), select main and one directory. For activation, first install and exercise the compatible release on every operational device, check the deployed Worker, and review external privileged writers. Select activate and enter ALL DEVICES UPDATED AND TESTED. The workflow validates academic, inventory, journal and analytics rules; rehearses activation in the isolated emulator; publishes the tested rules; reconciles the selected disabled feed; and activates it only after a fresh source/shard consistency check in the same transaction. The confirmation is an operator attestation, not automatic device inventory or evidence of installed versions. Start with classes and test the live app before switching other directories. For emergency rollback select rollback and enter DISABLE DIRECTORY JOURNAL. Rollback skips the lengthy test and rules publication steps, disables the selected feed, and marks it for mandatory generation rebuilding. The existing rules allow authorized legacy writes again when that head is disabled. Neither switch writes authoritative school records. There is no push-triggered activation. Repository workflow dispatch access is required; the script guard is a procedural safeguard, not an IAM boundary. Check workflow logs before assuming any transition succeeded.
