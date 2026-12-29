'use strict';
const {TenantAccessError}=require('./tenant_authorization');
const {Timestamp}=require('firebase-admin/firestore');
const {createHash}=require('node:crypto');
const fail=(m,s=400)=>{throw new TenantAccessError(m,s);};
const id=x=>typeof x==='string'&&/^[A-Za-z0-9_-]{1,250}$/.test(x);
const sid=x=>typeof x==='string'&&/^ST-\d{4}-\d{4}$/.test(x);
const date=x=>typeof x==='string'&&/^\d{4}-\d{2}-\d{2}$/.test(x)&&Number.isFinite(Date.parse(x))&&new Date(x).toISOString().slice(0,10)===x;
const text=(x,max,required=false)=>{if(typeof x!=='string'||x.length>max||required&&!x.trim())fail('Invalid classwork text');return x.trim();};
const kinds=['homework','assignment','activity'];
const ownerActions=['classworkCreate','classworkSaveScores','classworkReview'];
const teacherActions=['classworkCreate','classworkSaveScores','classworkOfflineSaveScores','classworkReview','classworkTeacherList','classworkTeacherRegister','classworkTeacherSubmissions','classworkTeacherAssignments','classworkTeacherTopics'];
const parentActions=['classworkParentChildren','classworkParentList','classworkParentDetail','classworkParentSubmit'];
async function rows(tx,q,n){const result=await tx.get(q.limit(n+1));if(result.docs.length>n)fail('Too many records; choose a smaller class or period.',409);return result.docs;}
const samePlacement=(d,w)=>d?.status==='admitted'&&d.active===true&&d.classId===w.classId;
const enrolled=(d,w)=>samePlacement(d,w)&&typeof d.enrollmentStartedAt?.toMillis==='function'&&typeof w.createdAt?.toMillis==='function'&&d.enrollmentStartedAt.toMillis()<=w.createdAt.toMillis();
const publicWork=w=>Object.fromEntries(['title','kind','instructions','subject','subjectId','classId','className','dueDate','syllabusCoverage','active'].filter(k=>w[k]!==undefined).map(k=>[k,w[k]]));
// The version binds an offline score to the downloaded work definition,
 // not to grade_settings or individual scores. Other valid score batches
 // can therefore be committed without invalidating the remaining queue.
