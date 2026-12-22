'use strict';
const {makeStore,safeId,fail}=require('./tenant_student_store');
const {enrollmentStatus}=require('./tenant_student_status');
const {balances,requireZero}=require('./tenant_student_exit');
const {requireLibraryClearance}=require('./tenant_exit_library');
const {Timestamp}=require('firebase-admin/firestore');
const actions=['leavingCertificateHistory','leavingCertificateIssue'];
const fields=['session','admissionNo','class','issued','roll','name','parent','gender','id','dob','dobWords','birthplace','nationality','religion','admitted','firstClass','lastClass','section','bodyRoll','bodySession','leaving','lastResult','promoted','conduct','attendance','reason','dues','library','remarks'];
const validDay=v=>typeof v==='string'&&/^\d{4}-\d{2}-\d{2}$/.test(v)&&Number.isFinite(Date.parse(v))&&new Date(v).toISOString().slice(0,10)===v;
const day=()=>new Date(Date.now()+5*3600000).toISOString().slice(0,10);
const clean=(v,max=200)=>typeof v==='string'?v.trim().slice(0,max):'';
function valuesFrom(input){
 if(!input||typeof input!=='object'||Array.isArray(input))fail(400,'Enter certificate details.');
 const values={};
 for(const k of fields){const v=input[k]??'';if(typeof v!=='string'||v.length>200||/[\r\n\x00-\x1f]/.test(v))fail(400,'Invalid certificate field: '+k);values[k]=v.trim();}
 for(const k of ['dob','admitted','issued','leaving'])if(values[k]&&!validDay(values[k]))fail(400,'Invalid certificate date.');
 if(!values.name||!values.admissionNo||!values.reason||!validDay(values.leaving)||!validDay(values.issued)||values.leaving>values.issued||(values.admitted&&values.admitted>values.leaving))fail(400,'Enter verified identity, dates and reason.');
 values.bodyRoll=values.roll;values.bodySession=values.session;
 return values;
}
function publicRecord(d){return {sequence:d.sequence,values:d.values,branding:d.branding,studentId:d.studentId,leavingDate:d.leavingDate};}
async function certificateAction(scope,b){
 if(!actions.includes(b.action)||!safeId(b.id))fail(400,'Invalid certificate request.');
 return scope.runTransaction(async(tx,school)=>{
  const db=makeStore(scope,tx,school),student=await db.get('students/'+b.id),d=student?.data;
  if(!d||d.status==='draft')fail(409,'A verified saved student record is required.');
  if(b.action==='leavingCertificateHistory'){
   const rows=await db.queryAll('school_leaving_certificates','studentId',b.id,tx,100);
   return {rows:rows.map(r=>publicRecord(r.data)).sort((a,b)=>b.sequence-a.sequence)};
  }
  const v=valuesFrom(b.values),recordId=b.id+'_'+v.leaving;
  if(!safeId(recordId))fail(400,'Invalid departure record.');
  const record=school.collection('school_leaving_certificates').doc(recordId);
  const old=(await tx.get(record)).data();
  if(old){if(old.studentId!==b.id||old.leavingDate!==v.leaving)fail(409,'Certificate record is inconsistent.');return {record:publicRecord(old)};}
  const c=(await db.get('student_exit_clearances/'+b.id))?.data;
  if(!c||c.state!=='approved'||c.studentId!==b.id||c.approvedStatusChangeId!==(d.lastStatusChangeId??'')||c.target!==enrollmentStatus(d)||!['graduated','withdrawn','dismissed'].includes(c.target)||d.active!==false||c.effectiveDate!==v.leaving||['accounts','library','property','academic'].some(k=>c.checks?.[k]?.cleared!==true))fail(409,'Complete approved exit clearance before issuing a new certificate.');
  if(v.name!==d.fullName||v.admissionNo!==d.admissionNo||v.issued!==day()||v.dues!=='Cleared'||v.library!=='Cleared')fail(409,'Use verified student identity, current issue date and clearance values.');
  requireZero(await balances(db,tx,b.id));await requireLibraryClearance(db,tx,b.id);
  const control=school.collection('school_leaving_certificate_control').doc('sequence');
  const [counter,registered]=await Promise.all([tx.get(control),tx.get(school)]);
  const n=counter.data()?.lastSequence??0,s=registered.data();
  if(!Number.isSafeInteger(n)||n<0||n>=999999999)fail(409,'Certificate sequence is invalid.');
  const branding={name:clean(s?.name),address:clean(s?.address),phones:clean(s?.phone),email:clean(s?.email)};
  if(!branding.name)fail(409,'Complete registered school identity before issuing.');
  const sequence=n+1,num=String(sequence).padStart(6,'0');
  v.certificateNo='SLC-'+v.issued.slice(0,4)+'-'+num;v.serialNo='MVS-SLC-'+num;
  const now=Timestamp.now(),data={studentId:b.id,leavingDate:v.leaving,sequence,values:v,branding,issuedBy:scope.uid,issuedAt:now,exitClearanceId:c.operationId};
  tx.set(control,{lastSequence:sequence,lastId:recordId,updatedAt:now});tx.create(record,data);
  return {record:publicRecord(data)};
 });
}
module.exports={certificateActions:actions,certificateAction};
