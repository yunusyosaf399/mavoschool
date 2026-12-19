import {active,fail,safeId} from './policy.js';
import {enrollmentStatus} from './student-status.js';
export const alumniActions=['alumniList','alumniDetail','alumniResults','alumniVerifyCertificate'];
const str=v=>typeof v==='string'?v:'';
const id=r=>r.path.split('/').at(-1);
const isGraduate=d=>!!d&&d.active===false&&enrollmentStatus(d)==='graduated';
const summary=(r,klass)=>({id:id(r),name:str(r.data.fullName),admissionNo:str(r.data.admissionNo)||id(r),rollNo:str(r.data.rollNo),classId:str(r.data.classId),className:[klass?.name,klass?.section].filter(Boolean).join(' – ')||str(r.data.classId),academicYear:str(r.data.details?.academic?.academicYear),graduationDate:str(r.data.enrollmentStatusDate)});
const byDate=(a,b)=>str(b.date).localeCompare(str(a.date));
export function alumniCertificates(dmcs,leaving,studentId){
 const cards=[];
 for(const {data:d} of dmcs){
  if(d.studentId!==studentId||!str(d.serial))continue;
  cards.push({type:'DMC',serial:d.serial,reference:d.serial,name:str(d.studentName),date:str(d.issueDate),className:str(d.className),academicYear:str(d.academicYear),grade:str(d.grade),percentage:typeof d.percentage==='number'&&Number.isFinite(d.percentage)?d.percentage:null});
 }
 for(const {data:d} of leaving){
  const v=d.values||{},n=d.sequence,date=str(v.issued);
  if(d.studentId!==studentId||!Number.isSafeInteger(n)||n<1||!/^\d{4}-\d{2}-\d{2}$/.test(date)||!Number.isFinite(Date.parse(date))||new Date(date).toISOString().slice(0,10)!==date)continue;
  const seq=String(n).padStart(6,'0');
  cards.push({type:'School leaving certificate',serial:'SHS-SLC-'+seq,reference:'SLC-'+date.slice(0,4)+'-'+seq,name:str(v.name),date,className:str(v.lastClass)||str(v.class),academicYear:str(v.session)});
 }
 return cards.sort(byDate);
}
async function certificates(db,tx,studentId){
 const dmc=await db.queryAll('dmc_cards','studentId',studentId,tx,300);
 const leaving=await db.queryAll('school_leaving_certificates','studentId',studentId,tx,100);
 return alumniCertificates(dmc,leaving,studentId);
}
export async function alumniAction(db,uid,b){
 return db.transaction(async tx=>{
  const user=active(uid,(await db.get('users/'+uid,tx))?.data);
  if(!['owner','principal'].includes(user.role))fail(403,'Alumni records are restricted to the owner and principal.');
  if(b.action==='alumniList'){
   const rows=(await db.queryAll('students','enrollmentStatus','graduated',tx,2000)).filter(r=>isGraduate(r.data));
   const paths=[...new Set(rows.map(r=>r.data.classId).filter(safeId))].map(x=>'classes/'+x);
   const classes=await db.batchGet(paths,tx);
   const alumni=rows.map(r=>summary(r,classes.get('classes/'+r.data.classId)?.data)).sort((a,b)=>b.graduationDate.localeCompare(a.graduationDate)||a.name.localeCompare(b.name));
   return {writes:[],result:{rows:alumni}};
  }
  if(!safeId(b.studentId))fail(400,'Choose an alumnus.');
  const student=await db.get('students/'+b.studentId,tx);
  if(!isGraduate(student?.data))fail(404,'No current graduated student matches this record.');
  const d=student.data;
  if(b.action==='alumniDetail'){
   const klass=safeId(d.classId)?(await db.get('classes/'+d.classId,tx))?.data:null;
   const history=await db.queryAll('student_enrollment_history','studentId',b.studentId,tx,300);
   const clearance=await db.get('student_exit_clearances/'+b.studentId,tx);
   const c=clearance?.data;
   const verified=c?.state==='approved'&&c.target==='graduated'&&!!d.lastStatusChangeId&&c.approvedStatusChangeId===d.lastStatusChangeId;
   return {writes:[],result:{student:summary(student,klass),clearanceVerified:verified,clearanceReference:verified?str(c.operationId):'',history:history.map(({data:h})=>({fromClass:str(h.fromClassName)||str(h.fromClassId),toClass:str(h.toClassName)||str(h.toClassId),previousYear:str(h.previousAcademic?.academicYear),year:str(h.academicYear),term:str(h.term),date:str(h.closedAt),decision:str(h.decision)||'promotion'})).sort(byDate),certificates:await certificates(db,tx,b.studentId)}};
  }
  if(b.action==='alumniVerifyCertificate'){
   const reference=str(b.reference).trim().toUpperCase();
   if(!reference||reference.length>500)fail(400,'Enter the printed certificate serial or reference.');
   const matches=(await certificates(db,tx,b.studentId)).filter(c=>[c.serial,c.reference].some(v=>v.toUpperCase()===reference));
   if(matches.length>1)fail(409,'Duplicate certificate reference. Contact the administrator.');
   return {writes:[],result:{verified:matches.length===1,certificate:matches[0]??null}};
  }
  if(b.action==='alumniResults'){
   const rows=await db.promotionQuery('marks',tx,{group:true,field:'studentId',value:b.studentId,limit:4000});
   const marks=rows.filter(r=>{const p=r.path.split('/');return p.length===4&&p[0]==='examinations'&&p[2]==='marks'&&p[3]===b.studentId&&r.data.studentId===b.studentId;});
   const parents=await db.batchGet(marks.map(r=>r.path.split('/').slice(0,2).join('/')),tx);
   const results=[];
   for(const mark of marks){
    const paper=parents.get(mark.path.split('/').slice(0,2).join('/'))?.data;
    if(!paper||paper.resultStatus!=='released'||paper.classId!==mark.data.classId)continue;
    results.push({subject:str(paper.subject),title:str(paper.sessionTitle)||str(paper.title),className:str(paper.className)||str(paper.classId),date:str(paper.examDate),score:typeof mark.data.score==='number'?mark.data.score:null,maxMarks:typeof paper.maxMarks==='number'?paper.maxMarks:null,status:str(mark.data.status)});
   }
   return {writes:[],result:{rows:results.sort(byDate)}};
  }
  fail(400,'Unsupported alumni operation.');
 });
}
