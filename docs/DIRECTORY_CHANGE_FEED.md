# Directory change feed (staging only)

The trusted publisher in `functions/school_change_feed.js` prepares a transactionally consistent, read-only directory projection for classes, students and staff. It does not modify source documents. No automatic scheduler or function trigger is installed. Existing application queries and security rules remain authoritative.

## Manual staging

With Node 22, install the existing functions dependencies. Set `GOOGLE_CLOUD_PROJECT=demo-suffah-sync` and `FIRESTORE_EMULATOR_HOST` for an isolated emulator. Run `node publish_directory_feed.js students` inside `functions` for a preview; append `--publish-staging` to publish disabled feed documents. The production project is accepted only without the emulator setting and with existing Application Default Credentials. Do not place credentials in the repository. Preview still consumes reads if pointed at production.

Every publication reads the head, 16 shards and the bounded directory in a transaction. It skips all writes if there are no changes. Large changes rotate the generation; old journal documents are not automatically removed. The publisher rejects active feeds and never enables one. It does not install any paid Firebase service.

## Activation gates

1. Test the publisher against the isolated emulator, including concurrent mutations and transaction retries.
2. Migrate every source write path (including administrative scripts, restore and import jobs) to atomically update the authoritative source and feed, or adopt a validated equivalent change-capture mechanism. Staging reconciliation alone cannot guarantee live freshness.
3. Verify journal retention, generation rotation, migration and rollback, and grant only properly scoped administrator reads using tested Firestore rules. Clients must never write trusted feeds.
4. Validate projected baseline and delta consistency with the Flutter reader; integrate the encrypted checkpoints without replacing operational transaction reads. Enable per category only after end-to-end tests.
5. Measure total reads, writes and storage, including producer overhead, before wider deployment. Repeated full reconciliation scans can consume more quota than they save, especially with few clients.

The feed is not a live production synchronization mechanism until these gates are complete. Do not set enabled=true manually.
