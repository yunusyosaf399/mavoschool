# Phase 2 initial increments

Academic years already have planning/active/archived states, overlap checks, revision locking, curriculum copying, and archival checks. Promotion now selects an active configured year and rechecks before processing a batch; manual year entry remains for legacy installations without calendar records. This is a UI/batch preflight, not a server-enforced migration or atomic year rollover.

Exam authoring supports private account-scoped Firestore drafts and a reusable question bank by class/subject. The selected paper determines the draft key; one saved draft per selection, max 200 questions and 240 KB. Save is explicit and versioned; finalize clears only the temporary editor, not saved records. A separate answer-key PDF uses the existing renderer. Scheduled paper eligibility is checked again before PDF generation. No shared cross-account library, difficulty/chapter taxonomy, automated paper generator or draft deletion UI yet. Rules restrict access to the author with an active allowed role and permission. Deploy rules before distributing the app. Avoid storing real confidential exam questions until the access tests pass.

Closed terms remain immutable; no DMC correction/reissuance for declared closed terms. Other Phase 2 items require implementation and validation.
