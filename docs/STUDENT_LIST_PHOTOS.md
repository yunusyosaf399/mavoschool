# Student list photos and guardian names

All ordinary student selection/list screens now share StudentAvatar. The private
in-memory cache is account-scoped, bounded to 600 entries / 64 MiB, expires
positive results after 20 minutes and missing photos after 2 minutes, and
coalesces concurrent downloads. Explicit sign-out clears it and Flutter's decoded
image cache; changing photo paths and uploading a replacement invalidate the
entry. It is not persistent across app restarts, by design, to avoid storing
student photos unencrypted on shared school devices. No public image URLs.

Quick Pay, admissions, finance pickers/collections, attendance, examination marks,
promotion, documents, global search, inventory checkout and linked parent lists
show Student | Guardian, and admission identifier and readable class. Guardian is
the existing stored guardian name, not necessarily the biological father. Missing
names are omitted. Historic examination snapshots keep their historical name,
with guardian added from accessible current roster where available. Print/export
tables are unchanged. Restricted directories contain the guardian display name
only, no phone, address, health or document fields; existing role scopes remain.
The owner must deploy the updated Firestore rules first, then run Students →
Sync student photos and names (photo-library icon) once to backfill existing
records. It copies only references and list fields, not photo bytes. New admission,
promotion, checkout sync and parent sync maintain the new name field. Legacy
clients may omit it. No Cloud Functions or Blaze required. Do not use the generic
data editor to change linked identity fields outside its approved correction flow.
