import {OWNER,active,fail,safeId} from './policy.js';
const keys=['term','first','mid','final','tests','homework','assignment','attendance','activities'];
const grades=['A+','A','B','C','D','F'];
const text=x=>x==null?'':String(x);
const subj=x=>text(x?.subject).trim().toLowerCase();
const validScore=(a,b)=>typeof a==='number'&&typeof b==='number'&&Number.isFinite(a)&&Number.isFinite(b)&&b>0&&a>=0&&a<=b;
const round=n=>Math.round((n+Number.EPSILON)*100)/100;
const date=s=>typeof s==='string'&&/^\d{4}-\d{2}-\d{2}$/.test(s)&&Number.isFinite(Date.parse(s))&&new Date(s).toISOString().slice(0,10)===s;
const inside=(d,a,b)=>date(d)&&d>=a&&d<=b;
const id=x=>safeId(x)&&!x.includes('__');
export function validatePolicy(p){
  const w=p?.weights,t=p?.thresholds;
  if(typeof p?.name!=='string'||!p.name.trim()||p.name.length>80||!w||Object.keys(w).length!==keys.length||keys.some(k=>!Number.isInteger(w[k])||w[k]<0||w[k]>100)||keys.reduce((n,k)=>n+w[k],0)!==100||(w.term>0&&w.first+w.mid+w.final>0)||!Array.isArray(t)||t.length!==6||t[5]!==0||t.some((x,i)=>!Number.isInteger(x)||x<0||x>100||i>0&&x>=t[i-1]))fail(409,'Invalid assigned grade policy.');
  return p;
}
export function weighted(p,c){
  let sum=0;
  for(const k of keys){if(!p.weights[k])continue;const s=c[k];if(!s||!validScore(s.obtained,s.maximum))fail(409,'Missing required component marks: '+k);sum+=s.obtained/s.maximum*p.weights[k];}
  return round(sum);
}
const grade=(p,n)=>grades[p.thresholds.findIndex(t=>n>=t)]||'F';
function requireAdmin(uid,u,mode){
  active(uid,u);
  if(uid!==OWNER&&!(u.role==='principal'&&u.permissions?.principal_exams!==false)&&!(u.role==='it_admin'&&mode==='development'))fail(403,'Only an authorized examination administrator may issue DMCs.');
}
function comparePreview(preview,card){
  // The actual calculation is trusted only from the server. Compare displayed
  // result to avoid issuing an unseen, changed grade after review.
  if(!preview||preview.policyId!==card.policyId||preview.percentage!==card.percentage||preview.grade!==card.grade||!Array.isArray(preview.subjects)||preview.subjects.length!==card.subjects.length)fail(409,'The result changed. Reload the preview.');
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
export async function examPositions(db,cycleId,cycle,classId,studentId,tx,expectedRows){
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
      const score=marks.get(p.path+'/marks/'+c.studentId)?.data?.score,max=p.data.maxMarks;
      if(!validScore(score,max))return null;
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
  const directory=(await db.get('student_photo_directory/'+studentId,tx))?.data||{};
  const photoPath=text(profile.photoPath||directory.photoPath);
  return {photoPath:photoPath.startsWith('student-photos/'+studentId+'/')?photoPath:'',
    admissionNo:text(profile.admissionNo||studentId),dateOfBirth:text(profile.dateOfBirth),gender:text(profile.gender)};
}

export async function issueDmc(db,uid,b){
  const {cycleId,classId,studentId,policyId,start,end}=b;
  if(![cycleId,classId,studentId].every(id)||!safeId(policyId)||!date(start)||!date(end)||start>end)fail(400,'Invalid DMC selection.');
  const docId=[cycleId,classId,studentId].join('__'),path='dmc_cards/'+docId;
  return db.transaction(async tx=>{
    const user=(await db.get('users/'+uid,tx))?.data,mode=(await db.get('school_admin_control/mode',tx))?.data.mode;
    requireAdmin(uid,user,mode);
    const previous=await db.get(path,tx);
    if(previous){
      const card=previous.data,patch={};
      if(card.cycleId!==cycleId||card.classId!==classId||card.studentId!==studentId)fail(409,'Saved certificate identity does not match.');
      if(card.classPosition==null||card.schoolPosition==null){
        const cycle=(await db.get('exam_term_cycles/'+cycleId,tx))?.data;
        if(cycle?.status==='closed'){
          const positions=await examPositions(db,cycleId,cycle,classId,studentId,tx,card.subjects);
          if(positions){
            // Add missing fields only. Never overwrite a position already issued.
            if(card.classPosition==null){patch.classPosition=positions.classPosition;patch.classSize=positions.classSize;}
            if(card.schoolPosition==null&&positions.schoolPosition!=null){patch.schoolPosition=positions.schoolPosition;patch.schoolSize=positions.schoolSize;}
            if(card.rankPercentage==null)patch.rankPercentage=positions.rankPercentage;
            if(!card.rankMethod||card.rankMethod==='unavailable')patch.rankMethod=positions.rankMethod;
          }
        }
      }
      if(!Object.hasOwn(card,'photoPath')||!Object.hasOwn(card,'admissionNo')||!card.photoPath){
        const details=await certificateDetails(db,studentId,tx);
        for(const [key,value] of Object.entries(details)){
          if(!Object.hasOwn(card,key)||key==='photoPath'&&!card.photoPath&&value)patch[key]=value;
        }
      }
      if(!Object.keys(patch).length)return {writes:[],result:{card}};
      patch.detailsAddedAt=new Date().toISOString();
      return {writes:[db.write(path,patch,previous.version,Object.keys(patch))],result:{card:{...card,...patch}}};
    }
    const cycle=(await db.get('exam_term_cycles/'+cycleId,tx))?.data,mapping=(await db.get('grade_class_policies/'+classId,tx))?.data;
    if(cycle?.status!=='closed'||!cycle.classIds?.includes(classId)||!date(cycle.endDate)||end>cycle.endDate||mapping?.policyId!==policyId)fail(409,'Closed examination or assigned policy changed.');
    const policy=validatePolicy(mapping.policy);
    const template=(await db.get('grade_policies/'+policyId,tx))?.data?.policy;
    if(!template||template.name!==policy.name||keys.some(k=>template.weights?.[k]!==policy.weights[k])||policy.thresholds.some((t,i)=>t!==template.thresholds?.[i]))fail(409,'Assigned policy differs from its saved template.');
    const papers=await db.queryAll('examinations','classId',classId,tx,500);
    const selected=papers.filter(p=>p.data.cycleId===cycleId);
    const planned=Object.entries(cycle.slots||{}).filter(([k])=>k.startsWith(classId+'__')).map(([,v])=>v);
    if(planned.length&& (planned.length!==selected.length||planned.some(id=>!selected.some(p=>p.path.endsWith('/'+id)))))fail(409,'Incomplete examination papers. Check the closed term.');
    if(!selected.length||selected.some(p=>p.data.resultStatus!=='released'||!cycle.paperIds?.includes(p.path.split('/').at(-1))||!Object.hasOwn(p.data.rosterSnapshot||{},studentId)))fail(409,'Student is not in every released examination paper.');
    const roster=selected[0].data.rosterSnapshot[studentId];
    const subjects=new Map(selected.map(p=>[subj(p.data),text(p.data.subject)]));
    if(!subjects.size||subjects.size>24||subjects.has(''))fail(409,'Invalid subject count.');
    const sources={term:selected};
    for(const k of ['first','mid','final']){
      if(!policy.weights[k])continue;
      const named=text(cycle.academicYear)+'_'+k;
      const term=(await db.get('exam_term_cycles/'+named,tx))?.data;
      if(term?.status==='closed'&&term.endDate<=cycle.endDate)sources[k]=papers.filter(p=>p.data.cycleId===named&&p.data.resultStatus==='released');
    }
    if(policy.weights.tests)sources.tests=papers.filter(p=>p.data.kind==='test'&&p.data.resultStatus==='released'&&p.data.active!==false&&inside(p.data.examDate,start,end));
    let days=[],work=[];
    if(policy.weights.attendance)days=(await db.queryAll('attendance_days','classId',classId,tx,2000)).filter(p=>inside(p.data.date,start,end));
    if(policy.weights.homework||policy.weights.assignment||policy.weights.activities)work=(await db.queryAll('classwork','classId',classId,tx,2000)).filter(p=>p.data.active!==false&&inside(p.data.dueDate,start,end)&&subjects.has(subj(p.data))&&policy.weights[{homework:'homework',assignment:'assignment',activity:'activities'}[p.data.kind]]>0);
    const saved=(await db.get('dmc_component_scores/'+docId,tx))?.data;
    const manual=saved?.policyId===policyId&&saved.periodStart===start&&saved.periodEnd===end?saved.scores||{}:{};
    const marks=await db.batchGet([...Object.values(sources).flat().map(p=>p.path+'/marks/'+studentId),...days.map(p=>p.path+'/marks/'+studentId),...work.flatMap(p=>[p.path+'/grade_settings/current',p.path+'/grade_scores/'+studentId])],tx);
    let attended=0,marked=0;
    for(const day of days){const status=marks.get(day.path+'/marks/'+studentId)?.data.status;if(['present','late','absent','leave'].includes(status)){marked++;if(['present','late'].includes(status))attended++;}}
    const rows=[];
    for(const [sid,name] of [...subjects].sort((a,b)=>a[1].localeCompare(b[1]))){
      const components={};
      for(const [k,items] of Object.entries(sources)){
        const relevant=items.filter(p=>subj(p.data)===sid);
        if(!relevant.length)continue;
        let obtained=0,maximum=0,complete=true;
        for(const p of relevant){const v=marks.get(p.path+'/marks/'+studentId)?.data?.score,m=p.data.maxMarks;if(!validScore(v,m)){complete=false;break;}obtained+=v;maximum+=m;}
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
          if(!s||s.maximum!==max||!validScore(s.score,max))fail(409,'Missing graded activity marks: '+name+' · '+k);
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
    Object.assign(card,await certificateDetails(db,studentId,tx));
    const positions=await examPositions(db,cycleId,cycle,classId,studentId,tx,card.subjects);
    if(positions)Object.assign(card,positions);
    else card.rankMethod='unavailable';
    return {writes:[db.write(path,card,null,null,['issuedAt'])],result:{card}};
  });
}
