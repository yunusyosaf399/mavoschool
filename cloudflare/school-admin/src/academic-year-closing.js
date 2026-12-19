import {OWNER,active,fail,safeId} from './policy.js';
export const yearClosingActions=['academicYearClosingPreview','academicYearClosingFinalize'];
export const yearKey=v=>String(v??'').trim().replaceAll('–','-').replace(/\s+/g,'');
export const studentYear=d=>yearKey(d?.details?.academic?.academicYear);
const pkDay=()=>new Date(Date.now()+5*3600000).toISOString().slice(0,10);
const validYear=v=>{const m=/^(\d{4})-(\d{4})$/.exec(v);return !!m&&Number(m[2])===Number(m[1])+1;};
const validDay=v=>typeof v==='string'&&/^\d{4}-\d{2}-\d{2}$/.test(v)&&Number.isFinite(Date.parse(v))&&new Date(v).toISOString().slice(0,10)===v;
const ids=v=>Array.isArray(v)&&v.every(safeId)?new Set(v):new Set();
const covers=(a,b)=>[...b].every(x=>a.has(x));
export function finalCycleReady(c){
 const papers=ids(c?.paperIds),released=ids(c?.releasedPaperIds),planned=ids(c?.plannedClassIds),scheduled=ids(c?.classIds);
 return c?.status==='closed'&&c.category==='Final Term'&&papers.size>0&&planned.size>0&&papers.size===released.size&&covers(released,papers)&&covers(scheduled,planned);
}
export async function sourceSession(db,tx,id){
 if(!safeId(id))fail(400,'Select a closing academic session.');
 const row=await db.get('academic_years/'+id,tx),d=row?.data,key=yearKey(d?.title);
 if(!d||d.status!=='active'||!validYear(key)||!validDay(d.start)||!validDay(d.end)||d.start>=d.end)fail(409,'Select the active academic session with valid dates.');
 if(pkDay()<=d.end)fail(409,'Academic session has not ended in Pakistan time.');
 const year=Number(key.slice(0,4));
 const cycle=(await db.get('exam_term_cycles/'+year+'_final',tx))?.data;
 if(!finalCycleReady(cycle)||cycle.academicYear!==year)fail(409,'Close the Final Term after releasing every planned paper result.');
 return {row,key,year,cycle};
}
export async function targetSession(db,tx,source,id){
 if(!safeId(id)||source.row.path==='academic_years/'+id)fail(400,'Choose a different next academic session.');
 const row=await db.get('academic_years/'+id,tx),d=row?.data,key=yearKey(d?.title);
 if(!d||d.status!=='planning'||!validYear(key)||Number(key.slice(0,4))!==source.year+1||!validDay(d.start)||!validDay(d.end)||d.start<=source.row.data.end||d.start>=d.end)fail(409,'Create the following academic session in Planning status with non-overlapping dates.');
 return {row,key};
}
export async function verifyClosingStudent(db,tx,source,studentId,d,papers){
 if(d.active===false||d.status==='draft'||studentYear(d)!==source.key)fail(409,'Student is not active in the closing session. Review their recorded academic year.');
 if(!ids(source.cycle.plannedClassIds).has(d.classId))fail(409,'Student class is missing from the closed Final Term.');
 const rows=papers??await db.promotionQuery('examinations',tx,{field:'classId',value:d.classId});
 const finalIds=ids(source.cycle.paperIds);
 const relevant=rows.filter(r=>finalIds.has(r.path.split('/').at(-1))&&r.data.classId===d.classId);
 if(!relevant.length||relevant.some(r=>r.data.resultStatus!=='released'||!ids(r.data.expectedStudentIds).has(studentId)||!ids(r.data.markedStudentIds).has(studentId)))fail(409,'Final results are incomplete for this student. Review the released paper roster and marks.');
}
export async function yearClosingAction(db,uid,b){
 if(uid!==OWNER)fail(403,'Only the owner can close an academic year.');
 return db.transaction(async tx=>{
  const account=active(uid,(await db.get('users/'+uid,tx))?.data);
  if(account.role!=='owner')fail(403,'Owner access required.');
  if(!safeId(b.sourceYearId)||!safeId(b.targetYearId)||b.sourceYearId===b.targetYearId)fail(400,'Select two academic sessions.');
  const path='academic_years/'+b.sourceYearId+'/year_closing/current';
  const previous=await db.get(path,tx);
  if(previous){
   if(previous.data.targetYearId!==b.targetYearId)fail(409,'Academic year was already closed into a different session.');
   return {writes:[],result:{...previous.data,closed:true,ready:false}};
  }
  const source=await sourceSession(db,tx,b.sourceYearId),target=await targetSession(db,tx,source,b.targetYearId);
  const years=await db.promotionQuery('academic_years',tx,{limit:100});
  if(years.some(r=>r.path!==source.row.path&&r.data.status==='active'))fail(409,'Resolve multiple active academic sessions before closing.');
  const cycles=await db.promotionQuery('exam_term_cycles',tx,{field:'academicYear',value:source.year,limit:30});
  const drafts=await db.promotionQuery('exam_term_drafts',tx,{field:'academicYear',value:source.year,limit:100});
  const students=await db.promotionQuery('students',tx,{limit:2000});
  const pending=[],unknown=[];
  let moved=0,exited=0;
  for(const r of students){
   const d=r.data,k=studentYear(d);
   if(d.status==='draft')continue;
   if(d.active===false){if(k===source.key)exited++;continue;}
   if(k===target.key){moved++;continue;}
   const item={id:r.path.split('/').at(-1),name:String(d.fullName??''),classId:String(d.classId??''),academicYear:k};
   (k===source.key?pending:unknown).push(item);
  }
  const openCycles=cycles.filter(r=>r.data.status!=='closed').length;
  const ready=!pending.length&&!unknown.length&&!openCycles&&!drafts.length;
  const summary={sourceYearId:b.sourceYearId,targetYearId:b.targetYearId,sourceYear:source.key,targetYear:target.key,moved,exited,pendingCount:pending.length,unknownCount:unknown.length,openCycles,draftCount:drafts.length};
  if(b.action==='academicYearClosingPreview')return {writes:[],result:{...summary,ready,closed:false,pending:pending.slice(0,100),unknown:unknown.slice(0,100)}};
  if(b.confirm!==true||!ready)fail(409,'All active students must be placed in the next year, all terms closed and drafts resolved before finalizing.');
  const control=await db.get('academic_year_control/current',tx),revision=control?.data.revision??0;
  if(!Number.isSafeInteger(revision)||revision<0)fail(409,'Academic calendar revision is invalid.');
  const record={...summary,closedBy:uid,closedDate:pkDay()};
  return {writes:[
   db.write(source.row.path,{status:'archived'},source.row.version,['status'],['updatedAt']),
   db.write(target.row.path,{status:'active'},target.row.version,['status'],['updatedAt']),
   db.write('academic_year_control/current',{revision:revision+1,yearId:b.targetYearId},control?.version,undefined,['updatedAt']),
   db.write(path,record,undefined,undefined,['closedAt'])
  ],result:{...record,closed:true,ready:false}};
 });
}
