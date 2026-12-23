'use strict';
const {TenantAccessError}=require('./tenant_authorization');
const {Timestamp}=require('firebase-admin/firestore');
const {createHash}=require('node:crypto');
const fail=(status,message)=>{throw new TenantAccessError(message,status);};
const safeId=x=>typeof x==='string'&&/^[A-Za-z0-9_.-]{1,250}$/.test(x)&&x!=='.'&&x!=='..';
const roots=new Set(['grade_policies','grade_class_policies','exam_term_cycles','examinations','attendance_days','classwork','dmc_component_scores','dmc_cards','students','class_rosters','classes','file_registry']);
const map=v=>v&&typeof v==='object'&&!Array.isArray(v);
const stable=v=>Array.isArray(v)?v.map(stable):map(v)?Object.fromEntries(Object.keys(v).sort().map(k=>[k,stable(v[k])])):v;
const equal=(a,b)=>JSON.stringify(stable(a))===JSON.stringify(stable(b));
function store(scope,tx,school){
 const ref=(path,doc)=>{const p=path.split('/');if(!roots.has(p[0])||p.length%2!==(doc?0:1)||p.length>4||!p.every(safeId))fail(403,'Invalid DMC record path');let r=school;for(const [i,s] of p.entries())r=i%2?r.doc(s):r.collection(s);return r;};
 let count=0;const limit=n=>{count+=n;if(count>18000)fail(409,'DMC read limit exceeded. Narrow the activity period.');};
 const db={schoolId:scope.schoolId,school,async schoolSnapshot(){return (await tx.get(school)).data();},async get(path){limit(1);const s=await tx.get(ref(path,true));return s.data()==null?null:{path,data:s.data(),version:true};},
 async queryAll(path,key,value,_tx,cap=2000){const s=await tx.get(ref(path,false).where(key,'==',value).limit(cap+1));limit(s.docs.length);if(s.docs.length>cap)fail(409,'Too many DMC source records');return s.docs.map(d=>({path:path+'/'+d.id,data:d.data(),version:true}));},
 async batchGet(paths){const unique=[...new Set(paths)];limit(unique.length);const out=new Map();for(let i=0;i<unique.length;i+=200){const chunk=unique.slice(i,i+200),refs=chunk.map(p=>ref(p,true));const docs=typeof tx.getAll==='function'?await tx.getAll(...refs):await Promise.all(refs.map(r=>tx.get(r)));docs.forEach((s,j)=>{if(s.data()!=null)out.set(chunk[j],{path:chunk[j],data:s.data(),version:true});});}return out;},
 write(path,data,version,mask,stamps=[]){ref(path,true);return {path,data,version,mask,stamps};},
 async transaction(fn){const {writes,result}=await fn(tx);for(const w of writes){const data={...w.data};for(const k of w.stamps)data[k]=Timestamp.now();const target=ref(w.path,true);if(w.mask)tx.update(target,data);else if(w.version)tx.set(target,data);else tx.create(target,data);}return result;}};
 return db;
}
const keys=['term','first','mid','final','tests','homework','assignment','attendance','activities'];
const grades=['A+','A','B','C','D','F'];
const text=x=>x==null?'':String(x);
const subj=x=>text(x?.subject).trim().toLowerCase();
const validScore=(a,b)=>typeof a==='number'&&typeof b==='number'&&Number.isFinite(a)&&Number.isFinite(b)&&b>0&&a>=0&&a<=b;
const round=n=>Math.round((n+Number.EPSILON)*100)/100;
const date=s=>typeof s==='string'&&/^\d{4}-\d{2}-\d{2}$/.test(s)&&Number.isFinite(Date.parse(s))&&new Date(s).toISOString().slice(0,10)===s;
const inside=(d,a,b)=>date(d)&&d>=a&&d<=b;
const id=x=>safeId(x)&&!x.includes('__');
function validatePolicy(p){
  const w=p?.weights,t=p?.thresholds;
  if(typeof p?.name!=='string'||!p.name.trim()||p.name.length>80||!w||Object.keys(w).length!==keys.length||keys.some(k=>!Number.isInteger(w[k])||w[k]<0||w[k]>100)||keys.reduce((n,k)=>n+w[k],0)!==100||(w.term>0&&w.first+w.mid+w.final>0)||!Array.isArray(t)||t.length!==6||t[5]!==0||t.some((x,i)=>!Number.isInteger(x)||x<0||x>100||i>0&&x>=t[i-1]))fail(409,'Invalid assigned grade policy.');
  return p;
}
function weighted(p,c){
  let sum=0;
  for(const k of keys){if(!p.weights[k])continue;const s=c[k];if(!s||!validScore(s.obtained,s.maximum))fail(409,'Missing required component marks: '+k);sum+=s.obtained/s.maximum*p.weights[k];}
  return round(sum);
}
const grade=(p,n)=>grades[p.thresholds.findIndex(t=>n>=t)]||'F';
function comparePreview(preview,card){
  // The actual calculation is trusted only from the server. Compare displayed
  // result to avoid issuing an unseen, changed grade after review.
  if(!preview||preview.policyId!==card.policyId||!equal(preview.policy,card.policy)||preview.percentage!==card.percentage||preview.grade!==card.grade||!Array.isArray(preview.subjects)||preview.subjects.length!==card.subjects.length)fail(409,'The result changed. Reload the preview.');
  for(const row of card.subjects){
    const p=preview.subjects.find(x=>x.subjectId===row.subjectId);
    if(!p||p.calculated!==row.calculated||p.grade!==row.grade||p.actual?.obtained!==row.actual.obtained||p.actual?.maximum!==row.actual.maximum)fail(409,'Source marks changed. Reload the preview.');
    for(const k of keys.filter(k=>card.policy.weights[k]>0)){
      if(p.components?.[k]?.obtained!==row.components[k]?.obtained||p.components?.[k]?.maximum!==row.components[k]?.maximum)fail(409,'Source assessment details changed. Reload the preview.');
    }
  }
}

