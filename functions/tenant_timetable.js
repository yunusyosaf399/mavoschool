'use strict';
const {TenantAccessError}=require('./tenant_authorization');
const {Timestamp}=require('firebase-admin/firestore');
const {version}=require('./tenant_admission');
const fail=(m,s=400)=>{throw new TenantAccessError(m,s);};
const id=x=>typeof x==='string'&&/^[A-Za-z0-9_-]{1,250}$/.test(x);
const staffId=x=>typeof x==='string'&&/^EMP-\d{4}-\d{4}$/.test(x);
const actions=['timetableCreate','timetableArchive','timetableSave','timetableAddDraft','timetableRemove','timetableSaveCoverage'];
const date=x=>typeof x==='string'&&/^\d{4}-\d{2}-\d{2}$/.test(x)&&Number.isFinite(Date.parse(x))&&new Date(x).toISOString().slice(0,10)===x;
const overlap=(a,b)=>a.startMinute<b.endMinute&&b.startMinute<a.endMinute;
const conflict=(a,b)=>a.weekday===b.weekday&&(a.classId===b.classId||a.staffId===b.staffId)&&overlap(a,b);
const validRev=n=>Number.isSafeInteger(n)&&n>=0&&n<Number.MAX_SAFE_INTEGER;
const sameSet=(a,b)=>a.length===b.length&&a.every(x=>b.includes(x));
async function rows(tx,col,cap){const s=await tx.get(col.limit(cap+1));if(s.docs.length>cap)fail('Timetable exceeds safe transaction limit',409);return s.docs;}
function scheduleValue(v){
 if(!v||!['daily','weekly'].includes(v.mode)||!Array.isArray(v.days)||v.days.length<1||v.days.length>7||new Set(v.days).size!==v.days.length||v.days.some(d=>!Number.isInteger(d)||d<1||d>7)||!Number.isInteger(v.fridayEnd)||v.fridayEnd<0||v.fridayEnd>1440||v.fridayEnd>0&&(v.mode!=='daily'||!v.days.includes(5)))fail('Invalid timetable settings');
 return {mode:v.mode,days:[...v.days].sort((a,b)=>a-b),fridayEnd:v.fridayEnd};
}
function actualDays(s,p){return s.mode==='weekly'?[p.weekday]:s.days.filter(day=>day!==5||!s.fridayEnd||p.endMinute<=s.fridayEnd);}
function validateTime(s,p){
 if(!p||!Number.isInteger(p.weekday)||p.weekday<1||p.weekday>7||s.mode==='daily'&&p.weekday!==1||!Number.isInteger(p.startMinute)||!Number.isInteger(p.endMinute)||p.startMinute<0||p.endMinute>1440||p.startMinute>=p.endMinute||!actualDays(s,p).length)fail('Invalid period or working day');
}
async function timetableAction(scope,b){
 if(!actions.includes(b.action)||!id(b.yearId)||!id(b.scheduleId))fail('Invalid timetable reference');
 return scope.runTransaction(async(tx,school)=>{
  const y=school.collection('academic_years').doc(b.yearId),year=(await tx.get(y)).data();
  if(!year||!['planning','active'].includes(year.status))fail('Choose an open academic year',409);
  const state=y.collection('timetable_state').doc('current'),pointer=(await tx.get(state)).data();
  const active=pointer?pointer.activeId:'legacy',meta=y.collection('timetable_schedules').doc(b.scheduleId),saved=(await tx.get(meta)).data(),now=Timestamp.now();
  const legacy={mode:'weekly',days:[1,2,3,4,5,6],fridayEnd:0};
  const periods=b.scheduleId==='legacy'?y.collection('timetable'):meta.collection('periods');
  const lock=b.scheduleId==='legacy'?y.collection('timetable_control').doc('current'):meta.collection('control').doc('current');
  if(b.action==='timetableCreate'){
   if(b.scheduleId==='legacy'||saved||active&&active!=='legacy')fail('Archive the current timetable first',409);
   const v=scheduleValue(b.value);
   if(active==='legacy'){
    const old=y.collection('timetable_schedules').doc('legacy');
    const [existing,oldMeta]=await Promise.all([rows(tx,y.collection('timetable'),1200),tx.get(old)]);
    if(existing.length||oldMeta.data())fail('Archive the existing weekly timetable first',409);
    tx.create(old,{...legacy,status:'archived',updatedAt:now});
   }
   tx.create(meta,{...v,status:'active',updatedAt:now});
   tx.set(state,{activeId:b.scheduleId,updatedAt:now});return {};
  }
  if(active!==b.scheduleId||b.scheduleId==='legacy'&&saved||b.scheduleId!=='legacy'&&saved?.status!=='active')fail('Active timetable changed. Refresh.',409);
  const s=b.scheduleId==='legacy'?legacy:scheduleValue(saved);
  const rev=(await tx.get(lock)).data()?.revision??0;
  if(!validRev(rev))fail('Invalid timetable revision',409);
  if(b.action==='timetableArchive'){
   if(b.scheduleId==='legacy')tx.create(meta,{...legacy,status:'archived',updatedAt:now});
   else tx.update(meta,{status:'archived',updatedAt:now});
   tx.set(state,{activeId:'',updatedAt:now});return {};
  }
  if(b.action==='timetableSaveCoverage'){
   if(!date(b.date)||b.date<year.start||b.date>year.end||!validRev(b.expectedRevision)||b.timetableRevision!==rev||!Array.isArray(b.absent)||b.absent.length>100||b.absent.some(x=>!staffId(x))||new Set(b.absent).size!==b.absent.length||!Array.isArray(b.expectedApproved)||b.expectedApproved.length>1000||b.expectedApproved.some(x=>!staffId(x))||!Array.isArray(b.covers)||b.covers.length>100)fail('Invalid or stale coverage request',409);
   const ref=y.collection('substitution_days').doc(b.date),notices=y.collection('substitution_assignments');
   const [old,leave,all]=await Promise.all([tx.get(ref),tx.get(school.collection('teacher_leave_days').doc(b.date)),rows(tx,periods,1200)]);
   const prior=old.data()??{},approved=leave.data()?.approvedStaffIds??[];
   if(!Array.isArray(approved)||!sameSet(approved,b.expectedApproved)||(prior.revision??0)!==b.expectedRevision)fail('Approved leave or coverage changed. Refresh.',409);
   const oldCovers=prior.covers??[];
   if(!Array.isArray(oldCovers)||oldCovers.length>100||oldCovers.some(x=>!id(x.periodId)))fail('Invalid existing coverage',409);
   if(oldCovers.length&&(prior.scheduleId!==b.scheduleId||prior.timetableRevision!==rev)&&b.covers.length)fail('Clear stale assignments before making a new plan',409);
   const day=(new Date(b.date+'T00:00:00Z').getUTCDay()+6)%7+1;
   const scheduled=all.filter(x=>actualDays(s,x.data()).includes(day)),byId=new Map(scheduled.map(x=>[x.id,x.data()]));
   const absent=new Set([...b.absent,...approved]),staff=new Map(),next=[];
   for(const v of b.covers){
    const p=byId.get(v?.periodId),sub=v?.substituteId;
    if(!p||!staffId(sub)||sub===p.staffId||!absent.has(p.staffId)||absent.has(sub))fail('Invalid substitute or absent teacher',409);
    if(!staff.has(sub))staff.set(sub,(await tx.get(school.collection('staff').doc(sub))).data());
    if(staff.get(sub)?.active!==true||staff.get(sub)?.roleType!=='teacher'||scheduled.some(x=>x.data().staffId===sub&&overlap(x.data(),p))||next.some(x=>x.periodId===v.periodId||x.substituteId===sub&&overlap(x,p)))fail('Substitute is unavailable or has overlapping periods',409);
    next.push({periodId:v.periodId,staffId:p.staffId,classId:p.classId,className:p.className,subject:p.subject,startMinute:p.startMinute,endMinute:p.endMinute,substituteId:sub});
   }
   for(const sid of b.absent){if(!staff.has(sid))staff.set(sid,(await tx.get(school.collection('staff').doc(sid))).data());if(!staff.get(sid)||staff.get(sid).roleType!=='teacher')fail('Unknown absent teacher',409);}
   tx.set(ref,{date:b.date,scheduleId:b.scheduleId,timetableRevision:rev,revision:b.expectedRevision+1,absent:[...b.absent].sort(),covers:next,updatedBy:scope.uid,updatedAt:now});
   for(const prev of oldCovers)if(!next.some(n=>n.periodId===prev.periodId))tx.delete(notices.doc(b.date+'_'+prev.periodId));
   for(const n of next)tx.set(notices.doc(b.date+'_'+n.periodId),{...n,date:b.date,scheduleId:b.scheduleId,timetableRevision:rev,updatedAt:now});
   return {};
  }
  if(b.action==='timetableRemove'){
   if(!id(b.itemId))fail('Invalid period');const ref=periods.doc(b.itemId),old=(await tx.get(ref)).data();
   if(!old||version(old.updatedAt)!==b.expectedUpdatedAt)fail('Period changed. Refresh.',409);
   tx.delete(ref);tx.set(lock,{revision:rev+1,entryId:b.itemId,updatedAt:now});return {};
  }
  const batch=b.action==='timetableSave'?[{id:b.itemId,value:b.value}]:b.entries;
  if(!Array.isArray(batch)||!batch.length||batch.length>200||batch.some(x=>!id(x?.id))||new Set(batch.map(x=>x.id)).size!==batch.length)fail('Select 1–200 periods per save');
  if(b.action==='timetableAddDraft'&&b.expectedRevision!==rev)fail('Timetable changed. Generate a new preview.',409);
  const existing=await rows(tx,periods,1200),byId=new Map(existing.map(x=>[x.id,x.data()]));
  if(existing.length+batch.filter(x=>!byId.has(x.id)).length>1200)fail('Maximum 1200 periods per timetable',409);
  const next=[],assignments=new Map(),staff=new Map(),classes=new Map(),subjects=new Map();
  for(const item of batch){
   const old=byId.get(item.id),v=item.value;
   if(b.action==='timetableSave'?version(old?.updatedAt)!==b.expectedUpdatedAt:!!old)fail('Period changed. Refresh.',409);
   validateTime(s,v);
   if(!id(v.assignmentId))fail('Select an active teacher assignment');
   if(!assignments.has(v.assignmentId))assignments.set(v.assignmentId,(await tx.get(school.collection('teacher_assignments').doc(v.assignmentId))).data());
   const a=assignments.get(v.assignmentId);
   if(!a||a.active!==true||!staffId(a.staffId)||!id(a.classId)||!id(a.subjectId)||a.staffId!==v.staffId||a.classId!==v.classId||a.subjectId!==v.subjectId)fail('Teacher assignment changed or is outside this school',409);
   if(!staff.has(a.staffId))staff.set(a.staffId,(await tx.get(school.collection('staff').doc(a.staffId))).data());
   if(!classes.has(a.classId))classes.set(a.classId,(await tx.get(school.collection('classes').doc(a.classId))).data());
   const k=a.classId+'/'+a.subjectId;
   if(!subjects.has(k))subjects.set(k,(await tx.get(school.collection('classes').doc(a.classId).collection('subjects').doc(a.subjectId))).data());
   if(staff.get(a.staffId)?.active!==true||staff.get(a.staffId)?.roleType!=='teacher'||classes.get(a.classId)?.active!==true||subjects.get(k)?.active!==true)fail('Teacher, class or subject is no longer active',409);
   const data={assignmentId:v.assignmentId,staffId:a.staffId,classId:a.classId,className:a.className,subjectId:a.subjectId,subject:subjects.get(k).name,weekday:v.weekday,startMinute:v.startMinute,endMinute:v.endMinute};
   if(existing.some(x=>x.id!==item.id&&conflict(x.data(),data))||next.some(x=>conflict(x.data,data)))fail('Class or teacher already has an overlapping period',409);
   next.push({id:item.id,data});
  }
  for(const n of next)tx.set(periods.doc(n.id),{...n.data,updatedAt:now});
  tx.set(lock,{revision:rev+next.length,entryId:next.at(-1).id,updatedAt:now});return {saved:next.length};
 });
}
module.exports={timetableActions:actions,timetableAction};
