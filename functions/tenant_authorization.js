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
// Narrow self-service authorization, never used for owner directory actions.
async function authorizeTeacherLeave({auth,db,token,schoolId}){
 if(typeof schoolId!=='string'||!/^[A-Za-z0-9_-]{1,128}$/.test(schoolId))throw new TenantAccessError('Invalid school ID',400);
 let identity;try{identity=await auth.verifyIdToken(token,true);}catch(_){throw new TenantAccessError('Invalid session',401);}
 if(!identity.email_verified)throw new TenantAccessError('Verified email required');
 const school=db.collection('schools').doc(schoolId),uid=identity.uid;
 const link=db.collection('school_links').doc(uid),member=school.collection('members').doc(uid),user=school.collection('users').doc(uid);
 async function check(tx){
  const [s,l,m,u]=await Promise.all([tx.get(school),tx.get(link),tx.get(member),tx.get(user)]),p=u.data();
  if(s.data()?.status!=='active'||l.data()?.schoolId!==schoolId||m.data()?.active!==true||m.data()?.role!=='teacher'||p?.role!=='teacher'||p.active!==true||p.removed===true||typeof p.staffId!=='string'||!/^EMP-\d{4}-\d{4}$/.test(p.staffId)||p.email?.toLowerCase()!==identity.email?.toLowerCase()||!identity.email)throw new TenantAccessError('School staff access unavailable');
  const staff=(await tx.get(school.collection('staff').doc(p.staffId))).data();
  if(staff?.active!==true||staff.roleType!=='teacher'||![staff.email,staff.alternateEmail].includes(p.email))throw new TenantAccessError('Staff profile unavailable');
  return {uid,role:'teacher',active:true,staffId:p.staffId};
 }
 await db.runTransaction(check);
 return Object.freeze({uid,schoolId,runTransaction:operation=>db.runTransaction(async tx=>operation(tx,school,await check(tx)))});
}
// Classwork uses a separate permission-scoped member authorization.
async function authorizeClassworkMember({auth,db,token,schoolId,role,examination=false,finance=false,attendance=false,profile=false,analytics=false,syllabus=false}){
 if(typeof schoolId!=='string'||!/^[A-Za-z0-9_-]{1,128}$/.test(schoolId)||!['teacher','parent'].includes(role)||((attendance||profile||analytics||syllabus)&&role!=='teacher'))throw new TenantAccessError('Invalid school ID or role',400);
 let identity;try{identity=await auth.verifyIdToken(token,true);}catch(_){throw new TenantAccessError('Invalid session',401);}
 if(!identity.email_verified||!identity.email)throw new TenantAccessError('Verified email required');
 const school=db.collection('schools').doc(schoolId),uid=identity.uid,email=identity.email.toLowerCase();
 const link=db.collection('school_links').doc(uid),member=school.collection('members').doc(uid),user=school.collection('users').doc(uid);
 async function check(tx){
  const [s,l,m,u]=await Promise.all([tx.get(school),tx.get(link),tx.get(member),tx.get(user)]),p=u.data();
  if(s.data()?.status!=='active'||l.data()?.schoolId!==schoolId||m.data()?.active!==true||m.data()?.role!==role||p?.role!==role||p.active!==true||p.removed===true||p.email?.toLowerCase()!==email||p.permissions?.[syllabus?'teacher_syllabus':profile?'teacher_profile':finance?(role==='teacher'?'teacher_payroll':'parent_fees'):(role==='teacher'?(attendance?'teacher_attendance':examination?'teacher_academics':'teacher_classwork'):'parent_exams')]!==true)throw new TenantAccessError('Classwork access unavailable');
  if(analytics&&p.permissions?.teacher_analytics!==true)throw new TenantAccessError('Teacher analytics access unavailable');
  if(role==='parent'){
   if(!Array.isArray(p.linkedStudentIds)||p.linkedStudentIds.length>50)throw new TenantAccessError('Child links unavailable');
   return {uid,role,email,linkedStudentIds:p.linkedStudentIds};
  }
  if(typeof p.staffId!=='string'||!/^EMP-\d{4}-\d{4}$/.test(p.staffId))throw new TenantAccessError('Staff link unavailable');
  const t=(await tx.get(school.collection('staff').doc(p.staffId))).data();
  if(t?.active!==true||t.roleType!=='teacher'||![t.email,t.alternateEmail].includes(p.email))throw new TenantAccessError('Staff profile unavailable');
  return {uid,role,email,staffId:p.staffId};
 }
 await db.runTransaction(check);
 return Object.freeze({uid,schoolId,runTransaction:operation=>db.runTransaction(async tx=>operation(tx,school,await check(tx)))});
}
// Finance uses the same verified membership and profile checks, with its own permission.
const authorizeFinanceMember=({auth,db,token,schoolId,role})=>authorizeClassworkMember({auth,db,token,schoolId,role,finance:true});
const authorizeTeacherProfile=({auth,db,token,schoolId})=>authorizeClassworkMember({auth,db,token,schoolId,role:'teacher',profile:true});
const authorizeTeacherAnalytics=({auth,db,token,schoolId})=>authorizeClassworkMember({auth,db,token,schoolId,role:'teacher',examination:true,analytics:true});
const authorizeTeacherTimetable=({auth,db,token,schoolId})=>authorizeClassworkMember({auth,db,token,schoolId,role:'teacher',syllabus:true});
module.exports = {authorizeSchoolOwner,authorizeTeacherLeave,authorizeClassworkMember,authorizeFinanceMember,authorizeTeacherProfile,authorizeTeacherAnalytics,authorizeTeacherTimetable,TenantAccessError};