// Rank only complete, released term results across the locked exam cohort.
// Each subject contributes equally after normalization; ties share a position.
async function examPositions(db,cycleId,cycle,classId,studentId,tx,expectedRows){
  const papers=await db.queryAll('examinations','cycleId',cycleId,tx,2000);
  const ids=new Set(cycle.paperIds||[]),classes=new Set(cycle.classIds||[]);
  if(!ids.size||!classes.has(classId))return null;
  const groups=new Map();
  let schoolComplete=papers.length===ids.size;
  for(const p of papers){
    if(!ids.has(p.path.split('/').at(-1))||!classes.has(p.data.classId)){schoolComplete=false;continue;}
    const c=p.data.classId;
    if(!groups.has(c))groups.set(c,[]);
    groups.get(c).push(p);
  }
  if(groups.size!==classes.size)schoolComplete=false;
  const cohort=(c,items)=>{
    const roster=Object.keys(items[0]?.data.rosterSnapshot||{});
    const planned=Object.entries(cycle.slots||{}).filter(([k])=>k.startsWith(c+'__')).map(([,v])=>v);
    if(!roster.length||!planned.length&&papers.filter(p=>ids.has(p.path.split('/').at(-1))).length!==ids.size||planned.length&&(planned.length!==items.length||planned.some(id=>!items.some(p=>p.path.endsWith('/'+id))))||
      items.some(p=>p.data.resultStatus!=='released'||!subj(p.data)||!Number.isFinite(p.data.maxMarks)||p.data.maxMarks<=0||
        Object.keys(p.data.rosterSnapshot||{}).length!==roster.length||roster.some(s=>!Object.hasOwn(p.data.rosterSnapshot||{},s))))return null;
    return roster.map(s=>({classId:c,studentId:s,items}));
  };
  const local=cohort(classId,groups.get(classId)||[]);
  if(!local)return null;
  const others=[];
  for(const c of classes){
    if(c===classId)continue;
    const group=cohort(c,groups.get(c)||[]);
    if(!group){schoolComplete=false;continue;}
    others.push(...group);
  }
  const pathsFor=rows=>rows.flatMap(c=>c.items.map(p=>p.path+'/marks/'+c.studentId));
  const fits=paths=>paths.length<=4400&&(!Number.isFinite(db.count)||db.count+Math.ceil(paths.length/200)+2<=43);
  const localPaths=pathsFor(local);
  if(!fits(localPaths))return null;
  const allPaths=schoolComplete?pathsFor([...local,...others]):localPaths;
  if(!fits(allPaths))schoolComplete=false;
  const marks=await db.batchGet(schoolComplete?allPaths:localPaths,tx);
  const calculate=c=>{
    const subjects=new Map();
    for(const p of c.items){
      const record=marks.get(p.path+'/marks/'+c.studentId)?.data,score=record?.score,max=p.data.maxMarks;
      if(record?.studentId!==c.studentId||record.examId!==p.path.split('/').at(-1)||record.classId!==c.classId||!validScore(score,max))return null;
      const key=subj(p.data),s=subjects.get(key)||{obtained:0,maximum:0};
      s.obtained+=score;s.maximum+=max;subjects.set(key,s);
    }
    return {...c,subjects,percentage:round([...subjects.values()].reduce((n,s)=>n+100*s.obtained/s.maximum,0)/subjects.size)};
  };
  const localResults=local.map(calculate);
  if(localResults.some(r=>!r))return null;
  const target=localResults.find(r=>r.studentId===studentId);
  if(!target)return null;
  // Existing official marks remain immutable. Do not attach a new rank to
  // an old result if its underlying released marks no longer match.
  if(expectedRows&&(!Array.isArray(expectedRows)||expectedRows.length!==target.subjects.size||
    expectedRows.some(r=>{const s=target.subjects.get(r.subjectId);return !s||s.obtained!==r.actual?.obtained||s.maximum!==r.actual?.maximum;})))return null;
  const result={classPosition:1+localResults.filter(r=>r.percentage>target.percentage).length,
    classSize:localResults.length,rankPercentage:target.percentage,rankMethod:'released-exam-subject-mean-v1'};
  if(schoolComplete){
    const all=[...localResults,...others.map(calculate)];
    if(all.every(Boolean)){
      result.schoolPosition=1+all.filter(r=>r.percentage>target.percentage).length;
      result.schoolSize=all.length;
    }
  }
  return result;
}

