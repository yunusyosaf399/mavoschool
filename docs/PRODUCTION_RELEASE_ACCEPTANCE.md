# Release acceptance — production hardening

This checklist is an operator sign-off, not an automated result. Use synthetic school records in an isolated project, or a separately approved test account with explicitly identified synthetic records. Do not clear existing app storage while it has unsent teacher marks. Record the exact Git commit, release version, OS, device model, test date, tester, pass/fail and redacted evidence. Use the same signed APK/Windows artifacts being evaluated.

## Required automated evidence

- Full school integration validation: Flutter analyze, full Flutter tests, five Workers and dry-run bundles, backend unit tests, Python scripts including backup integrity, six isolated Firestore rule suites and trusted transaction/recovery rehearsals.
- Android signed release and Windows native/startup smoke validation on the same commit.
- Verified rules publication and relevant Worker deployment status before any real-device test that uses production. These workflows are separate from CI. Do not infer cloud deployment from compilation.
- Production read-only backend health and actual directory/finance/leave preflight checks when relevant. Record actual read counts before and after the same operations.
- Production backup capture + decryption + isolated restore drill: prove Firestore, Auth and R2 restore and compare balances, marks, references and file hashes. No production recovery drill.

## Physical device acceptance matrix

| Case | Expected outcome |
|---|---|
| Android release install/update | Existing settings and local queues survive; sign-in and startup succeed |
| Windows release startup | Full directory replacement; navigation and native PDF preview/print work |
| Owner/principal/teacher/parent/examiner/inventory roles | Allowed screens open; forbidden direct records and actions fail; removed and suspended roles denied |
| Teacher offline attendance | Download assigned roster online; airplane mode, enter marks, close normally, reconnect; exactly one mark and matching parent projection |
| Concurrent offline conflict | Two devices propose different marks; server retains first committed value; losing queued value remains blocked for review |
| Idempotent retry | Re-submit a matching queued mark; no duplicate record or overwrite |
| Reconnect and force-stop | Ordinary process death retries; Android force-stop may require reopening; no false success |
| Unreadable outbox file | Other valid jobs remain visible and resumable; affected record retained |
| Account switch / revocation | No prior user's cached private records exposed; pending unauthorized writes blocked |
| Exam/classwork | Offline new score sync; released or conflicting scores not overwritten; DMC totals and serials reconcile |
| Finance | Scheduled test bills once, no ledger entry for unpaid obligations; payment and outstanding reconcile |
| Notifications | Foreground, background, cold start, permissions, inline reply, leave decision; no unauthorized lock screen content |
| Backup | Restore staging only, reconcile Auth links, Firestore, R2; verify encrypted backup can be opened |
| App error diagnostics | Inject synthetic framework error in a test build, inspect local category/timestamp; no exception text, then clear |
| Responsive UI | Compact date filter, light/dark palettes, back navigation, phone/desktop layout |
| Printing | Physical A4, duplex ID alignment, roll slips, certificates, DMC, marksheets |

No physical devices or production backup credentials are attached to the repository integration. Record actual device results before declaring production acceptance. Unavailable tests remain NOT RUN, never pass by default. Keep previous tested release available, deploy compatible security rules first, and keep directory feed activation disabled until the separate readiness gate approves it.
