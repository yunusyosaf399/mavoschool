'use strict';
const {TenantAccessError}=require('./tenant_authorization');
const {Timestamp}=require('firebase-admin/firestore');
const {version}=require('./tenant_admission');
const {createHash,randomUUID}=require('node:crypto');
const fail=(m,s=400)=>{throw new TenantAccessError(m,s);};
const id=x=>typeof x==='string'&&/^[A-Za-z0-9_-]{1,250}$/.test(x);
const date=x=>typeof x==='string'&&/^\d{4}-\d{2}-\d{2}$/.test(x)&&Number.isFinite(Date.parse(x))&&new Date(x).toISOString().slice(0,10)===x;
const map=x=>x&&typeof x==='object'&&!Array.isArray(x);
const text=(x,max,required=false)=>{if(typeof x!=='string'||x.length>max||required&&!x.trim())fail('Invalid examination text');return x.trim();};
const termNames={'First Term':'first','Mid Term':'mid','Final Term':'final'};
const testNames=['Monthly Test','Weekly Test','Unit Test','Quiz','Other Test'];
const actions=['examPublish','examSaveMarks','examSubmit','examSetResult','examClose','examSaveDraft','examDiscardDraft','examClosure','examReschedule','examSetActive'];
const list=(v,n)=>Array.isArray(v)&&v.length<=n&&v.every(id)&&new Set(v).size===v.length;
const same=(a,b)=>a.length===b.length&&a.every(x=>b.includes(x));
const mark=(n,m)=>typeof n==='number'&&Number.isFinite(n)&&n>=0&&n<=m;
async function rows(tx,q,n){const s=await tx.get(q.limit(n+1));if(s.docs.length>n)fail('Examination exceeds safe record limit',409);return s.docs;}
function identity(year,term){if(!Number.isInteger(year)||year<2000||year>2100||!Object.hasOwn(termNames,term))fail('Invalid term');return year+'_'+termNames[term];}
function calendar(v){
 if(!v||!date(v.startDate)||!date(v.endDate)||v.startDate>v.endDate||Date.parse(v.endDate)-Date.parse(v.startDate)>366*86400000||typeof v.skipSunday!=='boolean'||!map(v.excludedDates)||Object.keys(v.excludedDates).length>366)fail('Invalid calendar');
 for(const [d,r] of Object.entries(v.excludedDates)){if(!date(d)||d<v.startDate||d>v.endDate)fail('Invalid closure date');text(r,200,true);}
 return {startDate:v.startDate,endDate:v.endDate,skipSunday:v.skipSunday,excludedDates:v.excludedDates};
}
async function session(tx,school,v,year){
 const y=(await rows(tx,school.collection('academic_years'),100)).filter(r=>r.data().start<=v.startDate&&r.data().end>=v.endDate);
 if(y.length!==1||y[0].data().status!=='active'||Number(String(y[0].data().title).trim().slice(0,4))!==year)fail('Select the matching active academic year',409);
 return y[0].id;
}
async function paper(tx,school,p,cal){
 if(!p||!id(p.assignmentId)||!date(p.date)||p.date<cal.startDate||p.date>cal.endDate||Object.hasOwn(cal.excludedDates,p.date)||cal.skipSunday&&new Date(p.date+'T00:00:00Z').getUTCDay()===0||!Number.isInteger(p.startMinute)||p.startMinute<0||!Number.isInteger(p.durationMinutes)||p.durationMinutes<1||p.durationMinutes>600||p.startMinute+p.durationMinutes>=1440||!['Theory','Practical / Lab','Oral'].includes(p.type)||!mark(p.maxMarks,1000)||p.maxMarks===0)fail('Invalid paper');
 const a=(await tx.get(school.collection('teacher_assignments').doc(p.assignmentId))).data();
 if(!a||a.active!==true||!id(a.staffId)||!id(a.classId)||!id(a.subjectId))fail('Invalid assignment',409);
 const cls=school.collection('classes').doc(a.classId);
 const [c,s,t]=(await Promise.all([tx.get(cls),tx.get(cls.collection('subjects').doc(a.subjectId)),tx.get(school.collection('staff').doc(a.staffId))])).map(x=>x.data());
 if(c?.active!==true||s?.active!==true||t?.active!==true||t.roleType!=='teacher')fail('Inactive teacher, class or subject',409);
 const endMinute=p.startMinute+p.durationMinutes;
 return {assignmentId:p.assignmentId,staffId:a.staffId,classId:a.classId,className:a.className??c.name??'',subjectId:a.subjectId,subject:s.name,examDate:p.date,paperType:p.type,startMinute:p.startMinute,endMinute,durationMinutes:p.durationMinutes,endAt:Timestamp.fromMillis(Date.parse(p.date+'T00:00:00Z')+(endMinute-300)*60000),maxMarks:p.maxMarks,instructions:text(p.instructions??'',1000),syllabusCoverage:text(p.syllabusCoverage??'',20000)};
}
async function complete(tx,ref,p,expectedScores){
 const expected=p.expectedStudentIds;
 if(!list(expected,1000)||!expected.length||!list(p.markedStudentIds,1000)||!same(expected,p.markedStudentIds))fail('Enter all student marks first',409);
 const marks=await rows(tx,ref.collection('marks'),1000);
 if(!same(marks.map(r=>r.id),expected)||marks.some(r=>{const m=r.data();return m.examId!==ref.id||m.studentId!==r.id||m.classId!==p.classId||!mark(m.score,p.maxMarks);}))fail('Incomplete or inconsistent marks',409);
 if(expectedScores!==undefined&&(!map(expectedScores)||!same(Object.keys(expectedScores),expected)||marks.some(r=>expectedScores[r.id]!==r.data().score)))fail('Marks changed since you opened the register. Refresh before submission.',409);
}
const teacherActions=['examTeacherList','examTeacherRegister','examTeacherAssignments','examTeacherTopics','examTeacherPolicies','examPublish','examSaveMarks','examOfflineSaveMarks','examSubmit'];
const parentActions=['examParentChildren','examParentResults','examParentDmc'];
const publicPaper=p=>Object.fromEntries(['title','sessionTitle','kind','category','classId','className','subject','subjectId','paperType','examDate','startMinute','endMinute','maxMarks','resultStatus','cycleId','academicYear','syllabusCoverage','rescheduleReason'].filter(k=>p[k]!==undefined).map(k=>[k,p[k]]));
async function activeSubject(tx,school,a){
 if(!id(a.classId)||!id(a.subjectId))return false;
 const ref=school.collection('classes').doc(a.classId);
 const [cls,subject]=(await Promise.all([tx.get(ref),tx.get(ref.collection('subjects').doc(a.subjectId))])).map(s=>s.data());
 return cls?.active===true&&subject?.active===true;
}
// Bind queued drafts to the exact paper definition, not to the changing
// mark-write timestamp. Other students' successful uploads must not invalidate
// the register. Every replay still checks current membership and paper state.
function offlinePaperVersion(p,examId){
 if(!list(p.expectedStudentIds,1000)||!map(p.rosterSnapshot)||typeof p.endAt?.toMillis!=='function'||!Number.isFinite(p.maxMarks)||p.maxMarks<=0)fail('Invalid offline paper definition',409);
 return createHash('sha256').update(JSON.stringify([
  examId,p.assignmentId,p.staffId,p.classId,p.subjectId,p.kind,p.cycleId??null,
  p.examDate,p.startMinute,p.endMinute,p.endAt.toMillis(),p.maxMarks,p.paperType,
  p.syllabusCoverage??'',p.expectedStudentIds.slice().sort(),p.rescheduleHistory?.length??0
 ])).digest('hex');
}
async function assignedPaper(tx,school,p,actor){
 if(p.staffId!==actor.staffId||!id(p.assignmentId))fail('Paper access unavailable',403);
 const a=(await tx.get(school.collection('teacher_assignments').doc(p.assignmentId))).data();
 if(a?.active!==true||a.staffId!==actor.staffId||a.classId!==p.classId||a.subjectId!==p.subjectId||!await activeSubject(tx,school,a))fail('Paper assignment unavailable',403);
}
async function examAction(scope,b,role='owner'){
 if(!(role==='owner'?actions:role==='teacher'?teacherActions:role==='parent'?parentActions:[]).includes(b.action)||role==='teacher'&&b.action==='examPublish'&&b.kind!=='test')fail('Examination action not authorized',403);
 return scope.runTransaction(async(tx,school,verified)=>{
  const actor=role==='owner'?{uid:scope.uid,role}:verified;
  if(!actor||actor.uid!==scope.uid||actor.role!==role)fail('Verified account required',403);
  const exams=school.collection('examinations'),terms=school.collection('exam_term_cycles'),drafts=school.collection('exam_term_drafts'),control=school.collection('exam_term_control').doc('current'),now=Timestamp.now();
  if(role==='parent'){
   const children=school.collection('students');
   async function linked(i){
    if(typeof i!=='string'||!/^ST-\d{4}-\d{4}$/.test(i)||!actor.linkedStudentIds.includes(i))return null;
    const s=(await tx.get(children.doc(i))).data();
    return s?.status==='admitted'&&s.active===true&&s.details?.guardian?.email?.trim().toLowerCase()===actor.email?s:null;
   }
   if(b.action==='examParentChildren'){
    const items=[];for(const i of new Set(actor.linkedStudentIds)){const s=await linked(i);if(s)items.push({id:i,name:s.fullName??i});}return {children:items};
   }
   if(!await linked(b.studentId))fail('Child access unavailable',403);
   if(b.action==='examParentDmc'){
    const found=await rows(tx,school.collection('dmc_cards').where('studentId','==',b.studentId),300),items=[],cycles=new Map();
    for(const r of found){
     const c=r.data();
     if(c.studentId!==b.studentId||!id(c.cycleId)||!id(c.classId)||r.id!==c.cycleId+'__'+c.classId+'__'+b.studentId||!Array.isArray(c.subjects)||c.subjects.length<1||c.subjects.length>24||c.validation!=='server-v1')continue;
     if(!cycles.has(c.cycleId))cycles.set(c.cycleId,(await tx.get(terms.doc(c.cycleId))).data());
     const term=cycles.get(c.cycleId);if(term?.status!=='closed'||!term.classIds?.includes(c.classId))continue;
     items.push(Object.fromEntries(['serial','cycleId','classId','className','studentName','title','academicYear','policy','subjects','actualTotal','actualMaximum','calculatedTotal','calculatedMaximum','percentage','grade','issueDate','classPosition','classSize','schoolPosition','schoolSize','rankPercentage','branding'].filter(k=>c[k]!==undefined).map(k=>[k,c[k]])));
    }
    return {items};
   }
   // Query only frozen rosters containing this child. Never return another child's marks or roster.
   const found=await rows(tx,exams.where('expectedStudentIds','array-contains',b.studentId),1000),items=[],cycles=new Map();
   for(const r of found){
    const p=r.data();if(p.resultStatus!=='released'||p.active!==true)continue;
    if(p.cycleId){if(!cycles.has(p.cycleId))cycles.set(p.cycleId,(await tx.get(terms.doc(p.cycleId))).data());if(cycles.get(p.cycleId)?.status!=='closed')continue;}
    const m=(await tx.get(exams.doc(r.id).collection('marks').doc(b.studentId))).data();
    if(m?.examId!==r.id||m.studentId!==b.studentId||m.classId!==p.classId||!mark(m.score,p.maxMarks))continue;
    items.push({id:r.id,...publicPaper(p),score:m.score,cycleStatus:p.cycleId?'closed':''});
   }
   return {items};
  }
  if(role==='teacher'&&b.action==='examTeacherPolicies'){
   const assigned=await rows(tx,school.collection('teacher_assignments').where('staffId','==',actor.staffId),1000),classes=new Map(),items=[];
   for(const r of assigned){const a=r.data();if(a.active===true&&a.staffId===actor.staffId&&!classes.has(a.classId)&&await activeSubject(tx,school,a))classes.set(a.classId,a.className??a.classId);}
   for(const [classId,className] of classes){
    const mapping=(await tx.get(school.collection('grade_class_policies').doc(classId))).data();
    const policy=mapping?.policy,policyId=mapping?.policyId;
    items.push({classId,className,...(policy&&id(policyId)?{policy,policyId}:{})});
   }
   return {items};
  }
  if(role==='teacher'&&b.action==='examTeacherList'){
   const found=await rows(tx,exams.where('staffId','==',actor.staffId),1000);
   const assignments=await rows(tx,school.collection('teacher_assignments').where('staffId','==',actor.staffId),1000);
   const allowed=new Map();
   for(const r of assignments){const a=r.data();if(a.active===true&&a.staffId===actor.staffId&&await activeSubject(tx,school,a))allowed.set(r.id,a);}
   return {items:found.filter(r=>{const p=r.data(),a=allowed.get(p.assignmentId);return p.active===true&&a?.classId===p.classId&&a?.subjectId===p.subjectId;}).map(r=>({id:r.id,...publicPaper(r.data())}))};
  }
  if(role==='teacher'&&['examTeacherAssignments','examTeacherTopics'].includes(b.action)){
   const found=b.action==='examTeacherAssignments'?await rows(tx,school.collection('teacher_assignments').where('staffId','==',actor.staffId),1000):[];
   if(b.action==='examTeacherAssignments'){
    const items=[];for(const r of found){const a=r.data();if(a.active!==true||!id(a.classId)||!id(a.subjectId))continue;const c=school.collection('classes').doc(a.classId);const [cls,sub]=(await Promise.all([tx.get(c),tx.get(c.collection('subjects').doc(a.subjectId))])).map(s=>s.data());if(cls?.active===true&&sub?.active===true)items.push({id:r.id,staffId:actor.staffId,classId:a.classId,className:a.className??cls.name,subjectId:a.subjectId,subject:sub.name,active:true});}return {items};
   }
   if(!id(b.assignmentId)||!date(b.date))fail('Invalid syllabus request');
   const a=(await tx.get(school.collection('teacher_assignments').doc(b.assignmentId))).data();
   if(a?.active!==true||a.staffId!==actor.staffId||!await activeSubject(tx,school,a))fail('Assignment unavailable',403);
   const years=(await rows(tx,school.collection('academic_years'),100)).filter(r=>r.data().start<=b.date&&r.data().end>=b.date);
   if(years.length!==1)fail('No unique academic year for this date',409);
   const y=years[0],p=(await tx.get(school.collection('syllabus_classes').doc(a.classId).collection('years').doc(y.id).collection('plans').doc(a.subjectId))).data();
   if(p?.published!==true||!Array.isArray(p.topics)||p.topics.length>100)fail('No published syllabus for this subject',409);
   return {year:y.data().title,topics:p.topics};
  }
  if(['examPublish','examSaveDraft','examDiscardDraft'].includes(b.action)){
   const test=b.action==='examPublish'&&b.kind==='test';
   if(b.action==='examPublish'&&!test&&b.kind!=='term')fail('Invalid assessment kind');
   const cid=test?null:identity(b.year,b.category),cref=test?null:terms.doc(cid),dref=test?null:drafts.doc(cid);
   const [c,d,ctrl]=test?[null,null,null]:(await Promise.all([tx.get(cref),tx.get(dref),tx.get(control)])).map(s=>s.data());
   if(!test&&version(d?.updatedAt)!==b.expectedUpdatedAt)fail('Draft changed. Refresh.',409);
   if(b.action==='examDiscardDraft'){if(!d)fail('Draft not found',404);tx.delete(dref);return {};}
   if(c&&c.status!=='active')fail('Examination closed',409);
   if(b.action==='examSaveDraft'){
    const v=b.value;if(!map(v)||!map(v.classSchedules)||Object.keys(v.classSchedules).length>100||Buffer.byteLength(JSON.stringify(v))>700000)fail('Invalid draft');
    const cal=calendar(v);await session(tx,school,cal,b.year);
    if(c&&(c.startDate!==cal.startDate||c.endDate!==cal.endDate))fail('Use active window',409);
    for(const [k,s] of Object.entries(v.classSchedules)){
     if(!id(k)||!map(s)||!Array.isArray(s.papers)||s.papers.length>15||!Array.isArray(s.pendingDates)||s.pendingDates.length>15||c&&(!c.plannedClassIds.includes(k)||c.classIds.includes(k)))fail('Invalid class sheet',409);
     if((await tx.get(school.collection('classes').doc(k))).data()?.active!==true)fail('Inactive class',409);
    }
    tx.set(dref,{...cal,title:text(v.title,100,true),classSchedules:v.classSchedules,classId:'',papers:[],pendingDates:[],academicYear:b.year,category:b.category,updatedBy:scope.uid,updatedAt:now});
    return {seconds:now.seconds,nanoseconds:now.nanoseconds};
   }
   const cal=calendar(c??b),title=text(b.title,100,true);
   let year=b.year;
   if(test&&role==='teacher'){const matches=(await rows(tx,school.collection('academic_years'),100)).filter(r=>r.data().status==='active'&&r.data().start<=cal.startDate&&r.data().end>=cal.endDate);if(matches.length!==1)fail('Select a date in the active academic year',409);year=Number(String(matches[0].data().title).trim().slice(0,4));}
   const academicYearId=await session(tx,school,cal,year);
   if(!Array.isArray(b.papers)||!b.papers.length||b.papers.length>15||test&&(!testNames.includes(b.category)||b.papers.length!==1))fail('Invalid paper list');
   if(!test){
    if(c&&(ctrl?.cycleId!==cid||b.activeCycleId!==cid)||!c&&b.activeCycleId!=null)fail('Active examination changed',409);
    if(!c&&ctrl?.cycleId){const prev=(await tx.get(terms.doc(ctrl.cycleId))).data();if(prev?.status!=='closed')fail('Close active examination first',409);}
   }
   const fields=[];for(const p of b.papers)fields.push(await paper(tx,school,p,cal));
   if(role==='teacher'&&fields.some(p=>p.staffId!==actor.staffId))fail('Teacher assignment unavailable',403);
   const classId=fields[0].classId,keys=fields.map(p=>p.subjectId+'|'+p.paperType);
   if(fields.some(p=>p.classId!==classId)||new Set(keys).size!==keys.length||!test&&new Set(fields.map(p=>p.examDate)).size!==fields.length)fail('Duplicate subject/type or class/day conflict',409);
   const catalog=await rows(tx,school.collection('classes').doc(classId).collection('subjects'),100);
   if(!test&&catalog.some(s=>s.data().active===true&&!fields.some(p=>p.subjectId===s.id)))fail('Schedule all active subjects',409);
   const planned=c?.plannedClassIds??(await rows(tx,school.collection('classes'),300)).filter(r=>r.data().active===true).map(r=>r.id).sort();
   if(!test&&(!list(planned,300)||!planned.includes(classId)||c?.classIds.includes(classId)||!c&&(!list(b.plannedClassIds,300)||!same(planned,b.plannedClassIds))))fail('Class plan changed or already scheduled',409);
   const roster=await rows(tx,school.collection('students').where('classId','==',classId),1000);
   const students=Object.fromEntries(roster.filter(r=>r.data().active===true&&r.data().status==='admitted').map(r=>[r.id,{fullName:r.data().fullName??'Student',guardianName:r.data().guardianName??'',rollNo:r.data().rollNo??''}]));
   const expected=Object.keys(students);if(!list(expected,1000)||!expected.length||Buffer.byteLength(JSON.stringify(students))>300000)fail('Roster unavailable or too large',409);
   const ids=fields.map(p=>test?'EX-'+createHash('sha256').update(JSON.stringify([classId,p.subjectId,b.category,p.examDate])).digest('hex'):'EX-'+randomUUID());
   if(test&&(await tx.get(exams.doc(ids[0]))).data())fail('Test already exists',409);
   const slots={...c?.slots};
   if(!test)for(const [i,p] of fields.entries()){const key=classId+'__'+p.examDate;if(Object.hasOwn(slots,key))fail('Class date conflict',409);slots[key]=ids[i];}
   if(!test&&(c?.paperIds?.length??0)+ids.length>1200)fail('Term paper limit reached',409);
   const sessionId=randomUUID();
   fields.forEach((p,i)=>tx.create(exams.doc(ids[i]),{...p,sessionId,kind:test?'test':'term',category:b.category,sessionTitle:c?.title??title,title:(c?.title??title)+' – '+p.subject,startDate:cal.startDate,endDate:cal.endDate,academicYearId,academicYear:year,...(!test?{cycleId:cid}:{}),expectedStudentIds:expected,rosterSnapshot:students,markedStudentIds:[],active:true,resultStatus:'draft',createdBy:scope.uid,createdAt:now,updatedAt:now}));
   if(!test){
    const cycle={...cal,academicYear:b.year,academicYearId,category:b.category,title:c?.title??title,status:'active',plannedClassIds:planned,classIds:[...c?.classIds??[],classId],paperIds:[...c?.paperIds??[],...ids],releasedPaperIds:c?.releasedPaperIds??[],slots,lastClassId:classId,updatedAt:now};
    if(c)tx.update(cref,cycle);else{tx.create(cref,{...cycle,createdBy:scope.uid,createdAt:now});tx.set(control,{cycleId:cid,updatedAt:now});}
    if(d){const rest={...d.classSchedules};delete rest[classId];if(Object.keys(rest).length)tx.update(dref,{classSchedules:rest,classId:'',papers:[],pendingDates:[],updatedBy:scope.uid,updatedAt:now});else tx.delete(dref);}
   }
   return {paperIds:ids};
  }
  if(b.action==='examClosure'){
   if(!id(b.cycleId)||!date(b.date)||typeof b.remove!=='boolean')fail('Invalid school closure');
   const ref=terms.doc(b.cycleId),c=(await tx.get(ref)).data(),ctrl=(await tx.get(control)).data();
   if(c?.status!=='active'||ctrl?.cycleId!==b.cycleId||version(c.updatedAt)!==b.expectedUpdatedAt)fail('Examination calendar changed. Refresh.',409);
   const academic=(await tx.get(school.collection('academic_years').doc(c.academicYearId))).data();
   if(academic?.status!=='active'||b.date<c.startDate||b.date>academic.end)fail('Closure must be within the active academic year',409);
   const off={...c.excludedDates};
   if(b.remove){if(!Object.hasOwn(off,b.date))fail('Closure already removed',409);delete off[b.date];}
   else{
    const papers=await rows(tx,exams.where('cycleId','==',b.cycleId),1200);
    for(const row of papers.filter(r=>r.data().examDate===b.date)){
     const p=row.data();
     if(p.resultStatus!=='draft'||p.markedStudentIds?.length||(await rows(tx,exams.doc(row.id).collection('marks'),1000)).length)fail('A paper on this date already has recorded marks or results',409);
    }
    off[b.date]=text(b.reason,200,true);
    if(Object.keys(off).length>366)fail('Too many closure dates',409);
   }
   const endDate=b.remove||b.date<=c.endDate?c.endDate:b.date;
   calendar({...c,endDate,excludedDates:off});
   const draftRef=drafts.doc(b.cycleId),draft=(await tx.get(draftRef)).data();
   tx.update(ref,{excludedDates:off,endDate,updatedAt:now});
   if(draft)tx.update(draftRef,{excludedDates:off,endDate,updatedBy:scope.uid,updatedAt:now});
   return {};
  }
  if(b.action==='examClose'){
   if(!id(b.cycleId))fail('Invalid term');
   const ref=terms.doc(b.cycleId),c=(await tx.get(ref)).data();
   if(c?.status!=='active'||!list(c.paperIds,1200)||!list(c.releasedPaperIds,1200)||!list(c.plannedClassIds,300)||!list(c.classIds,300)||!c.paperIds.length||!c.plannedClassIds.length||!same(c.paperIds,c.releasedPaperIds)||!same(c.plannedClassIds,c.classIds))fail('Release all papers for all planned classes',409);
   if((await tx.get(drafts.doc(b.cycleId))).data())fail('Resolve remaining drafts',409);
   const papers=await rows(tx,exams.where('cycleId','==',b.cycleId),1200);
   if(!same(papers.map(r=>r.id),c.paperIds)||papers.some(r=>r.data().resultStatus!=='released'||!list(r.data().expectedStudentIds,1000)||!list(r.data().markedStudentIds,1000)||!r.data().expectedStudentIds.length||!same(r.data().expectedStudentIds,r.data().markedStudentIds)))fail('Incomplete released paper records',409);
   tx.update(ref,{status:'closed',closedBy:scope.uid,closedAt:now,updatedAt:now});return {};
  }
  if(!id(b.examId))fail('Invalid paper');
  const ref=exams.doc(b.examId),p=(await tx.get(ref)).data();
  if(!p||!['term','test'].includes(p.kind)||!mark(p.maxMarks,1000)||p.maxMarks===0)fail('Paper unavailable',409);
  if(b.action==='examSetActive'){
   if(p.kind!=='test'||p.cycleId||typeof b.active!=='boolean'||version(p.updatedAt)!==b.expectedUpdatedAt)fail('Only unchanged class tests may be archived or restored',409);
   if(p.active===b.active)return {};
   tx.update(ref,{active:b.active,updatedAt:now,activeChangedBy:scope.uid});return {};
  }
  if(p.active!==true)fail('Paper archived',409);
  if(role==='teacher')await assignedPaper(tx,school,p,actor);
  const cref=p.cycleId?terms.doc(p.cycleId):null,c=cref?(await tx.get(cref)).data():null;
  if(role==='teacher'&&b.action==='examTeacherRegister'){
   if(!list(p.expectedStudentIds,1000)||!map(p.rosterSnapshot)||typeof p.endAt?.toMillis!=='function'||p.expectedStudentIds.some(i=>!map(p.rosterSnapshot[i])))fail('Invalid roster snapshot',409);
   const marks=await rows(tx,ref.collection('marks'),1000);
   if(marks.some(r=>{const m=r.data();return !p.expectedStudentIds.includes(r.id)||m.examId!==ref.id||m.studentId!==r.id||m.classId!==p.classId||!mark(m.score,p.maxMarks);}))fail('Inconsistent saved mark',409);
   const rosterSnapshot=Object.fromEntries(p.expectedStudentIds.map(i=>{const d=p.rosterSnapshot[i];return [i,{fullName:d.fullName??'Student',guardianName:d.guardianName??'',rollNo:d.rollNo??''}];}));
   return {paper:{...publicPaper(p),expectedStudentIds:p.expectedStudentIds,rosterSnapshot,endAtMillis:p.endAt.toMillis(),offlineVersion:offlinePaperVersion(p,b.examId),schoolClosure:c?.excludedDates?.[p.examDate]??''},scores:Object.fromEntries(marks.map(r=>[r.id,{score:r.data().score}])),closed:!!cref&&c?.status!=='active'};
  }
  if(cref&&c?.status!=='active')fail('Examination closed',409);
  if(b.action==='examReschedule'){
   if(!c||p.resultStatus!=='draft'||p.markedStudentIds?.length||version(p.updatedAt)!==b.expectedUpdatedAt||!date(b.date)||!Number.isInteger(b.startMinute)||!Number.isInteger(b.endMinute)||b.startMinute<0||b.endMinute>=1440||b.endMinute<=b.startMinute||b.endMinute-b.startMinute>600)fail('Only unchanged unmarked draft papers can be rescheduled',409);
   const ctrl=(await tx.get(control)).data();
   if(ctrl?.cycleId!==p.cycleId)fail('Active examination changed',409);
   if((await rows(tx,ref.collection('marks'),1000)).length)fail('Paper already has recorded marks',409);
   const endAt=Timestamp.fromMillis(Date.parse(b.date+'T00:00:00Z')+(b.endMinute-300)*60000),endDate=b.date>c.endDate?b.date:c.endDate;
   const cal=calendar({...c,endDate});
   if(await session(tx,school,cal,c.academicYear)!==c.academicYearId||b.date<c.startDate||endAt.toMillis()<=now.toMillis()||Object.hasOwn(cal.excludedDates,b.date)||cal.skipSunday&&new Date(b.date+'T00:00:00Z').getUTCDay()===0)fail('Choose an available future examination date in the active academic year',409);
   const slots={...c.slots},old=p.classId+'__'+p.examDate,key=p.classId+'__'+b.date;
   if(slots[old]!==b.examId||Object.hasOwn(slots,key)&&slots[key]!==b.examId)fail('Class date slot changed',409);
   delete slots[old];slots[key]=b.examId;
   const history=p.rescheduleHistory??[];
   if(!Array.isArray(history)||history.length>=50)fail('Reschedule history limit reached',409);
   const reason=text(b.reason,200,true),draftRef=drafts.doc(p.cycleId),draft=(await tx.get(draftRef)).data();
   tx.update(ref,{examDate:b.date,startMinute:b.startMinute,endMinute:b.endMinute,durationMinutes:b.endMinute-b.startMinute,endAt,endDate,rescheduleReason:reason,rescheduleHistory:[...history,{previousDate:p.examDate,previousStartMinute:p.startMinute,previousEndMinute:p.endMinute,newDate:b.date,newStartMinute:b.startMinute,newEndMinute:b.endMinute,reason,by:scope.uid,at:now}],updatedAt:now});
   tx.update(cref,{slots,endDate,lastPaperId:b.examId,updatedAt:now});
   if(draft)tx.update(draftRef,{endDate,updatedBy:scope.uid,updatedAt:now});
   return {};
  }
  if(b.action==='examSaveMarks'||b.action==='examOfflineSaveMarks'){
   if(b.action==='examOfflineSaveMarks'){
    if(role!=='teacher'||typeof b.offlineVersion!=='string'||!/^[a-f0-9]{64}$/.test(b.offlineVersion))fail('Verified offline paper version required');
    if(b.offlineVersion!==offlinePaperVersion(p,b.examId))fail('Paper definition changed. Review saved offline marks with the school.',409);
    if(!map(b.expected)||Object.values(b.expected).some(v=>v!==null))fail('Offline marks may only create previously unmarked scores');
   }
   if(c&&Object.hasOwn(c.excludedDates??{},p.examDate))fail('Reschedule the paper from the school closure date first',409);
   if(p.resultStatus!=='draft'||!map(b.scores)||!map(b.expected)||!list(p.expectedStudentIds,1000)||!list(p.markedStudentIds,1000))fail('Marks locked or register invalid',409);
   const entries=Object.entries(b.scores);
   if(!entries.length||entries.length>200||!same(Object.keys(b.expected),Object.keys(b.scores))||entries.some(([i,n])=>!p.expectedStudentIds.includes(i)||!mark(n,p.maxMarks)||b.expected[i]!==null&&!mark(b.expected[i],p.maxMarks)))fail('Invalid marks');
   const pending=[];
   for(const [i,n] of entries){const target=ref.collection('marks').doc(i),old=(await tx.get(target)).data();if(old&&(old.examId!==b.examId||old.studentId!==i||old.classId!==p.classId))fail('Inconsistent saved mark',409);if(old?.score===n)continue;if(role==='teacher'&&old)fail('Saved marks require an approved correction',409);if((old?.score??null)!==b.expected[i])fail('Marks changed. Refresh.',409);pending.push({i,n,target});}
   if(pending.length){for(const {i,n,target} of pending)tx.set(target,{examId:b.examId,studentId:i,classId:p.classId,score:n,teacherUid:scope.uid,updatedAt:now});tx.update(ref,{markedStudentIds:[...new Set([...p.markedStudentIds,...pending.map(x=>x.i)])],updatedAt:now});}
   return {saved:pending.length};
  }
  if(b.action==='examSubmit'||b.action==='examSetResult'&&b.release===true){
   if(p.resultStatus!==(b.action==='examSubmit'?'draft':'submitted')||typeof p.endAt?.toMillis!=='function'||p.endAt.toMillis()>now.toMillis()||c&&Object.hasOwn(c.excludedDates??{},p.examDate))fail('Paper must have ended and be ready for submission or release',409);
   if(role==='teacher'&&b.action==='examSubmit'&&!map(b.expectedScores))fail('Verify all displayed marks before submission',409);
   await complete(tx,ref,p,role==='teacher'?b.expectedScores:undefined);
   tx.update(ref,{resultStatus:b.action==='examSubmit'?'submitted':'released',...(b.action==='examSubmit'?{submittedBy:scope.uid,submittedAt:now}:{releasedBy:scope.uid,releasedAt:now}),updatedAt:now});
   if(b.action==='examSetResult'&&c)tx.update(cref,{releasedPaperIds:[...new Set([...c.releasedPaperIds,b.examId])],lastPaperId:b.examId,updatedAt:now});return {};
  }
  if(b.action==='examSetResult'&&b.release===false&&['submitted','released'].includes(p.resultStatus)){
   tx.update(ref,{resultStatus:'draft',updatedAt:now});if(c)tx.update(cref,{releasedPaperIds:c.releasedPaperIds.filter(i=>i!==b.examId),lastPaperId:b.examId,updatedAt:now});return {};
  }
  fail('Invalid result action',409);
 });
}
module.exports={examActions:actions,examAction,examTeacherActions:teacherActions,examParentActions:parentActions};