async function certificateDetails(db,studentId,tx){
  const profile=(await db.get('students/'+studentId,tx))?.data||{};
  const photoPath=text(profile.photoPath),prefix='schools/'+db.schoolId+'/student-photos/'+studentId+'/';
  const registered=photoPath.startsWith(prefix)?(await db.get('file_registry/'+createHash('sha256').update(photoPath).digest('hex'),tx))?.data:null;
  return {photoPath:registered?.path===photoPath&&registered.studentId===studentId&&registered.kind==='photo'?photoPath:'',
    admissionNo:text(profile.admissionNo||studentId),dateOfBirth:text(profile.dateOfBirth),gender:text(profile.gender)};
}

async function issueDmc(db,uid,b){
  const {cycleId,classId,studentId,policyId,start,end}=b;
  if(![cycleId,classId,studentId].every(id)||!safeId(policyId)||!date(start)||!date(end)||start>end)fail(400,'Invalid DMC selection.');
  const docId=[cycleId,classId,studentId].join('__'),path='dmc_cards/'+docId;
  return db.transaction(async tx=>{
    const previous=await db.get(path,tx);
    if(previous){
      const card=previous.data;
      if(card.cycleId!==cycleId||card.classId!==classId||card.studentId!==studentId)fail(409,'Saved certificate identity does not match.');
      return {writes:[],result:{card}};
    }
    const cycle=(await db.get('exam_term_cycles/'+cycleId,tx))?.data,mapping=(await db.get('grade_class_policies/'+classId,tx))?.data;
    if(cycle?.status!=='closed'||!cycle.classIds?.includes(classId)||!date(cycle.endDate)||end>cycle.endDate||mapping?.policyId!==policyId)fail(409,'Closed examination or assigned policy changed.');
    const policy=validatePolicy(mapping.policy);
    const template=(await db.get('grade_policies/'+policyId,tx))?.data?.policy;
    if(!template||template.name!==policy.name||keys.some(k=>template.weights?.[k]!==policy.weights[k])||policy.thresholds.some((t,i)=>t!==template.thresholds?.[i]))fail(409,'Assigned policy differs from its saved template.');
    const papers=await db.queryAll('examinations','classId',classId,tx,500);
    const selected=papers.filter(p=>p.data.cycleId===cycleId);
    const planned=Object.entries(cycle.slots||{}).filter(([k])=>k.startsWith(classId+'__')).map(([,v])=>v);
    if(!planned.length||planned.length!==selected.length||planned.some(id=>!selected.some(p=>p.path.endsWith('/'+id))))fail(409,'Incomplete examination papers. Check the closed term.');
    if(!selected.length||selected.some(p=>p.data.resultStatus!=='released'||!cycle.paperIds?.includes(p.path.split('/').at(-1))||!Object.hasOwn(p.data.rosterSnapshot||{},studentId)))fail(409,'Student is not in every released examination paper.');
    const roster=selected[0].data.rosterSnapshot[studentId];
    const rosterIds=Object.keys(selected[0].data.rosterSnapshot);if(selected.some(p=>Object.keys(p.data.rosterSnapshot??{}).length!==rosterIds.length||rosterIds.some(i=>!Object.hasOwn(p.data.rosterSnapshot??{},i))))fail(409,'Inconsistent examination rosters.');
    const subjects=new Map(selected.map(p=>[subj(p.data),text(p.data.subject)]));
    if([...subjects.keys()].some(s=>['__proto__','constructor','prototype'].includes(s)))fail(409,'Invalid subject name in the examination.');
    if(!subjects.size||subjects.size>24||subjects.has(''))fail(409,'Invalid subject count.');
    const sources={term:selected};
    for(const k of ['first','mid','final']){
      if(!policy.weights[k])continue;
      const named=text(cycle.academicYear)+'_'+k;
      const term=(await db.get('exam_term_cycles/'+named,tx))?.data;
      if(term?.status==='closed'&&term.endDate<=cycle.endDate){const items=papers.filter(p=>p.data.cycleId===named),ids=Object.entries(term.slots??{}).filter(([key])=>key.startsWith(classId+'__')).map(([,v])=>v);if(ids.length&&ids.length===items.length&&items.every(p=>ids.includes(p.path.split('/').at(-1))&&p.data.resultStatus==='released'&&Object.hasOwn(p.data.rosterSnapshot??{},studentId)))sources[k]=items;}
    }
    if(policy.weights.tests)sources.tests=papers.filter(p=>p.data.kind==='test'&&p.data.resultStatus==='released'&&p.data.active!==false&&inside(p.data.examDate,start,end));
    let days=[],work=[];
    if(policy.weights.attendance)days=(await db.queryAll('attendance_days','classId',classId,tx,2000)).filter(p=>inside(p.data.date,start,end));
    if(policy.weights.homework||policy.weights.assignment||policy.weights.activities)work=(await db.queryAll('classwork','classId',classId,tx,2000)).filter(p=>p.data.active!==false&&inside(p.data.dueDate,start,end)&&subjects.has(subj(p.data))&&policy.weights[{homework:'homework',assignment:'assignment',activity:'activities'}[p.data.kind]]>0);
    const saved=(await db.get('dmc_component_scores/'+docId,tx))?.data;
    const manual=saved?.policyId===policyId&&saved.periodStart===start&&saved.periodEnd===end?saved.scores||{}:{};
    const marks=await db.batchGet([...Object.values(sources).flat().map(p=>p.path+'/marks/'+studentId),...days.map(p=>p.path+'/marks/'+studentId),...work.flatMap(p=>[p.path+'/grade_settings/current',p.path+'/grade_scores/'+studentId])],tx);
    let attended=0,marked=0;
    for(const day of days){const record=marks.get(day.path+'/marks/'+studentId)?.data,status=record?.status;if(record?.studentId===studentId&&record.classId===classId&&record.date===day.data.date&&['present','late','absent','leave'].includes(status)){marked++;if(['present','late'].includes(status))attended++;}}
    const rows=[];
    for(const [sid,name] of [...subjects].sort((a,b)=>a[1].localeCompare(b[1]))){
      const components={};
      for(const [k,items] of Object.entries(sources)){
        const relevant=items.filter(p=>subj(p.data)===sid);
        if(!relevant.length)continue;
        let obtained=0,maximum=0,complete=true;
        for(const p of relevant){const record=marks.get(p.path+'/marks/'+studentId)?.data,v=record?.score,m=p.data.maxMarks;if(record?.studentId!==studentId||record.examId!==p.path.split('/').at(-1)||record.classId!==classId||!validScore(v,m)){complete=false;break;}obtained+=v;maximum+=m;}
        if(complete)components[k]={obtained,maximum};
      }
      if(!components.term)fail(409,'Missing released examination marks for '+name);
      if(marked)components.attendance={obtained:attended,maximum:marked};
      for(const [k,kind] of [['homework','homework'],['assignment','assignment'],['activities','activity']]){
        if(!policy.weights[k])continue;
        const graded=work.filter(p=>p.data.kind===kind&&subj(p.data)===sid&&marks.has(p.path+'/grade_settings/current'));
        if(!graded.length){
          const m=manual[sid]?.[k];if(m&&validScore(m.obtained,m.maximum))components[k]={obtained:m.obtained,maximum:m.maximum};
          continue;
        }
        let obtained=0,maximum=0;
        for(const p of graded){
          const s=marks.get(p.path+'/grade_scores/'+studentId)?.data,max=marks.get(p.path+'/grade_settings/current').data.maximum;
          if(!s||s.studentId!==studentId||s.classId!==classId||s.maximum!==max||!validScore(s.score,max))fail(409,'Missing graded activity marks: '+name+' · '+k);
          obtained+=s.score;maximum+=max;
        }
        components[k]={obtained,maximum};
      }
      const calculated=weighted(policy,components);
      rows.push({subject:name,subjectId:sid,actual:components.term,calculated,grade:grade(policy,calculated),components});
    }
    const current=(await db.get('class_rosters/'+classId+'/students/'+studentId,tx))?.data;
    const klass=(await db.get('classes/'+classId,tx))?.data;
    const actualTotal=rows.reduce((n,r)=>n+r.actual.obtained,0),actualMaximum=rows.reduce((n,r)=>n+r.actual.maximum,0),calculatedTotal=rows.reduce((n,r)=>n+r.calculated,0),percentage=round(calculatedTotal/rows.length);
    const card={serial:'DMC/'+cycleId+'/'+classId+'/'+studentId,cycleId,classId,className:text(selected[0].data.className||klass?.name||classId),studentId,studentName:text(roster.fullName),guardianName:text(roster.guardianName||current?.guardianName),rollNo:text(roster.rollNo),title:text(cycle.title),academicYear:text(cycle.academicYear)+'–'+(Number(cycle.academicYear)+1),policyId,policy,periodStart:start,periodEnd:end,subjects:rows,actualTotal,actualMaximum,calculatedTotal,calculatedMaximum:rows.length*100,percentage,grade:grade(policy,percentage),issuedBy:uid,issueDate:new Date(Date.now()+5*3600000).toISOString().slice(0,10),validation:'server-v1'};
    comparePreview(b.preview,card);
    const school=(await db.schoolSnapshot())??{};
    card.branding={name:text(school.name).trim(),address:text(school.address),phones:text(school.phone),email:text(school.email)};
    if(!card.branding.name)fail(409,'Complete registered school identity before issuing DMCs.');
    Object.assign(card,await certificateDetails(db,studentId,tx));
    const positions=await examPositions(db,cycleId,cycle,classId,studentId,tx,card.subjects);
    if(positions)Object.assign(card,positions);
    else card.rankMethod='unavailable';
    card.issuedAt=Timestamp.now();
    return {writes:[db.write(path,card,null,null)],result:{card}};
  });
}

