# Production backup and recovery procedure

**Preferred production destination:** Google Drive via Cloudflare Cron and a private Cloud Run job. Follow [Google Drive backup activation](GOOGLE_DRIVE_BACKUP.md). The operator-host schedule documented below is a legacy alternative; do not enable both. A Google Cloud Storage managed-export staging bucket remains required, but no additional R2 backup bucket is needed.

The existing in-app JSON/CSV/Excel export and emulator-only create-only restore are unchanged. They are NOT a full production backup. The new operator CLI captures all Firestore collections through a managed export, Firebase Auth user export, and R2 object contents, verifies an inventory of SHA-256 checksums, and produces an age-encrypted archive. It never imports, deletes or overwrites live records. The three services are not a single atomic snapshot: use a maintenance window, stop writers/automation and verify that no in-flight jobs remain. Firestore managed exports and R2 reads may incur charges.

## Setup (owner-approved operator workstation only)

Install gcloud, Firebase CLI, rclone, age and Python 3. Use an encrypted disk/work directory, restricted local user account, MFA, a dedicated private GCS backup bucket with retention and access logging, and read-only R2 credentials configured as a named rclone remote. Use least privilege for Firestore export/GCS object creation and Auth export. Keep the age private key offline and separate from the archive. Never put credentials, user exports or decrypted backups in GitHub or Actions artifacts. Keep Firebase Auth password hash configuration separately in the protected recovery vault; Firebase may omit password hashes when permissions are insufficient. Validate hash availability without logging user data.

Example (replace placeholders with owner-approved targets):

```sh
python3 scripts/production_backup.py capture --bucket gs://YOUR-PRIVATE-BACKUP-BUCKET --r2-source schoolr2:YOUR-BUCKET --recipient age1YOUR_PUBLIC_RECIPIENT --output /encrypted-backup/suffah-2026-12-12.tar.age --work-dir /encrypted-work --confirm "BACK UP SUFFAH PRODUCTION"
```

The managed export remains in the private GCS bucket. The local bundle is encrypted; keep an independent encrypted copy and its reported ciphertext digest. Never use a public bucket. An empty R2 bucket is valid; a failed check is not. Object metadata/version history, Auth provider configuration, IAM, secrets, indexes, rules and Worker deployments require separately maintained configuration backups. Do not treat this as point-in-time recovery. A daily operator-host timer is provided below. It remains disabled until the owner provisions and validates the resources. No production cloud resources or automatic live restores are created by this change.

## Recovery rehearsal (separate staging project and bucket)

1. Verify ciphertext digest, decrypt with age into a private encrypted work directory, inspect the archive and extract ONLY a trusted archive created by this tool (never extract an untrusted tar). Run `python3 scripts/production_backup.py verify-extracted /path/to/extracted`. A missing/modified/extra file fails verification.
2. Provision an isolated staging Firebase project and private bucket; block production notification, finance, and automation credentials. Upload the managed export tree to the staging GCS bucket, preserving its original directory and metadata filenames. Import with `gcloud firestore import gs://STAGING_BUCKET/EXPORT_DIRECTORY --project STAGING_PROJECT --database='(default)'` only after independently checking the target project and bucket. Never use the production project for a drill.
3. Review Firebase Auth export and original hash settings with the authorized administrator; use Firebase CLI auth:import in the isolated project with the correct hash parameters. Test owner login and linked accounts. Restore R2 objects via rclone copy into a new isolated bucket (not sync/delete); verify downloaded content hashes. Reconfigure private storage endpoints and authorized service accounts for staging.
4. Reconcile students/staff/enrollment, balances and ledger entries, attendance and marks, DMC serials, files and account relationships. Rebuild derived directory feeds while disabled, test rules and verify approved clients. Do not restore stale live feed heads as active. Do not start scheduled jobs until reconciliation.
5. Record signed approval, recovery point, duration and discrepancies. A production recovery needs a separately approved maintenance/cutover/rollback plan and fresh independent backup. No live import command is provided or automatically executed.

Tests: `cd scripts && python3 -m unittest test_production_backup.py`. Actual capture, password restoration and staged recovery require the operator's configured resources and a real drill.


## Automated daily backups (Linux operator host)

Use a dedicated, encrypted Linux host that remains available during the school maintenance window. Install Python 3.10+, age, rclone, gcloud and Firebase CLI. Ensure gcloud and Firebase CLI use the approved backup-only identity. The host must have private encrypted storage for both temporary plaintext work and archive output. Do not give this identity production import/delete permission. The independent archive destination must be a separate private bucket (prefer a separate account/provider), with versioning/retention or immutability enforced on the provider, and an archive-only credential. The R2 source remote must be read-only.

