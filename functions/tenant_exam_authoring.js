'use strict';
const {TenantAccessError}=require('./tenant_authorization');
const {Timestamp}=require('firebase-admin/firestore');
const {createHash}=require('node:crypto');
const fail=(m,s=400)=>{throw new TenantAccessError(m,s);};
const id=x=>typeof x==='string'&&/^[A-Za-z0-9_-]{1,250}$/.test(x);
const text=(x,n,required=false)=>{if(typeof x!=='string'||x.length>n||required&&!x.trim())fail('Invalid question paper text');return x.trim();};
const types=['MCQ','Fill in the blanks','True / false','Short question','Long question','Matching','Mathematics','Numerical','Comprehension','Translation','Diagram-based','Custom'];
const languages=['English','Urdu','Arabic','Bilingual'];
const actions=['examAuthorLoad','examAuthorSave','examAuthorAdd'];
function draft(raw){
 if(typeof raw!=='string'||Buffer.byteLength(raw)>240000)fail('Saved paper exceeds 240 KB');
 let p;try{p=JSON.parse(raw);}catch(_){fail('Invalid paper draft');}
 if(p?.version!==1||!languages.includes(p.language)||!Array.isArray(p.questions)||p.questions.length>200)fail('Invalid paper draft');
 const questions=p.questions.map(q=>{
  if(!q||!types.includes(q.type)||!Number.isInteger(q.marks)||q.marks<1||q.marks>100||!Array.isArray(q.options)||q.options.length>8)fail('Invalid question');
  const options=q.options.map(v=>text(v,300,true));
  if(q.type==='MCQ'&&(options.length<2||new Set(options).size!==options.length))fail('MCQs require distinct options');
  return {type:q.type,text:text(q.text,1800,true),marks:q.marks,options,answer:text(q.answer??'',1200)};
 });
 return {version:1,title:text(p.title,160),className:text(p.className,100),subject:text(p.subject,100),language:p.language,duration:text(p.duration,100),instructions:text(p.instructions,1800),date:text(p.date??'',30),questions};
}
async function catalog(tx,school,classId,subject){
 if(!id(classId)||typeof subject!=='string'||!subject.trim()||subject.length>100)fail('Invalid class or subject');
 const cls=school.collection('classes').doc(classId),c=(await tx.get(cls)).data();
 if(c?.active!==true)fail('Class is inactive',409);
 const all=(await tx.get(cls.collection('subjects').limit(101))).docs;
 if(all.length>100||!all.some(r=>r.data().active===true&&r.data().name===subject))fail('Subject unavailable',409);
}
async function validateScope(tx,school,kind,scope){
 if(typeof scope!=='string'||scope.length>800)fail('Invalid question paper scope');
 if(kind==='bank'||scope.startsWith('local:')){
  let a;try{a=JSON.parse(kind==='bank'?scope:scope.slice(6));}catch(_){fail('Invalid class/subject scope');}
  if(!Array.isArray(a)||a.length!==(kind==='bank'?2:3))fail('Invalid class/subject scope');
  if(kind==='draft')text(a[0],100,true);
  await catalog(tx,school,a.at(-2),a.at(-1));return;
 }
 if(!id(scope))fail('Invalid examination reference');
 const ref=school.collection('examinations').doc(scope),p=(await tx.get(ref)).data();
 if(p?.kind!=='term'||p.active!==true||p.resultStatus!=='draft'||!Array.isArray(p.markedStudentIds)||p.markedStudentIds.length||typeof p.endAt?.toMillis!=='function'||p.endAt.toMillis()<=Date.now()||!id(p.cycleId))fail('Paper is no longer eligible',409);
 const cycle=(await tx.get(school.collection('exam_term_cycles').doc(p.cycleId))).data();
 if(cycle?.status!=='active'||!cycle.paperIds?.includes(scope)||Object.hasOwn(cycle.excludedDates??{},p.examDate)||(await tx.get(ref.collection('marks').limit(1))).docs.length)fail('Paper is closed, marked or excluded from the schedule',409);
}
async function authorAction(scope,b){
 if(!actions.includes(b.action)||!['draft','bank'].includes(b.kind)||b.action==='examAuthorSave'&&b.kind!=='draft'||b.action==='examAuthorAdd'&&b.kind!=='bank')fail('Invalid authoring action');
 return scope.runTransaction(async(tx,school)=>{
  await validateScope(tx,school,b.kind,b.scope);
  const key=createHash('sha256').update(JSON.stringify([b.kind,b.scope])).digest('hex');
  const ref=school.collection('exam_authoring').doc(scope.uid).collection('records').doc(key),old=(await tx.get(ref)).data();
  if(old&&(old.kind!==b.kind||old.scope!==b.scope||!Number.isSafeInteger(old.revision)||old.revision<1))fail('Invalid saved authoring record',409);
  if(b.action==='examAuthorLoad')return {payload:old?.payload??null,revision:old?.revision??0};
  const parsed=draft(b.payload);let added=0;
  if(b.action==='examAuthorSave'){
   if(b.expected!==(old?.revision??0))fail('Draft changed. Reload before replacing.',409);
  }else{
   const existing=old?draft(old.payload).questions:[],unique=new Map(existing.map(q=>[JSON.stringify(q),q]));
   for(const q of parsed.questions)unique.set(JSON.stringify(q),q);
   if(unique.size>200)fail('Question bank exceeds 200 questions');
   added=unique.size-existing.length;parsed.questions=[...unique.values()];
   if(!added)return {added:0};
  }
  const payload=JSON.stringify(parsed);if(Buffer.byteLength(payload)>240000)fail('Saved paper exceeds 240 KB');
  tx.set(ref,{kind:b.kind,scope:b.scope,payload,revision:(old?.revision??0)+1,updatedAt:Timestamp.now()});
  return {added,revision:(old?.revision??0)+1};
 });
}
module.exports={authorActions:actions,authorAction};
