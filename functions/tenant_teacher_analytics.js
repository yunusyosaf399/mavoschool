'use strict';
const {TenantAccessError}=require('./tenant_authorization');
const fail=(m,s=400)=>{throw new TenantAccessError(m,s);};
const id=x=>typeof x==='string'&&/^[A-Za-z0-9_-]{1,250}$/.test(x);
const date=x=>typeof x==='string'&&/^\d{4}-\d{2}-\d{2}$/.test(x)&&Number.isFinite(Date.parse(x))&&new Date(x).toISOString().slice(0,10)===x;
async function teacherAnalyticsAction(scope,b){
 if(b.memberAction!=='teacherAnalyticsRead'||['staffId','uid','classId','subjectId','examId'].some(k=>Object.hasOwn(b,k)))fail('Analytics identity is determined by the verified teacher',403);
 const {fromDay,toDay}=b;
 if((fromDay!==undefined||toDay!==undefined)&&(!date(fromDay)||!date(toDay)||fromDay>toDay||Date.parse(toDay)-Date.parse(fromDay)>366*86400000))fail('Invalid analytics period');
 return scope.runTransaction(async(tx,school,actor)=>{
  if(actor?.uid!==scope.uid||actor.role!=='teacher'||!id(actor.staffId))fail('Verified teacher required',403);
  const papers=(await tx.get(school.collection('examinations').where('staffId','==',actor.staffId).limit(501))).docs;
  if(papers.length>500)fail('Too many examination records for this report. Ask support for a paginated report.',409);
  const cache=new Map();
  async function get(ref){
   if(!cache.has(ref.path))cache.set(ref.path,(await tx.get(ref)).data());
   return cache.get(ref.path);
  }
  let released=0,submitted=0,skipped=0,marks=0,sum=0,readMarks=0;
  const groups=new Map();
  for(const doc of papers){
   const p=doc.data();
   if(p.staffId!==actor.staffId)fail('Examination identity mismatch',409);
   if(p.active!==true||!['released','submitted'].includes(p.resultStatus))continue;
   if(!date(p.examDate))fail('Invalid examination date',409);
   if(fromDay!==undefined&&(p.examDate<fromDay||p.examDate>toDay))continue;
   let a;
   if(id(p.assignmentId)&&id(p.classId)&&id(p.subjectId)){
    a=await get(school.collection('teacher_assignments').doc(p.assignmentId));
   }
   if(a?.active!==true||a.staffId!==actor.staffId||a.classId!==p.classId||a.subjectId!==p.subjectId){skipped++;continue;}
   const cls=school.collection('classes').doc(p.classId);
   const c=await get(cls),s=await get(cls.collection('subjects').doc(p.subjectId));
   if(c?.active!==true||s?.active!==true){skipped++;continue;}
   if(p.resultStatus==='submitted'){submitted++;continue;}
   if(typeof p.maxMarks!=='number'||!Number.isFinite(p.maxMarks)||p.maxMarks<=0||p.maxMarks>1000)fail('Invalid examination maximum',409);
   if(!Array.isArray(p.expectedStudentIds)||p.expectedStudentIds.length>1000||!p.expectedStudentIds.every(id)||new Set(p.expectedStudentIds).size!==p.expectedStudentIds.length)fail('Invalid examination roster',409);
   const expected=new Set(p.expectedStudentIds);
   const remaining=Math.min(1000,10000-readMarks);
   const records=(await tx.get(school.collection('examinations').doc(doc.id).collection('marks').limit(remaining+1))).docs;
   if(records.length>remaining)fail('Analytics exceeds safe mark read limit. Select a smaller period.',409);
   readMarks+=records.length;
   if(records.length!==expected.size)fail('Released marks are incomplete',409);
   const key=p.classId+'/'+p.subjectId;
   const name=String(p.className??c.name??p.classId)+' • '+String(p.subject??s.name??p.subjectId);
   if(!groups.has(key))groups.set(key,{name,papers:0,marks:0,sum:0});
   const group=groups.get(key);
   released++;group.papers++;
   for(const r of records){
    const m=r.data();
    if(!expected.has(r.id)||m.examId!==doc.id||m.studentId!==r.id||m.classId!==p.classId||typeof m.score!=='number'||!Number.isFinite(m.score)||m.score<0||m.score>p.maxMarks)fail('Invalid released mark',409);
    const n=100*m.score/p.maxMarks;sum+=n;marks++;group.sum+=n;group.marks++;
   }
  }
  return {released,submitted,skipped,average:marks?sum/marks:null,truncated:false,rows:[...groups.values()].map(g=>({name:g.name,papers:g.papers,marks:g.marks,average:g.marks?g.sum/g.marks:null})).sort((a,b)=>a.name.localeCompare(b.name))};
 });
}
module.exports={teacherAnalyticsAction};
