# Student exit clearance

Open **Students → Exit clearance** on a student profile, select **Change student status** and an exit status, or find **Student exit clearance** using global search. The register lists the latest case for each student; prior completed/rejected cases and department events are retained under that student's case record.

## Workflow

1. An owner or active principal requests graduation or withdrawal. A dismissal or review of an already closed enrollment is owner-only. Requesting an exit does not change attendance, promotion or recurring-billing eligibility.
2. Accounts review uses the latest issued fee bills across academic periods, student material-sale balances and unused advance. A malformed or oversized financial query fails closed. All three amounts must be zero for accounts clearance.
3. Library, property and academic/administration reviews require an explicit decision and supporting note. The officer records evidence from the relevant school department. These are manual attestations, not a live library or school-property inventory integration. No disciplinary findings or grades are invented.
4. If fee and material dues are zero but an advance remains, the owner can record a full actual refund from the pending case. First return funds to the verified guardian, then record the actual payment method, reference and supporting evidence. The transaction reduces the advance to zero and appends a cash/bank ledger debit; no external money transfer occurs. It invalidates the earlier accounts sign-off. The revision and immutable ledger reference prevent double refund. Partial refunds and reversing this refund are not supported here.
5. The owner reviews all four departments, records a final note and approves or rejects. Approval rechecks current enrollment/class and all live balances, then writes the approved case, historical record and enrollment status transition atomically. Rejection leaves enrollment unchanged. Previously completed exits with a verified effective date may receive retrospective clearance without rewriting the historical date.
6. Print the approved clearance statement. New school leaving certificates require the current approved exit and its effective date. The app rechecks balances before requesting issuance; Firestore rules require the approved exit record and current inactive enrollment. The certificate's leaving date, dues and library fields come from approval. Existing issued certificates can still be reprinted without changing their original number or serial.

## Controls and limits

Only the owner and principal may view confidential cases and reviews. Client writes to approval records are denied; status transitions use trusted server actions. Reinstatement remains the existing owner-authorized status flow and invalidates any previous approval for new certificate issuance. Requests are rejected if the class or enrollment status changes while review is pending. For a pending request with changed enrollment, reject it before creating a new case.

The finance check covers issued records; reconcile unbilled charges before approving. The legacy certificate client transaction checks the approved clearance record, not a new aggregate query in Firestore rules. Prevent backdated imports and investigate balances that change after approval. Dedicated library/property register integrations and a formal discipline-case workflow are later roadmap tasks.

No existing students are automatically graduated, withdrawn or dismissed by deployment. Existing historical certificate records remain unchanged.
