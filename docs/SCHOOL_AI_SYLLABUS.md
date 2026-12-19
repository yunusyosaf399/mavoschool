# School AI configuration

All AI configuration is in owner dashboard Settings → AI configuration. The syllabus editor can choose an already-enabled provider but cannot edit credentials. Create a strong, unique vault passphrase, unlock the vault, save provider credentials and generation preferences. On another device sign in as owner and unlock using the same passphrase. A new vault is persisted on the first save; forgetting the passphrase means the saved keys cannot be recovered. No new keys are stored in OS secure storage or local preferences; Firestore may cache ciphertext only. Revoke old keys that were previously saved locally and enter replacement keys. The old secure-storage plugin is no longer used.

AES-256-GCM and PBKDF2-HMAC-SHA256 (600,000 iterations) encrypt the configuration. Firestore has an owner-only vault document and request-attempt metadata. The app holds unlocked credentials in memory until locked or account change. Do not use shared or compromised devices. The client is not a substitute for a backend that keeps secrets off devices. Credential records and attempt metadata are excluded from the existing school export allowlist.

## Provider support

- Gemini: direct original PDF via Files API, JSON mode, best-effort deletion. Default gemini-3.5-flash-lite.
- OpenAI: Responses API native PDF, store=false, model must support PDF.
- OpenRouter: native file parser only, no automatic paid OCR or routing fallback, pick a PDF-capable model from catalog. Free-only requires :free and owner confirmation.
- Groq: local PDF pages rendered to JPEG, up to five pages per attempt, choose a vision model.
- Mistral: OCR then chat completion; potentially billable.
- DeepSeek: local searchable text extraction then chat JSON; image-only PDF not supported.

Non-Gemini PDF uploads are capped at 20 MB for base64 adapters. Groq and DeepSeek use bounded page ranges. A page range is a prompt focus for native full PDF uploads; only Groq/DeepSeek actually restrict transmitted page data. Mistral sends full PDF and requests selected OCR pages. All providers retain their own processing/data-use terms. No textbook is saved in Firestore or R2. Never upload private student information.

Free-only is an eligibility guard, not a provider billing guarantee. Gemini/Groq accounts must be confirmed free/unbilled by owner; OpenRouter uses explicit :free IDs. OpenAI/Mistral/DeepSeek disabled in free-only. Fallback is disabled initially and explicitly opt-in because it may send the book to multiple providers. Catalog refresh verifies list access, not inference or account billing. Provider model availability changes; choose compatible IDs. Usage logs count recent best-effort generation attempts, not billable API calls/tokens or verified cost.

Manual AI, download raw/validated JSON, import and editable review remain available. The app does not automatically publish a syllabus. No new Cloudflare deployment is required. Deploy updated Firestore rules before using the vault. Flutter compilation and provider integration require live testing.
