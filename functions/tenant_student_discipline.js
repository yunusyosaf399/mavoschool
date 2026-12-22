'use strict';
// Ported from the original school-admin module. Owner identity and data paths
// are provided by the verified tenant transaction, never legacy constants.
const {safeId,fail}=require('./tenant_student_store');
const {enrollmentStatus}=require('./tenant_student_status');

const root='student_discipline_cases';
const categories=['conduct','bullying','attendance','safety','property','academic_integrity','other'];
const eventTypes=['observation','student_response','guardian_contact','parent_meeting','warning','corrective_action','follow_up','review_evidence'];
const outcomes=['unsubstantiated','resolved','dismissal_approved'];
const today=()=>new Date(Date.now()+5*3600000).toISOString().slice(0,10);
function text(v,label,max=1000){if(typeof v!=='string'||!v.trim()||v.trim().length>max)fail(400,'Enter '+label+' (1–'+max+' characters).');return v.trim();}
function auth(uid,u){if(u?.uid!==uid||u.role!=='owner')fail(403,'Confidential discipline records require owner or principal access.');}
function owner(db,uid){if(uid!==db.ownerUid)fail(403,'Only the owner may approve or revoke a dismissal decision.');}
function date(v,{future=false}={}){if(typeof v!=='string'||!/^\d{4}-\d{2}-\d{2}$/.test(v)||!Number.isFinite(Date.parse(v))||new Date(v).toISOString().slice(0,10)!==v||v<'1900-01-01'||(!future&&v>today()))fail(400,'Enter a valid school date.');return v;}
const summary=c=>({id:c.id,studentId:c.studentId,studentName:c.studentName,admissionNo:c.admissionNo,classId:c.classId,category:c.category,incidentDate:c.incidentDate,state:c.state,createdDate:c.createdDate,revision:c.revision});
const disciplineActions=['disciplineList','disciplineGet','disciplineCreate','disciplineAddEvent','disciplineDecide','disciplineRevokeDismissal','disciplineDismissalOptions'];
// A decision is tied to the current enrollment and may only be used once.
async function requireDismissalDecision(db,tx,studentId,d,decisionId){
 if(!safeId(decisionId))fail(409,'An owner-approved discipline case is required. Start dismissal from Discipline management.');
 const row=await db.get(root+'/'+decisionId,tx),c=row?.data;
 if(!c||c.studentId!==studentId||c.state!=='dismissal_approved'||c.decidedBy!==db.ownerUid||c.consumedBy||
    c.enrollmentChangeId!==(d.lastStatusChangeId??'')||c.enrollmentHistoryId!==(d.lastEnrollmentHistoryId??'')||c.classId!==d.classId||
    c.enrollmentStatus!==enrollmentStatus(d))fail(409,'Dismissal approval is missing, revoked, already used or belongs to a previous enrollment.');
 return row;
}
async function disciplineAction(db,uid,b){
 if(b.action==='disciplineList'){
  auth(uid,db.account);
  if(b.studentId!=null){
   if(!safeId(b.studentId))fail(400,'Invalid student.');
   const rows=await db.queryAll(root,'studentId',b.studentId,undefined,200);
   return {rows:rows.map(r=>summary(r.data)),cursor:''};
  }
  if(typeof (b.cursor??'')!=='string'||(b.cursor??'').length>5000)fail(400,'Invalid cursor.');
  const page=await db.list(root,{size:50,cursor:b.cursor||''});
  return {rows:page.rows.map(r=>summary(r.data)),cursor:page.cursor};
 }
 if(b.action==='disciplineDismissalOptions'){
  auth(uid,db.account);owner(db,uid);
  if(!safeId(b.studentId))fail(400,'Invalid student.');
  const student=await db.get('students/'+b.studentId);
  if(!student||student.data.status==='draft')fail(409,'Student record not available.');
  const d=student.data;
  const rows=await db.queryAll(root,'studentId',b.studentId,undefined,200);
  return {rows:rows.map(r=>r.data).filter(c=>c.state==='dismissal_approved'&&c.decidedBy===db.ownerUid&&!c.consumedBy&&c.enrollmentChangeId===(d.lastStatusChangeId??'')&&c.enrollmentHistoryId===(d.lastEnrollmentHistoryId??'')&&c.classId===d.classId&&c.enrollmentStatus===enrollmentStatus(d)).map(summary)};
 }
 if(!safeId(b.id))fail(400,'Invalid case reference.');
 return db.transaction(async tx=>{
  const account=db.account;auth(uid,account);
  const path=root+'/'+b.id,row=await db.get(path,tx),c=row?.data;
  if(b.action==='disciplineCreate'){
   if(!safeId(b.studentId)||!categories.includes(b.category))fail(400,'Choose a student and incident category.');
   const incidentDate=date(b.incidentDate),report=text(b.report,'a factual incident report',2000),source=text(b.source,'the reporting source');
   if(c){
    if(c.studentId!==b.studentId||c.createdBy!==uid||c.category!==b.category||c.incidentDate!==incidentDate||c.report!==report||c.source!==source)fail(409,'Case reference already used.');
    return {writes:[],result:{case:c}};
   }
   const student=await db.get('students/'+b.studentId,tx),d=student?.data;
   if(!d||d.status==='draft'||!safeId(d.classId))fail(409,'Choose an admitted student with a class.');
   const value={id:b.id,studentId:b.studentId,studentName:d.fullName||'',admissionNo:d.admissionNo||b.studentId,classId:d.classId,
    enrollmentChangeId:d.lastStatusChangeId??'',enrollmentHistoryId:d.lastEnrollmentHistoryId??'',enrollmentStatus:enrollmentStatus(d),
    category:b.category,incidentDate,report,source,state:'open',events:[],revision:0,createdBy:uid,createdDate:today()};
   return {writes:[db.write(path,value,null,null,['createdAt'])],result:{case:value}};
  }
  if(!c)fail(404,'Discipline case not found.');
  if(b.action==='disciplineGet')return {writes:[],result:{case:c}};
  if(b.revision!==c.revision)fail(409,'Case changed. Refresh before recording another decision.');
  if(b.action==='disciplineAddEvent'){
   if(c.state!=='open')fail(409,'This case is closed. Open a separate follow-up case if needed.');
   if(!eventTypes.includes(b.type)||!safeId(b.eventId)||!Array.isArray(c.events)||c.events.length>=60)fail(400,'Invalid event or case history limit reached.');
   if(c.events.some(e=>e.id===b.eventId))fail(409,'Event already recorded. Refresh.');
   const note=text(b.note,'a factual note or supporting reference',2000),eventDate=date(b.date);
   if(eventDate<c.incidentDate)fail(400,'Event cannot precede the incident.');
   const event={id:b.eventId,type:b.type,date:eventDate,note,by:uid,recordedDate:today()};
   if(b.followUpDate){event.followUpDate=date(b.followUpDate,{future:true});if(event.followUpDate<eventDate)fail(400,'Follow-up date precedes the event.');}
   const patch={events:[...c.events,event],revision:c.revision+1};
   return {writes:[db.write(path,patch,row.version,Object.keys(patch),['updatedAt'])],result:{case:{...c,...patch}}};
  }
  if(b.action==='disciplineRevokeDismissal'){
   owner(db,uid);
   if(c.state!=='dismissal_approved'||c.consumedBy||b.confirmed!==true)fail(409,'Only an unused dismissal approval can be revoked.');
   const patch={state:'dismissal_revoked',revocationNote:text(b.note,'revocation reason'),revokedBy:uid,revokedDate:today(),revision:c.revision+1};
   return {writes:[db.write(path,patch,row.version,Object.keys(patch),['revokedAt'])],result:{case:{...c,...patch}}};
  }
  if(b.action!=='disciplineDecide'||!outcomes.includes(b.outcome)||b.confirmed!==true)fail(400,'Confirm a valid case outcome.');
  if(c.state!=='open')fail(409,'This case already has a decision.');
  const note=text(b.note,'the decision and supporting rationale',2000);
  if(b.outcome==='dismissal_approved'){
   owner(db,uid);
   const student=await db.get('students/'+c.studentId,tx),d=student?.data;
   if(!d||enrollmentStatus(d)!=='active'||d.active===false||c.enrollmentStatus!=='active'||c.enrollmentChangeId!==(d.lastStatusChangeId??'')||c.enrollmentHistoryId!==(d.lastEnrollmentHistoryId??'')||c.classId!==d.classId)fail(409,'The student enrollment changed. Review a new case.');
   for(const t of ['student_response','review_evidence'])if(!c.events.some(e=>e.type===t))fail(409,'Record reviewed evidence and the student response or documented opportunity to respond.');
   if(!c.events.some(e=>['guardian_contact','parent_meeting'].includes(e.type)))fail(409,'Record guardian notice or a parent meeting before dismissal review.');
   if(!c.events.some(e=>['warning','corrective_action'].includes(e.type)))fail(409,'Record the corrective measures considered or taken before dismissal review.');
  }
  const patch={state:b.outcome,decisionNote:note,decidedBy:uid,decisionDate:today(),revision:c.revision+1};
  return {writes:[db.write(path,patch,row.version,Object.keys(patch),['decidedAt'])],result:{case:{...c,...patch}}};
 },{retryAborted:true});
}

module.exports={disciplineActions,disciplineAction,requireDismissalDecision};