function offlineWorkVersion(w,workId){
 if(typeof w.createdAt?.toMillis!=='function'||!Number.isFinite(w.createdAt.toMillis()))fail('Classwork definition cannot be verified',409);
 return createHash('sha256').update(JSON.stringify([
  workId,w.assignmentId,w.staffId,w.classId,w.subjectId,w.kind,w.title,
  w.instructions??'',w.dueDate,w.syllabusCoverage??'',w.active,
  w.createdAt.toMillis(),typeof w.updatedAt?.toMillis==='function'?w.updatedAt.toMillis():null
 ])).digest('hex');
}
async function assignment(tx,school,aid,actor){
 if(!id(aid))fail('Choose a teacher assignment');
 const a=(await tx.get(school.collection('teacher_assignments').doc(aid))).data();
 if(!a||a.active!==true||!id(a.staffId)||!id(a.classId)||!id(a.subjectId)||actor.role==='teacher'&&actor.staffId!==a.staffId)fail('Assignment unavailable',403);
 const cls=school.collection('classes').doc(a.classId);
 const [c,s,t]=(await Promise.all([tx.get(cls),tx.get(cls.collection('subjects').doc(a.subjectId)),tx.get(school.collection('staff').doc(a.staffId))])).map(x=>x.data());
 if(c?.active!==true||s?.active!==true||t?.active!==true||t.roleType!=='teacher')fail('Class, subject or teacher is inactive',409);
 return {...a,subject:s.name,className:a.className??c.name??''};
}
async function classworkAction(scope,b,role='owner'){
 if(!(role==='owner'?ownerActions:role==='teacher'?teacherActions:parentActions).includes(b.action))fail('Classwork action not authorized',403);
 return scope.runTransaction(async(tx,school,verified)=>{
  const actor=role==='owner'?{uid:scope.uid,role}:verified;
  if(!actor||actor.uid!==scope.uid||actor.role!==role)fail('Verified account required',403);
  const work=school.collection('classwork'),students=school.collection('students'),now=Timestamp.now();
  if(b.action==='classworkCreate'){
   const a=await assignment(tx,school,b.assignmentId,actor),title=text(b.title,100,true);
   if(!kinds.includes(b.kind)||!date(b.dueDate)||title.includes('/'))fail('Invalid classwork type, title or due date');
   const instructions=text(b.instructions??'',1000),coverage=text(b.syllabusCoverage??'',20000);
   // Stable ID stays compatible with promotion and enrollment history path validation.
   const key='CW-'+createHash('sha256').update(JSON.stringify([a.classId,a.subjectId,b.kind,b.dueDate,title.toLowerCase()])).digest('hex');
   const ref=work.doc(key);
   if((await tx.get(ref)).data())fail('This classwork already exists. Open the existing record.',409);
   tx.create(ref,{kind:b.kind,title,instructions,subjectId:a.subjectId,syllabusCoverage:coverage,dueDate:b.dueDate,assignmentId:b.assignmentId,staffId:a.staffId,teacherUid:scope.uid,classId:a.classId,className:a.className,subject:a.subject,active:true,createdAt:now,updatedAt:now});
   return {id:key};
  }
  if(b.action==='classworkTeacherAssignments'){
   const found=await rows(tx,school.collection('teacher_assignments').where('staffId','==',actor.staffId),1000),items=[];
   for(const r of found){
    if(r.data().active!==true)continue;
    try{const a=await assignment(tx,school,r.id,actor);items.push({id:r.id,staffId:a.staffId,classId:a.classId,className:a.className,subjectId:a.subjectId,subject:a.subject,active:true});}
    catch(e){if(!(e instanceof TenantAccessError))throw e;}
   }
   return {items};
  }
  if(b.action==='classworkTeacherTopics'){
   const a=await assignment(tx,school,b.assignmentId,actor);
   if(!date(b.date))fail('Choose a valid date');
   const years=(await rows(tx,school.collection('academic_years'),100)).filter(r=>r.data().start<=b.date&&r.data().end>=b.date);
   if(years.length!==1)fail('No unique academic year contains this date',409);
   const y=years[0],plan=(await tx.get(school.collection('syllabus_classes').doc(a.classId).collection('years').doc(y.id).collection('plans').doc(a.subjectId))).data();
   if(plan?.published!==true||!Array.isArray(plan.topics)||plan.topics.length>100)fail('No published syllabus for this subject and year',409);
   return {year: y.data().title,topics:plan.topics};
  }
  if(b.action==='classworkTeacherList'){
   const found=await rows(tx,work.where('staffId','==',actor.staffId),1000);
   const activeAssignments=await rows(tx,school.collection('teacher_assignments').where('staffId','==',actor.staffId),1000);
   const allowed=new Map();
   for(const r of activeAssignments){
    if(r.data().active!==true)continue;
    try{allowed.set(r.id,await assignment(tx,school,r.id,actor));}
    catch(e){if(!(e instanceof TenantAccessError))throw e;}
   }
   return {items:found.filter(r=>{const w=r.data(),a=allowed.get(w.assignmentId);return w.active===true&&a?.classId===w.classId&&a?.subjectId===w.subjectId;}).map(r=>({id:r.id,...publicWork(r.data())}))};
  }
  let child;
  if(role==='parent'){
   if(b.action==='classworkParentChildren'){
    const children=[];
    for(const i of new Set(actor.linkedStudentIds)){
     if(!sid(i))continue;
     const s=(await tx.get(students.doc(i))).data();
     if(s?.status==='admitted'&&s.active===true&&s.details?.guardian?.email?.trim().toLowerCase()===actor.email)children.push({id:i,name:s.fullName??i});
    }
    return {children};
   }
   if(!sid(b.studentId)||!actor.linkedStudentIds.includes(b.studentId))fail('Child access unavailable',403);
   child=(await tx.get(students.doc(b.studentId))).data();
   if(child?.status!=='admitted'||child.active!==true||child.details?.guardian?.email?.trim().toLowerCase()!==actor.email)fail('Child access unavailable',403);
   if(b.action==='classworkParentList'){
    const found=await rows(tx,work.where('classId','==',child.classId),1000);
    return {items:found.filter(r=>r.data().active===true&&['homework','assignment'].includes(r.data().kind)&&enrolled(child,r.data())).map(r=>({id:r.id,...publicWork(r.data())}))};
   }
  }
  if(!id(b.workId))fail('Invalid classwork reference');
  const ref=work.doc(b.workId),w=(await tx.get(ref)).data();
  if(!w||!kinds.includes(w.kind)||!id(w.classId)||!id(w.assignmentId))fail('Classwork not found',404);
  if(role==='teacher'){
   const a=await assignment(tx,school,w.assignmentId,actor);
   if(a.staffId!==w.staffId||a.classId!==w.classId||a.subjectId!==w.subjectId)fail('Classwork access unavailable',403);
  }
  const scores=ref.collection('grade_scores'),config=ref.collection('grade_settings').doc('current'),submissions=ref.collection('submissions');
  if(role==='parent'){
   if(w.active!==true||!enrolled(child,w)||!['assignment','homework'].includes(w.kind))fail('Classwork access unavailable',403);
   const target=submissions.doc(b.studentId),old=(await tx.get(target)).data();
   if(b.action==='classworkParentDetail'){
    const grade=old?.status==='reviewed'?(await tx.get(scores.doc(b.studentId))).data():null;
    return {work:publicWork(w),submission:old?{answer:old.answer,status:old.status,feedback:old.feedback??''}:null,grade:grade?{score:grade.score,maximum:grade.maximum}:null};
   }
   if(old)fail('Work already submitted. Refresh to see the saved answer.',409);
   tx.create(target,{studentId:b.studentId,classId:w.classId,answer:text(b.answer,12000,true),status:'submitted',submittedBy:scope.uid,submittedAt:now});return {};
  }
  if(b.action==='classworkTeacherRegister'){
   const [roster,marks,settings]=await Promise.all([rows(tx,students.where('classId','==',w.classId),1000),rows(tx,scores,1000),tx.get(config)]);
   const current=roster.filter(r=>samePlacement(r.data(),w)),ids=new Set(current.map(r=>r.id));
   const grading=settings.data(),visible=marks.filter(r=>ids.has(r.id));
   if(grading&&(!Number.isFinite(grading.maximum)||grading.maximum<=0||grading.maximum>1000))fail('Invalid classwork grading settings',409);
   if(visible.some(r=>{const m=r.data();return !grading||m.studentId!==r.id||m.classId!==w.classId||!Number.isFinite(m.score)||m.score<0||m.score>grading.maximum||m.maximum!==grading.maximum;}))fail('Inconsistent saved classwork marks',409);
   return {work:{...publicWork(w),offlineVersion:offlineWorkVersion(w,b.workId)},roster:current.map(r=>({id:r.id,fullName:r.data().fullName??'',rollNo:r.data().rollNo??'',admissionNo:r.data().admissionNo??r.id,guardianName:r.data().guardianName??''})),scores:Object.fromEntries(visible.map(r=>[r.id,{score:r.data().score,maximum:r.data().maximum}])),configured:!!grading,maximum:grading?.maximum??null};
  }
  if(b.action==='classworkTeacherSubmissions'){
   if(!['homework','assignment'].includes(w.kind))fail('No submission register for this activity',400);
   const [roster,submitted]=await Promise.all([rows(tx,students.where('classId','==',w.classId),1000),rows(tx,submissions,1000)]);
   return {roster:roster.map(r=>({id:r.id,fullName:r.data().fullName??r.id})),submissions:submitted.map(r=>({id:r.id,status:r.data().status,answer:r.data().answer,feedback:r.data().feedback??''}))};
  }
  if(w.active!==true)fail('Classwork is archived',409);
  if(b.action==='classworkReview'){
   if(!sid(b.studentId)||!['assignment','homework'].includes(w.kind))fail('Invalid submission');
   const target=submissions.doc(b.studentId),old=(await tx.get(target)).data();
   if(!old||old.studentId!==b.studentId||old.classId!==w.classId||old.status!=='submitted')fail('Submission changed. Refresh.',409);
   tx.update(target,{status:'reviewed',feedback:text(b.feedback,3000,true),reviewedBy:scope.uid,reviewedAt:now});return {};
  }
  if(b.action==='classworkOfflineSaveScores'){
   if(role!=='teacher'||typeof b.offlineVersion!=='string'||!/^[a-f0-9]{64}$/.test(b.offlineVersion))fail('Verified offline classwork version required');
   if(b.offlineVersion!==offlineWorkVersion(w,b.workId))fail('Classwork definition changed. Review saved offline marks with the school.',409);
  }
  if(typeof b.maximum!=='number'||!Number.isFinite(b.maximum)||b.maximum<=0||b.maximum>1000||!b.scores||typeof b.scores!=='object'||Array.isArray(b.scores))fail('Invalid maximum or marks');
  const entries=Object.entries(b.scores);
  if(!entries.length||entries.length>200||entries.some(([i,n])=>!sid(i)||typeof n!=='number'||!Number.isFinite(n)||n<0||n>b.maximum))fail('Invalid marks (maximum 200 per save)');
  const settings=(await tx.get(config)).data();
  if(settings&&settings.maximum!==b.maximum)fail('Maximum marks changed. Refresh.',409);
  const pending=[];
  for(const [i,n] of entries){
   const target=scores.doc(i),[student,old]=(await Promise.all([tx.get(students.doc(i)),tx.get(target)])).map(x=>x.data());
   if(!samePlacement(student,w))fail('Student is not in the active class roster',409);
   if(old){if(old.score===n&&old.maximum===b.maximum&&old.studentId===i&&old.classId===w.classId)continue;fail('Saved marks are locked. Refresh.',409);}
   pending.push({i,n,target});
  }
  if(!pending.length)return {saved:0};
  if(!settings)tx.create(config,{maximum:b.maximum,recordedBy:scope.uid,recordedAt:now});
  for(const {i,n,target} of pending)tx.create(target,{studentId:i,classId:w.classId,score:n,maximum:b.maximum,recordedBy:scope.uid,recordedAt:now});
  return {saved:pending.length};
 });
}
module.exports={classworkAction,classworkOwnerActions:ownerActions,classworkTeacherActions:teacherActions,classworkParentActions:parentActions};