1. Clone the trusted repository to the operator home directory as suffah_high_school. Copy scripts/backup-scheduler/config.example.json to ~/.config/suffah-backup/config.json. Replace placeholders with your actual dedicated targets and age public recipient. Create the output and work directories with mode 0700 and set the config mode to 0600. Set enabled to true only after the owner approves the destination, credentials, expected storage costs and maintenance window.
2. Run the configuration check and manual backup on the operator host (no credentials or recovery private key in the repository):

       python3 ~/suffah_high_school/scripts/scheduled_production_backup.py --config ~/.config/suffah-backup/config.json --check-config
       python3 ~/suffah_high_school/scripts/scheduled_production_backup.py --config ~/.config/suffah-backup/config.json

3. A successful run creates a new age archive, records its size and SHA-256, uploads an independent encrypted copy without overwriting existing content and downloads that copy as a stream to verify the exact SHA-256 and size. Receipts and latest-status.json contain operational metadata only. They distinguish two verified ciphertext copies from a decrypted archive rehearsal and actual restored-service verification. Failed runs exit nonzero; incomplete replication is retried on the next run before capturing a new backup. Keep receipts/digests independently protected from the archive storage. Do not store the age private key on the scheduled host. An orphaned encrypted archive (for example power loss immediately after publication but before receipt creation) requires manual reconciliation.
4. After the first successful capture and staging rehearsal, copy suffah-backup.service and suffah-backup.timer from scripts/backup-scheduler to ~/.config/systemd/user/. Review ExecStart if the checkout path differs. Then run:

       systemctl --user daemon-reload
       systemctl --user enable --now suffah-backup.timer
       systemctl --user list-timers suffah-backup.timer

   The example runs daily at 02:30 Asia/Karachi and catches up after downtime. Configure user-service persistence/linger through the host administrator if needed. The timer does not suspend school writers; arrange a quiet maintenance window separately. The runner compares counts and finance sums before and after capture and fails on discrepancies, but equal control totals cannot prove an atomic cross-service snapshot. Monitor failed service runs and the age of latest-status.json through your host monitoring. There is no automatic retention deletion; configure retention/lifecycle policies with the owner and account for GCS managed-export copies, encrypted copies and egress costs.

## Authenticated archive verification

On a separate authorized recovery workstation with the age identity available offline, use a trusted receipt digest and a private encrypted work directory:

    python3 scripts/verify_production_archive.py --archive /path/to/backup.tar.age --identity /private/identity.txt --sha256 RECORDED_SHA256 --work-dir /encrypted-work

The verifier authenticates the entire age stream, rejects traversal, links, special files, duplicates and unexpected root entries, checks all manifest file lengths and hashes, and reports Auth user/hash and R2 file counts without exposing user identities. Temporary recovery files are removed on completion or failure. This verifies archive recovery, not real cloud imports or login.

## Isolated staging restore and reconciliation

New captures include firestore/reconciliation.json with counts of key school collections and sums of fee, salary, recurring bill, advance and directional ledger amounts. These are bounded control totals, not a comparison of every nested document or field.

Prepare a new private extraction directory after authenticating the archive:

    python3 scripts/staging_recovery.py prepare --archive /path/to/backup.tar.age --identity /private/identity.txt --sha256 RECORDED_SHA256 --work-dir /encrypted-work --destination /private/new-staging-import

Provision a fresh Firebase project and separate R2 bucket named suffah-restore-* and a dedicated private staging GCS bucket. Independently confirm they are empty and isolated, with production writers, secrets, notification delivery and scheduled jobs disabled. Use only staging import credentials. Follow the managed Firestore import, Firebase Auth import (with protected original password hash settings) and R2 copy procedure above. Upload only the managed export directory, preserving its metadata structure; reconciliation.json is a separate control file, not a managed export. The preparation tool never performs a cloud import.

After the operator imports into staging, use read-only verification:

    python3 scripts/staging_recovery.py check-staging --archive /path/to/backup.tar.age --identity /private/identity.txt --sha256 RECORDED_SHA256 --work-dir /encrypted-work --project suffah-restore-drill --r2-target staging-read:suffah-restore-drill --source-bucket ACTUAL-LIVE-R2-BUCKET --confirm "VERIFY ISOLATED STAGING"

The checker rejects the live Firebase project and non-staging R2 destination, compares source/staging Firestore counts and finance totals, compares Auth UIDs and identity fields (not passwords), and downloads/checks both R2 object sets and content. Use genuine staging-only credentials: naming guards are not a substitute for IAM separation. Then manually verify owner/staff/parent sign-in, password hash configuration, sample nested records and files, rules, disabled directory feeds, and core application functions. Remove prepared plaintext files using the recovery workstation's approved secure-storage procedures. Only record full recovery as successful after these checks are signed off. Historical archives without reconciliation.json require a manual reconciliation.

## Continuous verification

The Encrypted backup and recovery validation GitHub workflow runs on relevant changes and weekly. It uses only synthetic data, exercises actual age encryption/decryption and tamper detection, tests failed replication and staging safeguards, and runs a Firestore directory restore on the local emulator. It never accesses production credentials or uploads real school data. A passing CI workflow is not evidence that a live school backup or actual staging import has occurred.
