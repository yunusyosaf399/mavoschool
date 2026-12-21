'use strict';
class TenantAccessError extends Error {
  constructor(message, status = 403) { super(message); this.status = status; }
}
async function authorizeSchoolOwner({auth, db, token, schoolId}) {
  if (typeof schoolId !== 'string' || !schoolId || schoolId.includes('/') || schoolId === '.' || schoolId === '..') throw new TenantAccessError('Invalid school ID', 400);
  if (typeof token !== 'string' || !token) throw new TenantAccessError('Authentication required', 401);
  let identity;
  try { identity = await auth.verifyIdToken(token, true); }
  catch (_) { throw new TenantAccessError('Invalid session', 401); }
  if (!identity.email_verified) throw new TenantAccessError('Verified email required');
  const school = db.collection('schools').doc(schoolId);
  const link = db.collection('school_links').doc(identity.uid);
  const member = school.collection('members').doc(identity.uid);
  // Recheck inside every write transaction to avoid stale activation decisions.
  async function check(tx) {
    const [s,l,m] = await Promise.all([tx.get(school),tx.get(link),tx.get(member)]);
    if (s.data()?.status !== 'active' || l.data()?.schoolId !== schoolId || m.data()?.active !== true || m.data()?.role !== 'owner') throw new TenantAccessError('School access unavailable');
  }
  await db.runTransaction(check);
  return Object.freeze({uid:identity.uid,schoolId,school,
    runTransaction: (operation) => db.runTransaction(async tx => { await check(tx); return operation(tx,school); })
  });
}
module.exports = {authorizeSchoolOwner,TenantAccessError};
