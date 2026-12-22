'use strict';
const {TenantAccessError}=require('./tenant_authorization');
const {Timestamp}=require('firebase-admin/firestore');
const fail=(m,s=400)=>{throw new TenantAccessError(m,s);};
const id=v=>typeof v==='string'&&/^[A-Za-z0-9_-]{1,100}$/.test(v);
const statuses=['present','absent','late','leave','unmarked'];
const actions=['attendanceSave','attendanceAssignClass','attendanceRemoveClass'];
const today=()=>new Date(Date.now()+5*3600000).toISOString().slice(0,10);
function dateOK(d){return typeof d==='string'&&/^\d{4}-\d{2}-\d{2}$/.test(d)&&Number.isFinite(Date.parse(d))&&new Date(d).toISOString().slice(0,10)===d&&d>='2000-01-01'&&d<=today();}
async function attendanceAction(scope,b){
 if(!actions.includes(b.action)||!id(b.classId))fail('Invalid class or attendance action');
 return scope.runTransaction(async(tx,school)=>{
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
   changed.push({sid,status,ref});
  }
  if(!changed.length)return {saved:0};
  const now=Timestamp.now();
  tx.set(day,{classId:b.classId,date:b.date,lastEditedAt:now,lastEditedBy:scope.uid,revision:(Number.isSafeInteger(previousDay?.revision)?previousDay.revision:0)+1},{merge:true});
  for(const {sid,status,ref} of changed){
   const data={studentId:sid,classId:b.classId,date:b.date,status};
   tx.set(ref,{...data,updatedBy:scope.uid,updatedAt:now},{merge:true});
   tx.set(school.collection('parent_attendance').doc(sid).collection('days').doc(dayId),data);
  }
  return {saved:changed.length};
 });
}
module.exports={attendanceActions:actions,attendanceAction};
