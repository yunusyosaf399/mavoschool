# MavoSchool tenant testing build

Use the Firebase debug builds workflow on main. The owner dashboard input defaults to true; additional operational modules require the configured-modules input and an explicit true repository variable for each UI flag. The signed release workflow is unchanged.

## Deployment prerequisite

The existing platform deployment workflow deploys Firestore rules only. A successful Flutter or Node test is not evidence that tenantDirectory is deployed. Before testing operational writes, verify the deployed tenantDirectory revision in the MavoSchool Firebase project (mavoschool-c37c3), and confirm its server-side feature gates match the requested UI modules. Do not deploy legacy root schedulers or portal endpoints as part of this test. Never enable a UI flag solely because a client compiles.

## Initial smoke test

1. Sign in as a verified owner of an approved active school. Confirm the original mobile dashboard or desktop sidebar appears with the registered school name.
2. Open Classes, Students, Staff, Users and Documents. Confirm reads are scoped to that school and test writes only with disposable test records after confirming deployment.
3. Sign in as a separate test school owner. Confirm the first school's records cannot be read or changed. Test disabled school and disabled membership rejection.
4. Confirm MavoSchool super-admin still opens the separate registration and approval dashboard.
5. Keep additional UI flags false until their backend dependencies and routes are verified. Test attendance, academic and finance modules independently. Inventory UI remains unavailable.

No production data migration is required. Never change root collection permissions to make a smoke test pass.
