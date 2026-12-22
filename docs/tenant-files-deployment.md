# MavoSchool tenant files

The private R2 bucket is mavoschool-files. Do not enable public access.
The legacy file Worker is not the tenant Worker.

1. Generate a high-entropy secret locally. Configure the same value in Firebase Secret Manager (firebase functions:secrets:set TENANT_FILE_WORKER_SECRET --project mavoschool-c37c3) and Cloudflare (from cloudflare-tenant-files, npx wrangler secret put TENANT_FILE_WORKER_SECRET). Never commit the value.
2. Run npm ci and npm test in functions. Deploy only tenantDirectory and tenantFileAuthorization using firebase deploy --only functions:tenantDirectory,functions:tenantFileAuthorization --project mavoschool-c37c3. Do not deploy the legacy scheduled or global endpoints as part of this rollout.
3. Deploy the Worker from cloudflare-tenant-files with npx wrangler deploy, using the MavoSchool Cloudflare account and private bucket.
4. Save the deployed HTTPS Worker URL as GitHub Actions variable TENANT_R2_WORKER_URL. The release workflow injects it as a Dart define.
5. Test upload/download with two independent active schools and with a suspended school. Verify all object keys are prefixed with schools/<schoolId>/ and each registered file points to its own student.

The original wizard now accepts an explicit verified SchoolTenantScope; the caller must supply it. Do not enable the legacy dashboard until all other direct database and storage access is isolated. Owner-only staff contract and school PNG logo endpoints use immutable object versions and atomic registry pointers. The owner-only authorization library retains four signature and three seal slots with version-checked reads and removals. Removing a slot revokes access through the current pointer; private objects remain pending safe cleanup. Parent access, standalone thumbnail download, reference-aware deletion and orphan cleanup remain pending. Unlinking files removes admission references but retains physical objects until safe cleanup is available. Firebase/Cloudflare deployment requires credentials and is not performed by this commit.
