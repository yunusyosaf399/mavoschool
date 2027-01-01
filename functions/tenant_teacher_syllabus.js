'use strict';
const {TenantAccessError}=require('./tenant_authorization');
const {academicAction}=require('./tenant_academic');
const {version}=require('./tenant_admission');
const fail=(m,s=409)=>{throw new TenantAccessError(m,s);};
const id=x=>typeof x==='string'&&/^[A-Za-z0-9_-]{1,250}$/.test(x);
const staffId=x=>typeof x==='string'&&/^EMP-\d{4}-\d{4}$/.test(x);
const writes=new Set(['academicSaveProgress','academicLogLesson','academicCreateDailyLesson','academicFinishDailyLesson','academicProposeRevision']);
async function bounded(tx,q,cap){
 const {docs}=await tx.get(q.limit(cap+1));
 if(docs.length>cap)fail('Too many curriculum records. Contact your school.');
 return docs;
}
function text(value,max=2000){
 if(typeof value!=='string'||value.length>max)fail('Invalid stored curriculum information');
 return value;
}
function fields(data,keys){
 const result={};
 for(const k of keys)if(data?.[k]!==undefined)result[k]=data[k];
 return result;
}
async function assigned(tx,school,actor,assignmentId){
 if(!id(assignmentId))fail('Select an assigned subject',400);
 const a=(await tx.get(school.collection('teacher_assignments').doc(assignmentId))).data();
 if(!a||a.active!==true||a.staffId!==actor.staffId||!id(a.classId)||!id(a.subjectId))fail('Teaching assignment unavailable',403);
 const c=school.collection('classes').doc(a.classId);
 const [cls,subject]=await Promise.all([tx.get(c),tx.get(c.collection('subjects').doc(a.subjectId))]);
 if(cls.data()?.active!==true||subject.data()?.active!==true)fail('Teaching assignment unavailable',403);
 return {assignmentId,classId:a.classId,subjectId:a.subjectId,className:[cls.data().name,cls.data().section].filter(Boolean).join(' – '),subject:text(subject.data().name,500)};
}
async function activeYear(tx,school,expected){
 const rows=await bounded(tx,school.collection('academic_years').where('status','==','active'),1);
 if(!rows.length)fail('No active academic year',404);
 const row=rows[0],y=row.data();
 if(!id(row.id)||typeof y.title!=='string'||typeof y.start!=='string'||typeof y.end!=='string'||!Array.isArray(y.terms))fail('Invalid academic year');
 if(expected!==undefined&&expected!==row.id)fail('Active academic year changed. Reload.');
 return {id:row.id,...fields(y,['title','start','end','status','terms'])};
}
function planRef(school,a,y){return school.collection('syllabus_classes').doc(a.classId).collection('years').doc(y.id).collection('plans').doc(a.subjectId);}
function checkPlan(plan,a,y){
 if(!plan||plan.published!==true)fail('Published curriculum unavailable',404);
 if(plan.classId!==a.classId||plan.subjectId!==a.subjectId||plan.yearId!==y.id||!Array.isArray(plan.topics)||plan.topics.length>100)fail('Curriculum identity changed');
}
function topics(plan){
 const seen=new Set();
 return plan.topics.map(t=>{
  if(!id(t?.id)||seen.has(t.id)||!Number.isInteger(t.periods)||t.periods<1||t.periods>300)fail('Invalid curriculum topic');
  seen.add(t.id);
  return {id:t.id,chapter:text(t.chapter,500),topic:text(t.topic,500),pages:text(t.pages??'',500),objective:text(t.objective??''),periods:t.periods,due:text(t.due??'',10),term:text(t.term??'',80)};
 });
}
function progressData(p,validTopics){
 if(!p)return {completed:[],partial:{},note:'',updatedAt:null};
 const ids=new Set(validTopics.map(t=>t.id)),done=p.completed??[],partial=p.partial??{};
 if(!Array.isArray(done)||new Set(done).size!==done.length||done.some(k=>!ids.has(k))||!partial||typeof partial!=='object'||Array.isArray(partial)||Object.entries(partial).some(([k,n])=>!ids.has(k)||done.includes(k)||!Number.isInteger(n)||n<0||n>100))fail('Invalid stored teaching progress');
 return {completed:done,partial,note:text(p.note??''),updatedAt:version(p.updatedAt)};
}
function rowData(row,keys){
 const d=row.data();
 return {id:row.id,...fields(d,keys),updatedAt:version(d.updatedAt),createdAt:version(d.createdAt)};
}
async function teacherSyllabusAction(scope,b){
 const action=b.memberAction;
 if(!['teacherSyllabusList','teacherSyllabusDetail'].includes(action)&&!writes.has(action))fail('Unsupported teacher curriculum action',403);
 if(['staffId','teacherId','userId','uid','classId','subjectId','sourceYearId','approve'].some(k=>Object.hasOwn(b,k)))fail('Curriculum target is determined by the verified assignment',400);
 if(b.yearId!==undefined&&!id(b.yearId))fail('Invalid academic year',400);
 return scope.runTransaction(async(tx,school,actor)=>{
  if(actor?.uid!==scope.uid||actor.role!=='teacher'||!staffId(actor.staffId))fail('Verified teacher required',403);
  const year=await activeYear(tx,school,b.yearId);
  if(action==='teacherSyllabusList'){
   const docs=await bounded(tx,school.collection('teacher_assignments').where('staffId','==',actor.staffId),150);
   const items=[];
   for(const doc of docs){
    if(doc.data()?.active!==true)continue;
    let a;
    try{a=await assigned(tx,school,actor,doc.id);}catch(e){if(e instanceof TenantAccessError&&e.status===403)continue;throw e;}
    const ref=planRef(school,a,year),p=(await tx.get(ref)).data();
    if(!p||p.published!==true)continue;
    checkPlan(p,a,year);
    const ts=topics(p),progress=progressData((await tx.get(ref.collection('progress').doc('current'))).data(),ts);
    const total=ts.reduce((n,t)=>n+t.periods,0);
    const completed=ts.reduce((n,t)=>n+t.periods*(progress.completed.includes(t.id)?1:(progress.partial[t.id]??0)/100),0);
    items.push({...a,book:text(p.book??'',200),topicCount:ts.length,completion:total?completed/total:0});
   }
   items.sort((a,b)=>a.className.localeCompare(b.className)||a.subject.localeCompare(b.subject));
   return {staffId:actor.staffId,year,items};
  }
  if(!b.yearId)fail('A current academic year is required',400);
  const a=await assigned(tx,school,actor,b.assignmentId),ref=planRef(school,a,year),p=(await tx.get(ref)).data();
  checkPlan(p,a,year);
  if(action==='teacherSyllabusDetail'){
   const ts=topics(p);
   const [progress,lessons,daily,revisions,history]=await Promise.all([
    tx.get(ref.collection('progress').doc('current')),
    bounded(tx,ref.collection('lessons'),1000),
    bounded(tx,ref.collection('daily_lesson_plans'),1000),
    bounded(tx,ref.collection('revisions'),100),
    tx.get(ref.collection('progress_history').orderBy('createdAt','desc').limit(50))
   ]);
   return {staffId:actor.staffId,year,assignment:a,plan:{...a,yearId:year.id,published:true,book:text(p.book??'',200),topics:ts,updatedAt:version(p.updatedAt)},
    progress:progressData(progress.data(),ts),
    lessons:lessons.map(r=>rowData(r,['date','topicId','topic','periods','notes','createdBy'])),
    dailyLessons:daily.map(r=>({...rowData(r,['date','topicId','topic','objective','activities','homework','periods','status','createdBy']),canFinish:r.data().status==='planned'&&r.data().createdBy===scope.uid})),
    revisions:revisions.map(r=>rowData(r,['reason','status','proposedBy','decidedBy'])),
    progressHistory:history.docs.map(r=>({...rowData(r,['createdBy']),completedCount:Array.isArray(r.data().after?.completed)?r.data().after.completed.length:0}))};
  }
  if(!id(b.itemId))fail('Invalid operation reference',400);
  if(action==='academicFinishDailyLesson'){
   const row=(await tx.get(ref.collection('daily_lesson_plans').doc(b.itemId))).data();
   if(!row||row.createdBy!==scope.uid)fail('Only the teacher who planned this lesson can finish it',403);
  }
  // Delegate only the allowlisted operation, using the SAME verified transaction.
  // Never allow the client to override the class, subject, school or actor.
  const scoped={uid:scope.uid,schoolId:scope.schoolId,runTransaction:operation=>operation(tx,school)};
  return academicAction(scoped,{action,yearId:year.id,classId:a.classId,subjectId:a.subjectId,
   itemId:b.itemId,value:b.value,expectedUpdatedAt:b.expectedUpdatedAt,completed:b.completed,notes:b.notes});
 });
}
module.exports={teacherSyllabusAction};
