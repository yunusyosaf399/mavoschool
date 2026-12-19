# Permanent Android release signing

The Android APK workflow builds a release APK using a private PKCS#12 key,
not the cached debug certificate. It fails if the key or pinned fingerprint
is missing or does not match. Application ID remains
com.suffah.school.suffah_high_school; version codes use the GitHub run number.

## One-time setup (Windows PowerShell)

Keep the key outside the repository. Use a strong unique password and keep
secure offline backups of the key and password. Never send these in chat
or commit them.

```powershell
$dir = Join-Path $env:USERPROFILE "SuffahSigning"
New-Item -ItemType Directory -Force $dir | Out-Null
$key = Join-Path $dir "suffah-release.p12"
if (Test-Path $key) { throw "Key already exists. Use the existing key." }
keytool -genkeypair -v -keystore $key -storetype PKCS12 -alias suffah-release -keyalg RSA -keysize 3072 -validity 10000
```

Use Java 17 keytool or Android Studio JBR keytool. The PKCS#12 store and key
use the same password. Record the SHA-256 certificate fingerprint:

```powershell
keytool -list -v -keystore $key -storetype PKCS12 -alias suffah-release
```

Copy the keystore Base64 into the clipboard:

```powershell
[Convert]::ToBase64String([IO.File]::ReadAllBytes($key)) | Set-Clipboard
```

In GitHub repository Settings → Secrets and variables → Actions:

- Repository secret SUFFAH_RELEASE_KEYSTORE_BASE64: paste the Base64.
- Repository secret SUFFAH_RELEASE_KEYSTORE_PASSWORD: enter the key password.
- Repository variable SUFFAH_RELEASE_CERT_SHA256: paste the SHA-256 certificate
  fingerprint (with or without colons).

Clear your clipboard afterwards. The fingerprint is public metadata; the
Base64 is private key material, not encryption.

Run the Android APK workflow on main. It checks the pinned certificate,
runs analyzer and tests, checks the existing Cloudflare worker, builds the
release APK, validates final signature/package/version and uploads
app-release.apk in Suffah-High-School-Android-Release-APK.

## Upgrades and migration

Existing cached-debug APKs normally have a different certificate. A new
release key cannot update them in place. Verify all offline school records
are synced and backed up before uninstalling the old preview once.
Future APKs with the same certificate and increasing version code can
normally update in place, subject to device compatibility and policy.
If already using a private production key, preserve that exact identity
rather than generate a replacement.

Register the new SHA-1 and SHA-256 in Firebase Console → Project settings
→ Android app for any Firebase services that need certificate fingerprints.
Download updated google-services.json if those services require it.

## Local release build

Set SUFFAH_RELEASE_KEYSTORE_PATH to the absolute PKCS#12 path and
SUFFAH_RELEASE_KEYSTORE_PASSWORD to the password in a private terminal
session. Run flutter build apk --release with the usual R2_WORKER_URL
dart-define and a version code greater than previously distributed builds.
Clear the password environment variable when done. Local flutter run/debug
builds retain normal debug signing.

## Play Store

The release APK is for direct distribution, not automatic Play Store approval.
New Play Store apps normally need an Android App Bundle and Play App Signing.
Plan signing identity before enrollment: a Play-generated app signing key
may differ from the locally signed APK. The upload key and app-signing key
are distinct. Keep the original key and backups safe.
