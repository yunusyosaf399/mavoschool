'use strict';
const {TenantAccessError}=require('./tenant_authorization');
const {Timestamp,FieldValue}=require('firebase-admin/firestore');
const {sourceSession,targetSession,verifyClosingStudent}=require('./tenant_year_closing');
const fail=(m,status=409)=>{throw new TenantAccessError(m,status);};
const safeId=v=>typeof v==='string'&&/^[A-Za-z0-9_-]{1,250}$/.test(v);
const map=v=>v&&typeof v==='object'&&!Array.isArray(v)?v:{};
const pick=(d,keys)=>Object.fromEntries(keys.filter(k=>Object.hasOwn(d,k)).map(k=>[k,d[k]]));
const label=(d,id)=>[d.name,d.section].filter(Boolean).join(' – ')||id;
const yearKey=v=>String(v??'').trim().replaceAll('–','-').replace(/\s+/g,'');
const day=v=>v&&typeof v.toMillis==='function'?new Date(v.toMillis()+5*3600000).toISOString().slice(0,10):'';
const within=(date,start,end)=>!date||(!start||date>=start)&&date<=end;
const workFields=['title','subject','instructions','syllabusCoverage','dueDate','kind','classId','active'];
// Adapt the original directory-promotion history contract to the verified
// school reference. Never use a global collection-group query or root path.
async function promoteStudent(scope,b){
 const {studentId,fromClass,toClass,academicYear,term,operationId,sourceYearId,targetYearId}=b;
 const closing=sourceYearId!==undefined||targetYearId!==undefined;
 const y=typeof academicYear==='string'?/^(\d{4})[-–](\d{4})$/.exec(academicYear):null;
 if(!/^ST-\d{4}-\d{4}$/.test(studentId??'')||![fromClass,toClass,operationId].every(safeId)||(!closing&&fromClass===toClass)||!y||Number(y[2])!==Number(y[1])+1||!['Annual','Term 1','Term 2','Term 3'].includes(term)||(closing&&(!safeId(sourceYearId)||!safeId(targetYearId)||term!=='Annual')))fail('Invalid promotion details',400);
 const historyId=operationId+'_'+studentId;
 if(!safeId(historyId))fail('Invalid operation ID',400);
 return scope.runTransaction(async(tx,school)=>{
  const col=n=>school.collection(n),student=col('students').doc(studentId),history=col('student_enrollment_history').doc(historyId);
  const oldHistory=(await tx.get(history)).data();
  if(oldHistory){
   if(oldHistory.studentId!==studentId||oldHistory.fromClassId!==fromClass||oldHistory.toClassId!==toClass||oldHistory.academicYear!==academicYear||oldHistory.term!==term||(oldHistory.closingSourceId??null)!==(sourceYearId??null)||(oldHistory.closingTargetId??null)!==(targetYearId??null))fail('Operation ID already used');
   return {id:historyId,alreadyCompleted:true};
  }
  const [s,f,t,x]=await Promise.all([tx.get(student),tx.get(col('classes').doc(fromClass)),tx.get(col('classes').doc(toClass)),tx.get(col('student_exit_clearances').doc(studentId))]);
  const d=s.data(),from=f.data(),to=t.data();
  if(!d||d.status!=='admitted'||d.active!==true||d.classId!==fromClass)fail('Student placement changed. Reload the list.');
  if(!from||to?.active!==true)fail('Destination class is no longer active.');
  if(x.data()?.state==='pending')fail('Resolve pending exit clearance before placement.');
  async function bounded(q,limit){const result=await tx.get(q.limit(limit+1));if(result.docs.length>limit)fail('Enrollment exceeds safe history query size. No records changed.');return result.docs;}
  const details=map(d.details),previousAcademic=map(details.academic),oldYear=yearKey(previousAcademic.academicYear);
  const now=Timestamp.now(),started=day(d.enrollmentStartedAt),end=day(now);
  if(d.enrollmentStartedAt!=null&&!started)fail('Invalid enrollment start timestamp.');
  const [years,days,papers,fees,receipts,work]=await Promise.all([
   bounded(col('academic_years'),100),
   bounded(col('attendance_days').where('classId','==',fromClass),2000),
   bounded(col('examinations').where('classId','==',fromClass),2000),
   bounded(col('finance_fee_bills').where('studentId','==',studentId),2000),
   bounded(col('finance_ledger').where('studentId','==',studentId),2000),
   bounded(col('classwork').where('classId','==',fromClass),2000)
  ]);
  if(closing){
   const source=await sourceSession(tx,school,sourceYearId),target=await targetSession(tx,school,source,targetYearId);
   if(target.key!==yearKey(academicYear))fail('Destination year changed. Refresh.');
   if(years.some(r=>r.id!==source.id&&r.data().status==='active'))fail('Resolve multiple active academic sessions before closing.');
   await verifyClosingStudent(tx,school,source,studentId,d,papers);
  }else if(years.length&&!years.some(r=>r.data().status==='active'&&yearKey(r.data().title)===yearKey(academicYear)))fail('The selected academic session is no longer active.');
  const matchedYears=oldYear?years.filter(r=>yearKey(r.data().title)===oldYear):[],yearId=matchedYears.length===1?matchedYears[0].id:'';
  if(yearId&&!safeId(yearId))fail('Invalid academic year ID.');
  const plans=yearId?await bounded(col('syllabus_classes').doc(fromClass).collection('years').doc(yearId).collection('plans').where('published','==',true),220):[];
  const paths={attendance:[],exams:[],papers:[],fees:[],receipts:[]},verifiedDays=new Set();
  // Parent documents and mark IDs follow the original attendance/exam schema.
  // Read only within this school's class, including marks outside the date
  // window for verified historical classwork membership.
  const markParents=[...days.map(r=>({r,kind:'attendance'})),...papers.map(r=>({r,kind:'exams'}))];
  for(let i=0;i<markParents.length;i+=40){
   const chunk=markParents.slice(i,i+40),marks=await Promise.all(chunk.map(({r})=>tx.get(r.ref.collection('marks').doc(studentId))));
   for(let j=0;j<chunk.length;j++){
    const {r,kind}=chunk[j],m=marks[j].data();
    if(!m||m.studentId!==studentId||m.classId!==fromClass)continue;
    if(kind==='attendance'){
     const date=String(m.date??'');
     if(within(date,started,end))paths.attendance.push('attendance_days/'+r.id+'/marks/'+studentId);
     if(['present','late','absent','leave'].includes(m.status))verifiedDays.add(date);
    }else if(within(String(r.data().examDate??''),started,end))paths.exams.push('examinations/'+r.id+'/marks/'+studentId);
   }
  }
  for(const r of papers)if(Object.hasOwn(map(r.data().rosterSnapshot),studentId)&&within(String(r.data().examDate??''),started,end))paths.papers.push('examinations/'+r.id);
  const billIds=new Set();
  for(const r of fees){const v=r.data();if(v.studentId===studentId&&v.classId===fromClass&&within(day(v.createdAt),started,end)){billIds.add(r.id);paths.fees.push('finance_fee_bills/'+r.id);}}
  for(const r of receipts){const v=r.data();if(v.studentId===studentId&&v.sourceType==='fee'&&billIds.has(v.sourceId))paths.receipts.push('finance_ledger/'+r.id);}
  const selectedWork=work.filter(r=>within(day(r.data().createdAt),started,end));
  if(selectedWork.length>220||selectedWork.length*2+plans.length+13>490||Buffer.byteLength(JSON.stringify(paths))>600000)fail('Enrollment exceeds safe transaction size. No records changed.');
  for(const r of plans)if(!safeId(r.id)||!Array.isArray(r.data().topics)||r.data().topics.length>100)fail('Invalid published syllabus.');
  for(const r of selectedWork)if(!safeId(r.id))fail('Invalid classwork ID.');
  const academic={...previousAcademic,classId:toClass,academicYear,term};
  // Every read is complete before the first transaction write.
  tx.create(history,{studentId,admissionNo:d.admissionNo??studentId,fullName:d.fullName??'',guardianName:d.guardianName??'',rollNo:d.rollNo??'',fromClassId:fromClass,fromClassName:label(from,fromClass),toClassId:toClass,toClassName:label(to,toClass),previousAcademic,academicYear,term,...(closing?{closingSourceId:sourceYearId,closingTargetId:targetYearId,decision:fromClass===toClass?'repeat':'promote'}:{}),startedAt:d.enrollmentStartedAt??null,closedAt:now,promotedBy:scope.uid,records:paths,classworkCount:selectedWork.length,legacyStartUnknown:!started,syllabusCount:plans.length,syllabusYearId:yearId,syllabusMatch:matchedYears.length===1?'matched':matchedYears.length===0?'not recorded / no matching year':'ambiguous year'});
  tx.update(student,{classId:toClass,details:{...details,academic},lastEnrollmentHistoryId:historyId,enrollmentStartedAt:now,updatedAt:now});
  const roster=(classId,active)=>({studentId,classId,fullName:d.fullName??'',guardianName:d.guardianName??'',rollNo:d.rollNo??'',active,updatedAt:now});
  if(fromClass!==toClass)tx.set(col('class_rosters').doc(fromClass).collection('students').doc(studentId),roster(fromClass,false),{merge:true});
  tx.set(col('class_rosters').doc(toClass).collection('students').doc(studentId),roster(toClass,true),{merge:true});
  tx.set(col('parent_children').doc(studentId),{fullName:d.fullName??'Student',guardianName:d.guardianName??'',classId:toClass,className:label(to,toClass),academicYear,...(fromClass!==toClass?{historyClassIds:FieldValue.arrayUnion(fromClass)}:{})},{merge:true});
  const profile={...pick(d,['fullName','admissionNo','rollNo','gender','status','active']),...pick(map(details.student),['dateOfBirth','gender','nationality']),classId:toClass};
  if(academic.admissionDate!=null)profile.admissionDate=academic.admissionDate;
  else if(d.admittedAt)profile.admissionDate=day(d.admittedAt);
  tx.set(col('parent_profiles').doc(studentId),profile);
  tx.set(col('parent_documents').doc(studentId),{photoPath:d.photoPath??'',attachments:map(d.attachments)});
  tx.set(col('inventory_student_directory').doc(studentId),roster(toClass,true));
  for(const r of plans){const p=r.data();tx.create(col('parent_syllabus_history').doc(studentId).collection('items').doc(historyId+'_'+r.id),{historyId,classId:fromClass,className:label(from,fromClass),yearId,yearTitle:matchedYears[0].data().title,subject:p.subject??'',subjectId:r.id,book:p.book??'',topics:p.topics,capturedAt:now});}
  for(const r of selectedWork){const v=r.data(),safe=pick(v,workFields),created=day(v.createdAt),verified=!!created&&(started?within(created,started,end):verifiedDays.has(created));tx.create(history.collection('enrollment_work').doc(r.id),{...safe,membershipVerified:verified,createdDate:created});if(verified)tx.set(col('parent_classwork_history').doc(studentId).collection('items').doc(r.id),safe);}
  return {id:historyId,alreadyCompleted:false};
 });
}
module.exports={promoteStudent};
