# Financial reconciliation

Open Fees & Finance → Reconciliation, or search "Financial reconciliation". Owner and active principal accounts may use the register. Only the owner can set an initial balance or accept a cash discrepancy. The register is server-only and separate from the append-only payment ledger.

## Setup and daily closing

Choose Cash in hand, Bank (combined), Easypaisa, JazzCash or Other. Set an independently verified opening balance immediately before the first reconciliation date. Do not use a current physical count as a historical opening balance unless the intervening movements have been independently reconstructed. The opening balance is not a new credit and cannot be overwritten.

For cash, close the next consecutive completed Pakistan calendar day. Count the physical cash at the end of that day, record the cash count sheet, and enter that amount when closing becomes available after midnight. Preview derives the opening, credits, debits and expected closing balance from the server. The difference is actual minus expected. A shortage/overage requires the owner and an explanation. No automatic adjustment is generated; the expected book balance carries forward and the discrepancy remains visible. Use the approved Corrections workflow for eligible erroneous payments. A separate authorized accounting entry or recovery of physical funds is needed for a genuine shortage; do not invent a refund or receipt to force agreement.

## Bank / wallet statement matching

Noncash channels may close consecutive completed periods of up to 31 days. Bank Transfer and Bank Deposit currently share one pooled bank channel, not separate bank accounts. Use an independent statement and enter each ledger payment group's actual statement reference, date, direction and amount. Quick Pay cash receipts, grouped salary payments and grouped cash corrections are combined for matching. Advance-only applications do not generate artificial cash. Each statement reference may be matched once per channel. Use a unique transaction reference, not a statement page number.

A noncash period can be closed only when every ledger group has a matching statement line and the independent closing balance equals the book balance. Pending deposits, unrecorded charges, split settlements and unmatched statement movements must be investigated before closing. Review the entire independent statement for additional entries; manually entered references are not bank API verification. Bank statements are not uploaded. There is no automatic unmatched-line carry-forward, statement import, or inter-account transfer journal in this version. The existing method field cannot distinguish multiple bank accounts or cash deposited from the school's own till; do not assume the pooled balance is a complete bank-account ledger in those situations.

## Audit and performance

The server reads authoritative ledger entries by Firestore createdAt timestamp (not fee bill month), with Pakistan midnight boundaries. Original credits and debits, including approved reversal entries, are preserved. The close transaction repeats the calculation and checks the preview fingerprint and account version; a stale preview is rejected. Successful closes are immutable, consecutive and idempotent. Statement references cannot be reused in later closes. Closings record the period, expected and actual balances, discrepancy, evidence, closing officer UID, server timestamp and payment groups. Print the closing statement from history.

There are explicit bounds of 2,000 ledger entries across channels and 250 payment groups per period, plus the administration request-size limit. Narrow noncash periods if necessary. If a cash day exceeds the bound, stop and seek an approved larger-day implementation; never omit records to force closing. Legacy ledger entries missing a valid Firestore timestamp are not included by the timestamp query and must be reviewed before setting an opening baseline. Backdated ledger imports and development resets require an explicit reconciliation review. A close does not lock or delete existing payment entries. Current-period transactions and later authorized reversals continue to be recorded normally.

## Verification

Backend tests cover day boundaries, opening authorization, grouped payments, stale previews, discrepancy approvals, statement reference uniqueness, duplicate-close protection and ledger preservation. Production testing still requires independently verified real opening balances and statements. No actual school balances are initialized by deployment.
