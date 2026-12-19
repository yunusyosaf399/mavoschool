# School JSON recovery rehearsal

The existing owner export is a typed JSON file. It is not an atomic snapshot. Close data-entry sessions when taking a recovery export if possible.

The recovery script intentionally supports only a local Firestore emulator and a `demo-*` project. It validates the complete file first, previews missing/existing counts, then optionally creates missing documents. Existing documents are never overwritten or deleted. It is not a production restore, nor does it restore Firebase Auth accounts, passwords, external R2 student files, unknown collections or server configuration.

## Windows PowerShell

Start the emulator in the repository root in one terminal:

```powershell
firebase emulators:start --only firestore --project demo-suffah-restore
```

In a second terminal:

```powershell
cd functions
npm ci
$env:FIRESTORE_EMULATOR_HOST = "127.0.0.1:8080"
node restore_school_backup.js "C:\path\school-backup.json" demo-suffah-restore
node restore_school_backup.js "C:\path\school-backup.json" demo-suffah-restore --apply
```

Run the first command without --apply to inspect counts. A retry skips existing records. If a recovery is interrupted, review the emulator contents before retrying. Do not copy the restored emulator database directly into the production project. The school owner should verify references, document counts, attendance, finance ledger totals, marks and enrollment history with a qualified administrator before any production recovery. Full production disaster recovery should use managed Firestore exports with a separately approved procedure.

JSON is required for restore, because CSV/Excel do not preserve Firestore field types. Large attachments may exceed Excel's per-cell limit, so JSON is recommended for full export. All exports contain confidential records and must be stored securely.
