'use strict';
const {TenantAccessError}=require('./tenant_authorization');
const {Timestamp}=require('firebase-admin/firestore');
const fail=(m,status=409)=>{throw new TenantAccessError(m,status);};
const safeId=v=>typeof v==='string'&&/^[A-Za-z0-9_-]{1,250}$/.test(v);
const yearKey=v=>String(v??'').trim().replaceAll('–','-').replace(/\s+/g,'');
const studentYear=d=>yearKey(d?.details?.academic?.academicYear);
const pkDay=()=>new Date(Date.now()+5*3600000).toISOString().slice(0,10);
const validYear=v=>{const m=/^(\d{4})-(\d{4})$/.exec(v);return !!m&&Number(m[2])===Number(m[1])+1;};
const validDay=v=>typeof v==='string'&&/^\d{4}-\d{2}-\d{2}$/.test(v)&&Number.isFinite(Date.parse(v))&&new Date(v).toISOString().slice(0,10)===v;
const ids=v=>Array.isArray(v)&&v.every(safeId)?new Set(v):new Set();
const covers=(a,b)=>[...b].every(x=>a.has(x));
async function bounded(tx,q,limit){const r=await tx.get(q.limit(limit+1));if(r.docs.length>limit)fail('Too many records for safe academic-year closing. No records changed.');return r.docs;}
function finalCycleReady(c){
 const papers=ids(c?.paperIds),released=ids(c?.releasedPaperIds),planned=ids(c?.plannedClassIds),scheduled=ids(c?.classIds);
 return c?.status==='closed'&&c.category==='Final Term'&&papers.size>0&&planned.size>0&&papers.size===released.size&&covers(released,papers)&&covers(scheduled,planned);
}
async function sourceSession(tx,school,id){
 if(!safeId(id))fail('Select a closing academic session.',400);
 const ref=school.collection('academic_years').doc(id),d=(await tx.get(ref)).data(),key=yearKey(d?.title);
 if(!d||d.status!=='active'||!validYear(key)||!validDay(d.start)||!validDay(d.end)||d.start>=d.end)fail('Select the active academic session with valid dates.');
 if(pkDay()<=d.end)fail('Academic session has not ended in Pakistan time.');
 const year=Number(key.slice(0,4)),cycle=(await tx.get(school.collection('exam_term_cycles').doc(year+'_final'))).data();
 if(!finalCycleReady(cycle)||cycle.academicYear!==year)fail('Close the Final Term after releasing every planned paper result.');
 return {ref,id,d,key,year,cycle};
}
async function targetSession(tx,school,source,id){
 if(!safeId(id)||source.id===id)fail('Choose a different next academic session.',400);
 const ref=school.collection('academic_years').doc(id),d=(await tx.get(ref)).data(),key=yearKey(d?.title);
 if(!d||d.status!=='planning'||!validYear(key)||Number(key.slice(0,4))!==source.year+1||!validDay(d.start)||!validDay(d.end)||d.start<=source.d.end||d.start>=d.end)fail('Create the following academic session in Planning status with non-overlapping dates.');
 return {ref,id,d,key};
}
async function verifyClosingStudent(tx,school,source,studentId,d,papers){
 if(d.active!==true||d.status!=='admitted'||studentYear(d)!==source.key)fail('Student is not active in the closing session. Review their recorded academic year.');
 if(!ids(source.cycle.plannedClassIds).has(d.classId))fail('Student class is missing from the closed Final Term.');
 const rows=papers??await bounded(tx,school.collection('examinations').where('classId','==',d.classId),2000);
 const finalIds=ids(source.cycle.paperIds);
 const relevant=rows.filter(r=>finalIds.has(r.id)&&r.data().classId===d.classId);
 if(!relevant.length||relevant.some(r=>{const p=r.data();return p.resultStatus!=='released'||!ids(p.expectedStudentIds).has(studentId)||!ids(p.markedStudentIds).has(studentId);}))fail('Final results are incomplete for this student. Review the released paper roster and marks.');
}
async function yearClosingAction(scope,b){
 if(!['academicYearClosingPreview','academicYearClosingFinalize'].includes(b.action)||!safeId(b.sourceYearId)||!safeId(b.targetYearId)||b.sourceYearId===b.targetYearId)fail('Select two academic sessions.',400);
 return scope.runTransaction(async(tx,school)=>{
  const col=n=>school.collection(n),record=col('academic_years').doc(b.sourceYearId).collection('year_closing').doc('current');
  const previous=(await tx.get(record)).data();
  if(previous){if(previous.targetYearId!==b.targetYearId)fail('Academic year was already closed into a different session.');return {...previous,closed:true,ready:false};}
  const source=await sourceSession(tx,school,b.sourceYearId),target=await targetSession(tx,school,source,b.targetYearId);
  const [years,cycles,drafts,students]=await Promise.all([bounded(tx,col('academic_years'),100),bounded(tx,col('exam_term_cycles').where('academicYear','==',source.year),30),bounded(tx,col('exam_term_drafts').where('academicYear','==',source.year),100),bounded(tx,col('students'),2000)]);
  if(years.some(r=>r.id!==source.id&&r.data().status==='active'))fail('Resolve multiple active academic sessions before closing.');
  const pending=[],unknown=[];let moved=0,exited=0;
  for(const r of students){const d=r.data(),k=studentYear(d);
   if(d.status==='draft')continue;
   if(d.active===false){if(k===source.key)exited++;continue;}
   if(d.active===true&&k===target.key){moved++;continue;}
   const item={id:r.id,name:String(d.fullName??''),classId:String(d.classId??''),academicYear:k};
   (k===source.key?pending:unknown).push(item);
  }
  const openCycles=cycles.filter(r=>r.data().status!=='closed').length;
  const ready=!pending.length&&!unknown.length&&!openCycles&&!drafts.length;
  const summary={sourceYearId:source.id,targetYearId:target.id,sourceYear:source.key,targetYear:target.key,moved,exited,pendingCount:pending.length,unknownCount:unknown.length,openCycles,draftCount:drafts.length};
  if(b.action==='academicYearClosingPreview')return {...summary,ready,closed:false,pending:pending.slice(0,100),unknown:unknown.slice(0,100)};
  if(b.confirm!==true||!ready)fail('All active students must be placed in the next year, all terms closed and drafts resolved before finalizing.');
  const control=col('academic_year_control').doc('current'),revision=(await tx.get(control)).data()?.revision??0;
  if(!Number.isSafeInteger(revision)||revision<0||revision===Number.MAX_SAFE_INTEGER)fail('Academic calendar revision is invalid.');
  const now=Timestamp.now(),data={...summary,closedBy:scope.uid,closedDate:pkDay()};
  tx.update(source.ref,{status:'archived',updatedAt:now});tx.update(target.ref,{status:'active',updatedAt:now});
  tx.set(control,{revision:revision+1,yearId:target.id,updatedAt:now});tx.create(record,{...data,closedAt:now});
  return {...data,closed:true,ready:false};
 });
}
module.exports={yearClosingAction,sourceSession,targetSession,verifyClosingStudent,finalCycleReady};