const actions=['gradeCreate','gradeAssign','gradeSaveManual','issueDmc'];
async function gradeAction(scope,b){
 if(!actions.includes(b.action))fail(403,'Grade action unavailable');
 return scope.runTransaction(async(tx,school)=>{
  const db=store(scope,tx,school),now=Timestamp.now();
  if(b.action==='issueDmc')return issueDmc(db,scope.uid,b);
  if(['gradeCreate','gradeAssign'].includes(b.action)){
   if(!safeId(b.policyId)||!Array.isArray(b.classes)||b.classes.length>100||b.classes.some(i=>!id(i))||new Set(b.classes).size!==b.classes.length||b.action==='gradeAssign'&&!b.classes.length)fail(400,'Invalid policy assignment');
   const ref=school.collection('grade_policies').doc(b.policyId),saved=(await tx.get(ref)).data(),create=b.action==='gradeCreate';
   if(create&&saved||!create&&!saved)fail(409,'Policy changed. Refresh.');
   const policy=validatePolicy(create?b.policy:saved.policy);
   for(const i of b.classes)if((await tx.get(school.collection('classes').doc(i))).data()?.active!==true)fail(409,'Class is no longer active');
   if(create)tx.create(ref,{policy,createdBy:scope.uid,createdAt:now});
   for(const i of b.classes)tx.set(school.collection('grade_class_policies').doc(i),{policyId:b.policyId,policy,assignedBy:scope.uid,assignedAt:now});
   return {};
  }
  const {cycleId,classId,studentId,policyId,start,end}=b;
  if(![cycleId,classId,studentId].every(id)||!safeId(policyId)||!date(start)||!date(end)||start>end||!map(b.scores)||!map(b.expected))fail(400,'Invalid manual scores');
  const docId=[cycleId,classId,studentId].join('__'),ref=school.collection('dmc_component_scores').doc(docId);
  const [cycle,mapping,issued,old]=(await Promise.all([tx.get(school.collection('exam_term_cycles').doc(cycleId)),tx.get(school.collection('grade_class_policies').doc(classId)),tx.get(school.collection('dmc_cards').doc(docId)),tx.get(ref)])).map(d=>d.data());
  if(issued||cycle?.status!=='closed'||!cycle.classIds?.includes(classId)||end>cycle.endDate||mapping?.policyId!==policyId)fail(409,'DMC issued or closed term/policy changed');
  const policy=validatePolicy(mapping.policy);
  const papers=(await db.queryAll('examinations','classId',classId,tx,500)).filter(p=>p.data.cycleId===cycleId);
  if(!papers.length||papers.some(p=>p.data.resultStatus!=='released'||!Object.hasOwn(p.data.rosterSnapshot??{},studentId)))fail(409,'Student is not in the closed examination roster');
  const subjects=new Set(papers.map(p=>subj(p.data))),scores={};
  if(Object.keys(b.scores).length>24)fail(400,'Too many subjects');
  for(const [s,values] of Object.entries(b.scores)){
   if(!subjects.has(s)||['__proto__','constructor','prototype'].includes(s)||!map(values)||Object.keys(values).length>3)fail(400,'Invalid subject scores');
   scores[s]={};for(const [k,v] of Object.entries(values)){
    if(!['homework','assignment','activities'].includes(k)||!policy.weights[k]||!validScore(v?.obtained,v?.maximum)||v.maximum>1000000)fail(400,'Invalid manual activity score');
    scores[s][k]={obtained:v.obtained,maximum:v.maximum};
   }
  }
  const prior=old?.policyId===policyId&&old.periodStart===start&&old.periodEnd===end?old.scores??{}:{};
  if(!equal(prior,b.expected))fail(409,'Activity scores changed. Reload preview.');
  tx.set(ref,{cycleId,classId,studentId,policyId,periodStart:start,periodEnd:end,scores,updatedBy:scope.uid,updatedAt:now});
  return {};
 });
}
module.exports={gradeActions:actions,gradeAction,validatePolicy,weighted};
