# Firestore scale benchmark and activation gates

Benchmark run: https://github.com/yunusyosaf399/suffah_high_school/actions/runs/47637368530 (passed).
Synthetic fixture: 1,000 students, 100 staff, 20 classes, 60 months, 132,280 documents. Attendance is sampled monthly, not daily. Emulator measurements are not production billing or latency.

| Query | Documents | Milliseconds |
|---|---:|---:|
| Student directory | 1000 | 767 |
| Staff directory | 100 | 48 |
| Paid fees annual full scan | 10800 | 14112 |
| Paid fees first page | 50 | 1072 |
| Paid fees first two pages | 100 | 1471 |
| Outstanding fees | 6000 | 12098 |
| Outstanding salaries | 600 | 211 |
| Paid salaries first page | 50 | 62 |
| Sampled child attendance all time | 60 | 97 |
| First attendance page | 50 | 94 |
| Selected-year attendance | 12 | 84 |
| Monthly summaries | 12 | 32 |

Prioritize outstanding fee aggregates and paging without hiding debt; do not apply a limit to authoritative balances. Initial paid fee paging reduced returned matching documents by 99.54% and measured latency by 92.4%. These are single-run observations, not statistical guarantees.

## Atomic write migration
Trusted Cloudflare approval transactions now prepare directory shard, journal and head writes alongside source edits and existing domain projections. Development reset disables and marks existing heads dirty in the same commit as root deletion. The trusted Node mutation helper rejects dirty active heads, and staging reconciliation clears invalidation even if projected rows are unchanged.

Remaining activation blockers:
- Direct Flutter admission, student transfer/promotion, staff registration and editing, class management, and legacy migration/restore paths must be migrated to an authenticated trusted transaction preserving every domain invariant (counters, rosters, grants, history).
- Audit all Admin SDK and REST imports, reset and maintenance paths; ensure feed head and source cannot diverge.
- Exercise active protocol with real emulator transactions, concurrency, account checks, authorization and crash recovery. Mock tests alone are insufficient.
- Verify production indexes and the client feed read authorization before activation. Existing rules guard legacy client writes if a feed becomes active; do not enable it and break admissions.
- A head change per projected mutation can add three writes plus reads. Benchmark total cost and contention before adopting the protocol on the free tier.

Production activation is deliberately not included in this change.


## Outstanding collections pagination
The production Collections tab now requests 50 outstanding bills at a time using status in unpaid/partial and document-ID ordering, with no month cutoff or required createdAt/month field. Paid history has its own cursor and period. The server count aggregation is a separate point-in-time count of outstanding-status documents, not a balance total or a snapshot isolation guarantee. If unsupported or denied, the count is omitted without scanning the collection. Page reads are server-only, deduplicated and account-checked; failed requests retain the cursor for retry. The list is no longer a continuous live query. Refresh after a payment, or manually after another device changes data. Payment transactions still verify the current bill. Search applies to loaded pages; use the targeted Quick Pay register for student-specific collection. Existing encrypted download/finance session prefetch and financial overview queries are unchanged. The new diagnostic module counts observed page documents and aggregate query calls, not aggregate index-entry billing. Net savings require measuring all queries, not just this screen.

The emulator regression covers 109 outstanding bills including old and missing-month records, partial payments, exclusion of paid bills, cursor completeness and unauthorized page/count denial. The scale workflow also measures the first 50 and first two 50-row outstanding pages against 6,000 synthetic outstanding bills.


## Measured outstanding pagination (benchmark #2)
6,000 outstanding bills: full paginated scan 13,081 ms, first 50 documents 963 ms, first two pages (100 documents) 1,736 ms. Initial page duration was approximately 92.6% lower than the full scan. This is an isolated emulator measurement, not production timing or billed read savings.

## Startup
Firebase initialization, local login preference restoration and appearance loading now run concurrently after the first loading frame. Authentication remains gated until prerequisites finish, and a non-remembered session is signed out before the gate opens. Startup timings contain only fixed phase names and elapsed milliseconds. Nonhistorical shared session prefetch is staggered at 120 ms intervals; matching operational screen requests can start the query immediately and cancel its scheduled background slot. Pending work is canceled on session clear and profile verification loss. Financial history and attendance query definitions remain unchanged. Actual device cold-start and signed-in dashboard timings still need measurement; the Windows native first-frame smoke test is retained.


## Memory and rendering
StudentPhotoCache retains at most 300 encoded images (24 MiB combined) with four active downloads and 64 queued requests. The queue coalesces identical requests, drops obsolete account/path results, and returns a placeholder on saturation rather than starting an unbounded download. Saturation is not cached as a missing photo; reopening a row can retry. In-flight transports occupy their slots until completion. Student and account avatars decode at density-aware, quantized dimensions of 64–256 pixels using aspect-preserving fit. Flutter's retained decoded image cache is configured for 48 MiB and 400 entries; live image references, pending transport buffers, native resources, other screens, and full-size document previews are not included in this budget. Auth access changes clear private photo caches and decoded image cache entries. Student list filtering is reused for identical source lists and unchanged filter state; keyed lazy rows maintain identity during reorder without automatic offscreen keep-alives. SchoolApp reuses theme instances rather than rebuilding the base themes for each appearance change. No uploaded photo, document, or database record is resized or altered by these changes. Measure process RSS, Flutter DevTools memory and frame times on physical devices before claiming an end-to-end memory or frame-rate improvement.


## PDF generation and printing
DMC generation (1–100 cards per batch) and academic timetable, syllabus, date sheet and search/finance report PDFs now construct and save their pure-Dart PDF documents in a worker isolate via compute. On web, compute runs on the main event loop; native Android/Windows are the intended performance targets. Raw bundled logo, fonts and badge candidates are loaded before dispatch; document-specific PDF font/image instances are created inside the worker. Student invoices already used an isolate. A shared, allowlisted public asset loader coalesces font and logo requests and retries failed loads. ID cards and enrollment certificates reuse these assets. Urdu examination paragraphs retain their Flutter shaping engine and original raster scale; independent asset loads are concurrent and native picture/image disposal is guarded on error. No school records, DMC issuance transaction, serial, grades, badge choices, document layout or print resolution were intentionally changed.

The wizard retains up to three recent encoded pages or 12 MiB, whichever is reached first. Cache is route-local, discarded on successful PDF regeneration and close; explicit reload bypasses it. Evicted preview images are removed from Flutter's decoded image cache. Windows repeated copies of one page reuse a single print-quality raster; multipage jobs preserve collated order and render sequentially. Native PDF open/render per uncached page and multi-page print rendering are unchanged. In-flight render cancellation is not guaranteed by stopping the preview. DMC photo fetching and issuance still use the existing bounded batch and transaction paths. No generated student PDF is cached globally or stored in Cloudflare by this optimization. CI includes existing page-count/serial/grade/Urdu/layout tests and new preview cache navigation/eviction and synthetic 10-card DMC tests. Physical printer verification and before/after device measurements remain required.
