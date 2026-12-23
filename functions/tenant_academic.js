'use strict';
const {TenantAccessError}=require('./tenant_authorization');
const {Timestamp}=require('firebase-admin/firestore');
const {version}=require('./tenant_admission');
const {isDeepStrictEqual}=require('node:util');
const fail=(m,s=400)=>{throw new TenantAccessError(m,s);};
const id=x=>typeof x==='string'&&/^[A-Za-z0-9_-]{1,250}$/.test(x);
const date=x=>typeof x==='string'&&/^\d{4}-\d{2}-\d{2}$/.test(x)&&Number.isFinite(Date.parse(x))&&new Date(x).toISOString().slice(0,10)===x;
const today=()=>new Date(Date.now()+5*3600000).toISOString().slice(0,10);
const key=x=>String(x??'').trim().replaceAll('–','-').replace(/\s+/g,'');
const str=(v,max,required=false)=>{if(typeof v!=='string'||v.length>max||(required&&!v.trim()))fail('Invalid curriculum text');return v.trim();};
const actions=['academicSaveYear','academicSavePlan','academicCopyPlan','academicSaveProgress','academicLogLesson','academicProposeRevision','academicDecideRevision','academicSaveTerm','academicSaveClosure','academicRemoveClosure','academicCreateDailyLesson','academicFinishDailyLesson','academicRecordTopicResult'];
async function bounded(tx,q,n){const s=await tx.get(q.limit(n+1));if(s.docs.length>n)fail('Too many academic records; narrow the request.',409);return s.docs;}
function expected(old,b){if(version(old?.updatedAt)!==b.expectedUpdatedAt)fail('Record changed. Reload before saving.',409);}
function yearInput(v){
 if(!v||!date(v.start)||!date(v.end)||v.start>=v.end||!['planning','active','archived'].includes(v.status)||!Array.isArray(v.terms)||v.terms.length>20)fail('Invalid academic year');
 const title=str(v.title,80,true),m=/^(\d{4})-(\d{4})$/.exec(key(title));
 if(!m||Number(m[2])!==Number(m[1])+1)fail('Use consecutive year names such as 2026–2027.');
 const terms=v.terms.map(x=>str(x,80,true));if(new Set(terms).size!==terms.length)fail('Duplicate terms');
 return {title,start:v.start,end:v.end,terms,status:v.status};
}
function topics(input,y){
 if(!Array.isArray(input)||input.length<1||input.length>100)fail('Enter 1–100 topics');
 const seen=new Set(),out=input.map(t=>{
  if(!t||!id(t.id)||seen.has(t.id)||!Number.isInteger(t.periods)||t.periods<1||t.periods>300)fail('Invalid or duplicate topic');
  seen.add(t.id);
  const due=str(t.due??'',10),term=str(t.term??'',80);
  if(due&&(!date(due)||due<y.start||due>y.end)||term&&!y.terms.includes(term))fail('Topic dates or terms are outside the academic year');
  return {id:t.id,chapter:str(t.chapter,500,true),topic:str(t.topic,500,true),pages:str(t.pages??'',500),objective:str(t.objective??'',2000),periods:t.periods,due,term};
 });
 if(Buffer.byteLength(JSON.stringify(out))>500000)fail('Curriculum too large');
 return out;
}
async function academicAction(scope,b){
 if(!actions.includes(b.action)||!id(b.yearId))fail('Invalid academic request');
 return scope.runTransaction(async(tx,school)=>{
  const years=school.collection('academic_years'),yr=years.doc(b.yearId),old=(await tx.get(yr)).data(),now=Timestamp.now();
  if(b.action==='academicSaveYear'){
   expected(old,b);
   const v=yearInput(b.value);
   if(old?.status==='archived')fail('Archived years cannot be changed',409);
   if(v.status==='archived'||old?.status==='active'&&v.status!=='active')fail('Use the verified academic-year closing workflow to archive the active year.',409);
   if(old&&old.title!==v.title)fail('Academic year name is permanent',409);
   const others=await bounded(tx,years,100);
   for(const r of others){if(r.id===b.yearId)continue;const d=r.data();if(key(d.title).toLowerCase()===key(v.title).toLowerCase()||v.start<=d.end&&v.end>=d.start||v.status==='active'&&d.status==='active')fail('Academic year overlaps, duplicates, or conflicts with another active year',409);}
   if(old&&(old.start!==v.start||old.end!==v.end||!isDeepStrictEqual(old.terms,v.terms))){
    const [terms,closures,classes]=await Promise.all([bounded(tx,yr.collection('term_dates'),20),bounded(tx,yr.collection('closures'),200),bounded(tx,school.collection('classes'),300)]);
    if(terms.length||closures.length)fail('Dated terms or closures already exist',409);
    for(const c of classes){if((await tx.get(school.collection('syllabus_classes').doc(c.id).collection('years').doc(b.yearId).collection('plans').limit(1))).docs.length)fail('Curriculum already exists',409);}
   }
   const control=school.collection('academic_year_control').doc('current'),rev=(await tx.get(control)).data()?.revision??0;
   if(!Number.isSafeInteger(rev)||rev<0||rev>=Number.MAX_SAFE_INTEGER)fail('Invalid academic calendar revision',409);
   tx.set(yr,{...v,updatedAt:now});tx.set(control,{revision:rev+1,yearId:b.yearId,updatedAt:now});return {id:b.yearId};
  }
  if(!old||old.status==='archived')fail('Choose an open academic year',409);
  if(['academicSaveTerm','academicSaveClosure','academicRemoveClosure'].includes(b.action)){
   const term=b.action==='academicSaveTerm',col=yr.collection(term?'term_dates':'closures');
   const v=b.value??{},docId=term?encodeURIComponent(str(v.term,80,true)):b.itemId;
   if(!term&&!id(docId))fail('Invalid closure');
   const ref=col.doc(docId),saved=(await tx.get(ref)).data();expected(saved,b);
   if(b.action==='academicRemoveClosure'){if(!saved)fail('Closure not found',404);tx.delete(ref);return {};}
   if(!date(v.startDate)||!date(v.endDate)||v.startDate>v.endDate||v.startDate<old.start||v.endDate>old.end)fail('Dates must be within the academic year');
   if(term){
    if(!old.terms.includes(v.term))fail('Unknown term');
    const others=await bounded(tx,col,20);
    if(others.some(r=>r.id!==docId&&v.startDate<=r.data().endDate&&v.endDate>=r.data().startDate))fail('Teaching term dates overlap',409);
   }
   tx.set(ref,{...(term?{term:v.term}:{title:str(v.title,100,true)}),startDate:v.startDate,endDate:v.endDate,updatedAt:now});return {};
  }
  if(!id(b.classId)||!id(b.subjectId))fail('Select a class and subject');
  const c=school.collection('classes').doc(b.classId),s=c.collection('subjects').doc(b.subjectId);
  const plan=school.collection('syllabus_classes').doc(b.classId).collection('years').doc(b.yearId).collection('plans').doc(b.subjectId);
  const [cls,subject,current]=(await Promise.all([tx.get(c),tx.get(s),tx.get(plan)])).map(x=>x.data());
  if(!cls||!subject||cls.active!==true||subject.active!==true)fail('Choose an active class and subject',409);
  const identity={classId:b.classId,yearId:b.yearId,subjectId:b.subjectId,subject:subject.name,className:[cls.name,cls.section].filter(Boolean).join(' – ')};
  if(current&&(current.classId!==b.classId||current.yearId!==b.yearId||current.subjectId!==b.subjectId))fail('Curriculum reference is inconsistent',409);
  if(b.action==='academicSavePlan'||b.action==='academicCopyPlan'){
   if(b.action==='academicCopyPlan'){
    if(current)return {copied:false};
    if(!id(b.sourceYearId)||b.sourceYearId===b.yearId)fail('Invalid source year');
    const source=(await tx.get(years.doc(b.sourceYearId))).data();
    const src=(await tx.get(school.collection('syllabus_classes').doc(b.classId).collection('years').doc(b.sourceYearId).collection('plans').doc(b.subjectId))).data();
    if(!source||!src||src.classId!==b.classId||src.yearId!==b.sourceYearId||src.subjectId!==b.subjectId)fail('Source curriculum not found',404);
    tx.create(plan,{...identity,book:str(src.book??'',200),topics:topics(src.topics.map(t=>({...t,due:'',term:''})),old),published:false,updatedAt:now});return {copied:true};
   }
   expected(current,b);
   if(current?.published===true)fail('Published curriculum requires an approved revision',409);
   const v=b.value;
   if(!v||typeof v.published!=='boolean')fail('Invalid plan');
   tx.set(plan,{...identity,book:str(v.book??'',200),topics:topics(v.topics,old),published:v.published,updatedAt:now});return {};
  }
  if(!current||current.published!==true)fail('Publish syllabus first',409);
  const topicMap=new Map(current.topics.map(t=>[t.id,t]));
  if(b.action==='academicRecordTopicResult'){
   const v=b.value,t=topicMap.get(v?.topicId);
   if(old.status!=='active'||!t||!id(v.studentId)||!date(v.date)||v.date!==today()||v.date<old.start||v.date>old.end||typeof v.score!=='number'||typeof v.maxMarks!=='number'||!Number.isFinite(v.score)||!Number.isFinite(v.maxMarks)||v.maxMarks<=0||v.maxMarks>1000||v.score<0||v.score>v.maxMarks)fail('Invalid formative assessment or school date');
   const student=(await tx.get(school.collection('students').doc(v.studentId))).data();
   if(student?.active!==true||student.status!=='admitted'||student.classId!==b.classId)fail('Student is not enrolled in this class',409);
   const ref=plan.collection('topic_results').doc(t.id+'__'+v.studentId+'__'+v.date);
   if((await tx.get(ref)).data())fail('A topic observation for this student and date already exists',409);
   tx.create(ref,{studentId:v.studentId,studentName:str(student.fullName??v.studentId,200,true),topicId:t.id,topic:t.topic,score:v.score,maxMarks:v.maxMarks,date:v.date,createdBy:scope.uid,createdAt:now});
   return {};
  }
  if(!id(b.itemId))fail('Invalid operation reference');
  if(b.action==='academicCreateDailyLesson'||b.action==='academicFinishDailyLesson'){
   const ref=plan.collection('daily_lesson_plans').doc(b.itemId),prior=(await tx.get(ref)).data();
   if(b.action==='academicCreateDailyLesson'){
    if(prior)fail('Lesson plan already exists',409);
    const v=b.value,t=topicMap.get(v?.topicId);
    if(!t||!date(v.date)||v.date<old.start||v.date>old.end||!Number.isInteger(v.periods)||v.periods<1||v.periods>20)fail('Invalid daily lesson plan');
    tx.create(ref,{date:v.date,topicId:t.id,topic:t.chapter+' — '+t.topic,objective:str(v.objective,1000,true),activities:str(v.activities??'',2000),homework:str(v.homework??'',1000),periods:v.periods,status:'planned',createdBy:scope.uid,createdAt:now,updatedAt:now});
    return {};
   }
   if(!prior||prior.status!=='planned'||typeof b.completed!=='boolean')fail('Lesson plan changed. Refresh.',409);
   expected(prior,b);
   if(b.completed){
    if(!date(prior.date)||prior.date>today()||!topicMap.has(prior.topicId)||prior.date<old.start||prior.date>old.end)fail('Future or invalid lessons cannot be marked taught.',409);
    const log=plan.collection('lessons').doc(b.itemId);
    if((await tx.get(log)).data())fail('Teaching log already exists',409);
    tx.create(log,{date:prior.date,topicId:prior.topicId,topic:prior.topic,periods:prior.periods,notes:str(b.notes??'',2000),createdBy:scope.uid,createdAt:now});
   }
   tx.update(ref,{status:b.completed?'completed':'cancelled',finishedBy:scope.uid,updatedAt:now});
   return {};
  }
  if(b.action==='academicSaveProgress'){
   const ref=plan.collection('progress').doc('current'),history=plan.collection('progress_history').doc(b.itemId);
   const [prior,already]=(await Promise.all([tx.get(ref),tx.get(history)])).map(x=>x.data());
   if(already)fail('Progress operation already recorded. Reload.',409);
   expected(prior,b);
   const v=b.value;
   if(!v||!Array.isArray(v.completed)||!v.partial||typeof v.partial!=='object'||Array.isArray(v.partial)||new Set(v.completed).size!==v.completed.length||v.completed.some(i=>!topicMap.has(i))||Object.entries(v.partial).some(([i,n])=>!topicMap.has(i)||v.completed.includes(i)||!Number.isInteger(n)||n<0||n>100))fail('Invalid topic progress');
   const next={completed:v.completed,partial:v.partial,note:str(v.note??'',2000),updatedBy:scope.uid,updatedAt:now,historyId:b.itemId};
   tx.set(ref,next);tx.create(history,{before:prior??{},after:next,createdAt:now,createdBy:scope.uid});return {seconds:now.seconds,nanoseconds:now.nanoseconds};
  }
  if(b.action==='academicLogLesson'){
   const v=b.value,t=topicMap.get(v?.topicId),ref=plan.collection('lessons').doc(b.itemId);
   if(!t||!date(v.date)||v.date<old.start||v.date>old.end||v.date>today()||!Number.isInteger(v.periods)||v.periods<1||v.periods>20)fail('Invalid lesson');
   if((await tx.get(ref)).data())fail('Lesson already recorded',409);
   tx.create(ref,{date:v.date,periods:v.periods,topicId:t.id,topic:t.chapter+' — '+t.topic,notes:str(v.notes??'',2000),createdBy:scope.uid,createdAt:now});return {};
  }
  const ref=plan.collection('revisions').doc(b.itemId),proposal=(await tx.get(ref)).data();
  if(b.action==='academicProposeRevision'){
   expected(current,b);
   if(proposal)fail('Revision already exists',409);
   const after=topics(b.value?.after,old);
   if(after.length!==topicMap.size||after.some(t=>!topicMap.has(t.id)))fail('Revision must preserve existing topic IDs');
   tx.create(ref,{before:current.topics,after,reason:str(b.value?.reason,1000,true),status:'pending',proposedBy:scope.uid,createdAt:now});return {};
  }
  if(!proposal||proposal.status!=='pending'||typeof b.approve!=='boolean')fail('Revision is no longer pending',409);
  if(b.approve){
   if(!isDeepStrictEqual(proposal.before,current.topics))fail('Curriculum changed since proposal. Reject and propose again.',409);
   const after=topics(proposal.after,old);
   if(after.length!==topicMap.size||after.some(t=>!topicMap.has(t.id)))fail('Revision must preserve existing topic IDs');
   tx.update(plan,{topics:after,lastRevisionId:b.itemId,updatedAt:now});
  }
  tx.update(ref,{status:b.approve?'approved':'rejected',decidedBy:scope.uid,decidedAt:now});return {};
 });
}
module.exports={academicActions:actions,academicAction};
