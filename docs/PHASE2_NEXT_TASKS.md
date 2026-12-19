# Remaining Phase 2 work

Staff attendance, leave, analytics and printable reports are implemented. Offline staff attendance is intentionally deferred at the owner's request. Closed exam terms and declared results stay immutable.

## Next priority: Private homework and assignment attachments

Extend the existing linked-child text submission flow with PDF and photo attachments using Cloudflare R2. Inspect existing file authorization, upload limits, parent linkage and teacher assignment checks before implementation. Use authenticated, narrowly scoped file access, server-side content and size validation, private object keys, preview/download authorization, orphan cleanup and retry-safe submission. Teachers review the submitted work through the existing feedback flow; official marks remain separate. Test unauthorized child and teacher access, upload failure, duplicate submissions and R2 deletion/recovery. Avoid adding large Firestore client rules; use trusted backend endpoints as appropriate.

After attachments: homework submission/review notifications, controlled resubmissions, shared question bank with chapter/difficulty metadata and explicitly authorized sharing, then school operations features after an audit. No automatic payroll deductions or offline staff attendance in this phase.
