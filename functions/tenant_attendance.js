'use strict';
const {TenantAccessError}=require('./tenant_authorization');
const {Timestamp}=require('firebase-admin/firestore');
const fail=(m,s=400)=>{throw new TenantAccessError(m,s);};
const id=v=>typeof v==='string'&&/^[A-Za-z0-9_-]{1,100}$/.test(v);
const statuses=['present','absent','late','leave','unmarked'];
const actions=['attendanceSave','attendanceAssignClass','attendanceRemoveClass'];
const today=()=>new Date(Date.now()+5*3600000).toISOString().slice(0,10);
function dateOK(d){return typeof d==='string'&&/^\d{4}-\d{2}-\d{2}$/.test(d)&&Number.isFinite(Date.parse(d))&&new Date(d).toISOString().slice(0,10)===d&&d>='2000-01-01'&&d<=today();}
const teacherActions=['attendanceTeacherAssignment','attendanceTeacherRegister','attendanceTeacherSave','attendanceTeacherReport'];
const emptyCounts=()=>Object.fromEntries(statuses.map(s=>[s,0]));
const totalCounts=c=>statuses.reduce((n,k)=>n+c[k],0);
function validatedCounts(day){
 if(day.reportCounts===undefined)return null;
 const c=day.reportCounts;
 if(!c||Object.keys(c).length!==statuses.length||statuses.some(k=>!Number.isSafeInteger(c[k])||c[k]<0)||totalCounts(c)>1000||day.reportRevision!==day.revision)fail('Attendance totals need verification',409);
 return {...c};
}
async function scanCounts(tx,day,classId,date,{roster=null,budget=null}={}){
 const limit=Math.min(1000,budget?budget.remaining:1000);
 const docs=(await tx.get(day.collection('marks').limit(limit+1))).docs;
 if(docs.length>limit)fail('Attendance report exceeds safe read limit. Choose a smaller period.',409);
 if(budget)budget.remaining-=docs.length;
 const counts=emptyCounts();
 for(const d of docs){
  const m=d.data();
  if(!id(d.id)||m.studentId!==d.id||m.classId!==classId||m.date!==date||!statuses.includes(m.status))fail('Inconsistent attendance mark',409);
  if(!roster||roster.has(d.id))counts[m.status]++;
 }
 return counts;
}
function reportRow(date,c,total=totalCounts(c)){
 return {date,total,present:c.present,absent:c.absent,late:c.late,leave:c.leave};
}
function dayKey(classId,date){return classId+'_'+date.replaceAll('-','');}
function periodBounds(b){
 if(!['recent','month','year','all'].includes(b.period)||!dateOK(b.referenceDate))fail('Invalid attendance report period');
 if(b.period==='recent'){
  const last=Date.parse(b.referenceDate);
  const dates=Array.from({length:7},(_,i)=>new Date(last-(6-i)*86400000).toISOString().slice(0,10));
  return {dates};
 }
 if(b.period==='all')return {};
 if(!Number.isInteger(b.year)||b.year<2000||b.year>2100||!Number.isInteger(b.month)||b.month<1||b.month>12)fail('Invalid report year or month');
 const month=b.period==='year'?1:b.month;
 const from=new Date(Date.UTC(b.year,month-1,1)).toISOString().slice(0,10);
 const to=new Date(Date.UTC(b.year,b.period==='year'?12:month,0)).toISOString().slice(0,10);
 return {from,to};
}
async function teacherReport(tx,school,b,assignment){
 const bounds=periodBounds(b),days=school.collection('attendance_days'),rows=[],budget={remaining:10000};
 if(bounds.dates){
  const students=(await tx.get(school.collection('students').where('classId','==',b.classId).where('status','==','admitted').where('active','==',true).limit(1001))).docs;
  if(students.length>1000)fail('Attendance roster exceeds safe limit',409);
  const roster=new Set(students.map(d=>d.id));
  for(const date of bounds.dates){
   const ref=days.doc(dayKey(b.classId,date)),data=(await tx.get(ref)).data();
   if(data&&(data.classId!==b.classId||data.date!==date))fail('Inconsistent attendance day',409);
   const counts=data?await scanCounts(tx,ref,b.classId,date,{roster,budget}):emptyCounts();
   rows.push(reportRow(date,counts,roster.size));
  }
 }else{
  let query=days.where('classId','==',b.classId);
  if(bounds.from)query=query.where('date','>=',bounds.from).where('date','<=',bounds.to);
  const docs=(await tx.get(query.limit(401))).docs;
  if(docs.length>400)fail('Attendance report exceeds 400 registers. Select a smaller period.',409);
  for(const d of docs){
   const data=d.data(),date=data.date;
   if(data.classId!==b.classId||!dateOK(date)||d.id!==dayKey(b.classId,date))fail('Inconsistent attendance day',409);
   const counts=validatedCounts(data)??await scanCounts(tx,days.doc(d.id),b.classId,date,{budget});
   rows.push(reportRow(date,counts));
  }
  rows.sort((a,b)=>a.date.localeCompare(b.date));
 }
 return {assignment,rows};
}
async function assignedClass(tx,school,actor){
 if(!actor||actor.role!=='teacher'||!id(actor.staffId))fail('Teacher access unavailable',403);
 const link=(await tx.get(school.collection('attendance_teacher_links').doc(actor.staffId))).data();
 if(!link||link.active!==true)return null;
 if(link.staffId!==actor.staffId||!id(link.classId))fail('Invalid attendance assignment',403);
 const [assignment,cls]=(await Promise.all([tx.get(school.collection('attendance_class_assignments').doc(link.classId)),tx.get(school.collection('classes').doc(link.classId))])).map(s=>s.data());
 if(assignment?.active!==true||assignment.staffId!==actor.staffId||assignment.classId!==link.classId||cls?.active!==true)fail('Attendance assignment unavailable',403);
 return {classId:link.classId,className:[cls.name,cls.section].filter(Boolean).join(' – '),staffId:actor.staffId,staffName:typeof link.staffName==='string'?link.staffName:'',active:true};
}
async function attendanceAction(scope,b,teacher=false){
 if(teacher?!teacherActions.includes(b.action):!actions.includes(b.action)||!id(b.classId))fail('Invalid class or attendance action');
 return scope.runTransaction(async(tx,school,actor)=>{
  if(teacher){
   if(actor?.uid!==scope.uid)fail('Teacher access unavailable',403);
   const assignment=await assignedClass(tx,school,actor);
   if(b.action==='attendanceTeacherAssignment')return {assignment};
   if(!assignment||b.classId!==assignment.classId)fail('Assigned class required',403);
   if(b.action==='attendanceTeacherReport')return teacherReport(tx,school,b,assignment);
   if(b.action==='attendanceTeacherRegister'){
    if(!dateOK(b.date))fail('Invalid attendance date');
    const dayId=b.classId+'_'+b.date.replaceAll('-',''),day=school.collection('attendance_days').doc(dayId);
    const [daySnap,roster,marks]=await Promise.all([tx.get(day),tx.get(school.collection('students').where('classId','==',b.classId).where('status','==','admitted').where('active','==',true).limit(1001)),tx.get(day.collection('marks').limit(1001))]);
    const stored=daySnap.data();
    if(stored&&(stored.classId!==b.classId||stored.date!==b.date))fail('Inconsistent attendance day',409);
    if(roster.docs.length>1000||marks.docs.length>1000)fail('Attendance register exceeds safe limit',409);
    const students=roster.docs.map(d=>{const s=d.data();if(!id(d.id)||s.classId!==b.classId||s.status!=='admitted'||s.active!==true)fail('Invalid roster',409);return {id:d.id,name:typeof s.fullName==='string'?s.fullName:'',rollNo:typeof s.rollNo==='string'?s.rollNo:'',guardianName:typeof s.guardianName==='string'?s.guardianName:'',classId:b.classId};});
    const ids=new Set(students.map(s=>s.id)),result={};
    for(const d of marks.docs){if(!ids.has(d.id))continue;const m=d.data();if(m.studentId!==d.id||m.classId!==b.classId||m.date!==b.date||!statuses.includes(m.status))fail('Inconsistent attendance mark',409);result[d.id]=m.status;}
    return {assignment,date:b.date,students,marks:result};
   }
  }
  const cls=school.collection('classes').doc(b.classId),classData=(await tx.get(cls)).data();
  if(!classData)fail('Class not found',404);
  const assignments=school.collection('attendance_class_assignments'),links=school.collection('attendance_teacher_links');
  if(b.action==='attendanceRemoveClass'){
   const ref=assignments.doc(b.classId),old=(await tx.get(ref)).data();
   if(!old)return {removed:false};
   if(!id(old.staffId))fail('Inconsistent attendance assignment',409);
   const link=links.doc(old.staffId),current=(await tx.get(link)).data();
   if(current?.classId!==b.classId||current.staffId!==old.staffId)fail('Inconsistent attendance assignment',409);
   tx.delete(ref);tx.delete(link);return {removed:true};
  }
  if(classData.active!==true)fail('Select an active class',409);
  if(b.action==='attendanceAssignClass'){
   if(!id(b.staffId))fail('Invalid staff member');
   const staff=(await tx.get(school.collection('staff').doc(b.staffId))).data();
   if(staff?.active!==true||staff.roleType!=='teacher')fail('Select an active teacher',409);
   const assignment=assignments.doc(b.classId),link=links.doc(b.staffId);
   const [oldClass,oldTeacher]=await Promise.all([tx.get(assignment),tx.get(link)]);
   const a=oldClass.data(),t=oldTeacher.data();
   if(a&&(!id(a.staffId)||a.classId!==b.classId)||t&&(!id(t.classId)||t.staffId!==b.staffId))fail('Inconsistent attendance assignment',409);
   const remove=[];
   if(t&&t.classId!==b.classId){const ref=assignments.doc(t.classId),old=(await tx.get(ref)).data();if(old?.staffId!==b.staffId||old.classId!==t.classId)fail('Inconsistent attendance assignment',409);remove.push(ref);}
   if(a&&a.staffId!==b.staffId){const ref=links.doc(a.staffId),old=(await tx.get(ref)).data();if(old?.classId!==b.classId||old.staffId!==a.staffId)fail('Inconsistent attendance assignment',409);remove.push(ref);}
   if(a?.staffId===b.staffId&&t?.classId!==b.classId||t?.classId===b.classId&&a?.staffId!==b.staffId)fail('Inconsistent attendance assignment',409);
   const data={classId:b.classId,className:[classData.name,classData.section].filter(Boolean).join(' – '),staffId:b.staffId,staffName:staff.fullName??'',active:true,updatedAt:Timestamp.now()};
   for(const ref of remove)tx.delete(ref);tx.set(assignment,data);tx.set(link,data);return {assigned:true};
  }
  if(!dateOK(b.date)||!b.changes||typeof b.changes!=='object'||Array.isArray(b.changes)||!b.expected||typeof b.expected!=='object'||Array.isArray(b.expected))fail('Invalid attendance date or changes');
  const entries=Object.entries(b.changes);
  if(entries.length<1||entries.length>240||Object.keys(b.expected).length!==entries.length||entries.some(([sid,v])=>!id(sid)||!statuses.includes(v)||!Object.hasOwn(b.expected,sid)||!statuses.includes(b.expected[sid])))fail('Invalid attendance marks (maximum 240 per save)');
  const dayId=b.classId+'_'+b.date.replaceAll('-',''),day=school.collection('attendance_days').doc(dayId),previousDay=(await tx.get(day)).data();
  if(previousDay&&(previousDay.classId!==b.classId||previousDay.date!==b.date))fail('Inconsistent attendance day',409);
  const changed=[];
  for(const [sid,status] of entries){
   const ref=day.collection('marks').doc(sid);
   const [student,previous]=await Promise.all([tx.get(school.collection('students').doc(sid)),tx.get(ref)]);
   const s=student.data(),old=previous.data();
   if(!s||s.status!=='admitted'||s.active!==true||s.classId!==b.classId)fail('Student is not in the active class roster',409);
   if(old&&(old.studentId!==sid||old.classId!==b.classId||old.date!==b.date||!statuses.includes(old.status)))fail('Inconsistent attendance mark',409);
   const current=old?.status??'unmarked';
   if(current===status)continue;
   if(current!==b.expected[sid])fail('Attendance changed. Refresh the register before saving.',409);
   changed.push({sid,status,ref,previousStatus:old?old.status:null});
  }
  if(!changed.length)return {saved:0};
  const counts=previousDay?(validatedCounts(previousDay)??await scanCounts(tx,day,b.classId,b.date)):emptyCounts();
  for(const {status,previousStatus} of changed){
   if(previousStatus!==null)counts[previousStatus]--;
   counts[status]++;
  }
  if(statuses.some(k=>counts[k]<0)||totalCounts(counts)>1000)fail('Attendance totals need verification',409);
  const now=Timestamp.now(),revision=(Number.isSafeInteger(previousDay?.revision)?previousDay.revision:0)+1;
  tx.set(day,{classId:b.classId,date:b.date,lastEditedAt:now,lastEditedBy:scope.uid,revision,reportCounts:counts,reportRevision:revision},{merge:true});
  for(const {sid,status,ref} of changed){
   const data={studentId:sid,classId:b.classId,date:b.date,status};
   tx.set(ref,{...data,updatedBy:scope.uid,updatedAt:now},{merge:true});
   tx.set(school.collection('parent_attendance').doc(sid).collection('days').doc(dayId),data);
  }
  return {saved:changed.length};
 });
}
module.exports={attendanceActions:actions,attendanceTeacherActions:teacherActions,attendanceAction};
