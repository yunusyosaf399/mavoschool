'use strict';
const {TenantAccessError}=require('./tenant_authorization');
const fail=(m,s=409)=>{throw new TenantAccessError(m,s);};
const id=x=>typeof x==='string'&&/^[A-Za-z0-9_-]{1,250}$/.test(x);
const staffId=x=>typeof x==='string'&&/^EMP-\d{4}-\d{4}$/.test(x);
const date=x=>typeof x==='string'&&/^\d{4}-\d{2}-\d{2}$/.test(x)&&Number.isFinite(Date.parse(x))&&new Date(x).toISOString().slice(0,10)===x;
async function bounded(tx,query,cap){
 const {docs}=await tx.get(query.limit(cap+1));
 if(docs.length>cap)fail('Personal timetable exceeds the supported record limit. Contact your school.');
 return docs;
}
function scheduleData(scheduleId,raw){
 if(!id(scheduleId)||raw?.status!=='active'||!['weekly','daily'].includes(raw.mode)||!Array.isArray(raw.days)||!raw.days.length||raw.days.length>7||
 new Set(raw.days).size!==raw.days.length||raw.days.some(d=>!Number.isInteger(d)||d<1||d>7)||!Number.isInteger(raw.fridayEnd)||raw.fridayEnd<0||raw.fridayEnd>1440||
 (raw.fridayEnd>0&&(raw.mode!=='daily'||!raw.days.includes(5))))fail('Active timetable settings are invalid');
 return {id:scheduleId,mode:raw.mode,status:'active',days:[...raw.days].sort((a,b)=>a-b),fridayEnd:raw.fridayEnd};
}
function timeValid(p){return Number.isInteger(p.startMinute)&&Number.isInteger(p.endMinute)&&p.startMinute>=0&&p.endMinute<=1440&&p.startMinute<p.endMinute;}
function text(v){if(typeof v!=='string'||v.length>1000)fail('Invalid timetable label');return v;}
async function teacherTimetableAction(scope,body){
 if(!['teacherTimetableRead','teacherSubstitutionsRead'].includes(body.memberAction))fail('Unsupported personal timetable action',403);
 if(['staffId','teacherId','userId','uid','classId','scheduleId','substituteId'].some(k=>Object.hasOwn(body,k)))fail('Timetable identity is determined by the verified teacher',400);
 if(body.yearId!==undefined&&!id(body.yearId))fail('Invalid academic year',400);
 return scope.runTransaction(async(tx,school,actor)=>{
  if(actor?.uid!==scope.uid||actor.role!=='teacher'||!staffId(actor.staffId))fail('Verified teacher required',403);
  const years=await bounded(tx,school.collection('academic_years').where('status','==','active'),1);
  if(!years.length)fail('No active academic year has been configured',404);
  const doc=years[0],y=school.collection('academic_years').doc(doc.id),raw=doc.data();
  if(!id(doc.id)||raw.status!=='active'||!date(raw.start)||!date(raw.end)||raw.end<raw.start)fail('Invalid active academic year');
  if(body.yearId!==undefined&&body.yearId!==doc.id)fail('Active academic year changed. Reopen timetable.');
  const year={id:doc.id,title:text(raw.title),status:'active',start:raw.start,end:raw.end};
  const pointer=(await tx.get(y.collection('timetable_state').doc('current'))).data();
  const active=pointer?pointer.activeId:'legacy';
  let schedule=null,revision=-1,periods=null;
  if(active!==''){
   if(!id(active))fail('Invalid active timetable reference');
   const meta=y.collection('timetable_schedules').doc(active);
   if(active==='legacy'){
    if((await tx.get(meta)).data())fail('Legacy timetable is not active');
    schedule=scheduleData(active,{mode:'weekly',status:'active',days:[1,2,3,4,5,6],fridayEnd:0});
    periods=y.collection('timetable');
   }else{
    schedule=scheduleData(active,(await tx.get(meta)).data());
    periods=meta.collection('periods');
   }
   const lock=active==='legacy'?y.collection('timetable_control').doc('current'):meta.collection('control').doc('current');
   revision=(await tx.get(lock)).data()?.revision??0;
   if(!Number.isSafeInteger(revision)||revision<0)fail('Invalid timetable revision');
  }
  if(body.memberAction==='teacherSubstitutionsRead'){
   const docs=await bounded(tx,y.collection('substitution_assignments').where('substituteId','==',actor.staffId),1000);
   const items=[];
   for(const row of docs){
    const p=row.data();
    if(p.substituteId!==actor.staffId)fail('Invalid substitution identity',403);
    if(!date(p.date)||p.date<year.start||p.date>year.end||!id(p.periodId)||!id(p.classId)||!id(p.scheduleId)||!staffId(p.staffId)||p.staffId===actor.staffId||!timeValid(p)||!Number.isSafeInteger(p.timetableRevision)||p.timetableRevision<0)fail('Invalid substitute assignment');
    items.push({id:row.id,date:p.date,periodId:p.periodId,classId:p.classId,className:text(p.className),subject:text(p.subject),startMinute:p.startMinute,endMinute:p.endMinute,scheduleId:p.scheduleId,timetableRevision:p.timetableRevision,stale:!schedule||p.scheduleId!==schedule.id||p.timetableRevision!==revision});
   }
   items.sort((a,b)=>b.date.localeCompare(a.date)||a.startMinute-b.startMinute||a.id.localeCompare(b.id));
   return {staffId:actor.staffId,year,schedule,revision,items};
  }
  const identity=(await tx.get(school)).data(),branding={};
  for(const key of ['name','address','phones','phone','email'])if(typeof identity?.[key]==='string')branding[key]=identity[key].trim();
  const items=[];
  if(periods){
   const docs=await bounded(tx,periods.where('staffId','==',actor.staffId),1200);
   const assignments=new Map(),classes=new Map(),subjects=new Map();
   for(const row of docs){
    const p=row.data();
    if(p.staffId!==actor.staffId)fail('Invalid period identity',403);
    if(!id(row.id)||!id(p.assignmentId)||!id(p.classId)||!id(p.subjectId)||!timeValid(p)||!Number.isInteger(p.weekday)||p.weekday<1||p.weekday>7||(schedule.mode==='daily'&&p.weekday!==1))fail('Invalid teaching period');
    if(schedule.mode==='daily'&&!schedule.days.some(d=>d!==5||!schedule.fridayEnd||p.endMinute<=schedule.fridayEnd))fail('Period does not fit the active timetable');
    if(!assignments.has(p.assignmentId))assignments.set(p.assignmentId,(await tx.get(school.collection('teacher_assignments').doc(p.assignmentId))).data());
    const a=assignments.get(p.assignmentId);
    if(!a||a.active!==true||a.staffId!==actor.staffId||a.classId!==p.classId||a.subjectId!==p.subjectId)continue;
    if(!classes.has(p.classId))classes.set(p.classId,(await tx.get(school.collection('classes').doc(p.classId))).data());
    const cls=classes.get(p.classId);
    if(cls?.active!==true)continue;
    const k=p.classId+'/'+p.subjectId;
    if(!subjects.has(k))subjects.set(k,(await tx.get(school.collection('classes').doc(p.classId).collection('subjects').doc(p.subjectId))).data());
    const subject=subjects.get(k);
    if(subject?.active!==true)continue;
    items.push({id:row.id,assignmentId:p.assignmentId,staffId:actor.staffId,classId:p.classId,className:text(p.className),subjectId:p.subjectId,subject:text(subject.name),weekday:p.weekday,startMinute:p.startMinute,endMinute:p.endMinute});
   }
  }
  items.sort((a,b)=>a.weekday-b.weekday||a.startMinute-b.startMinute||a.id.localeCompare(b.id));
  return {staffId:actor.staffId,year,schedule,revision,items,branding};
 });
}
module.exports={teacherTimetableAction};
