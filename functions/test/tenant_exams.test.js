'use strict';
const {test}=require('node:test');
const assert=require('node:assert/strict');
const {academicAction}=require('../tenant_academic');
const {examAction}=require('../tenant_exams');
const {authorizeClassworkMember}=require('../tenant_authorization');
const {Timestamp}=require('firebase-admin/firestore');
const {version}=require('../tenant_admission');
const {directoryAction}=require('../tenant_directory');
function fixture(){
 const root='schools/a/',m=new Map(),writes=[];
 const ref=path=>({path,id:path.split('/').at(-1),collection:n=>query(path+'/'+n),doc:n=>ref(path+'/'+n)});
 const query=(path,cap=Infinity,filters=[])=>({...ref(path),q:true,cap,filters,limit:n=>query(path,n,filters),where:(k,op,v)=>query(path,cap,[...filters,[k,v]])});
 const snap=r=>({id:r.id,data:()=>m.get(r.path)});
 const tx={get:async r=>r.q?{docs:[...m.keys()].filter(p=>p.startsWith(r.path+'/')&&!p.slice(r.path.length+1).includes('/')).filter(p=>r.filters.every(([k,v])=>m.get(p)[k]===v)).sort().slice(0,r.cap).map(p=>snap(ref(p)))}:snap(r),create:(r,d)=>{assert(!m.has(r.path));writes.push(r.path);m.set(r.path,d);},set:(r,d)=>{writes.push(r.path);m.set(r.path,d);},update:(r,d)=>{writes.push(r.path);m.set(r.path,{...m.get(r.path),...d});},delete:r=>{writes.push(r.path);m.delete(r.path);}};
 const scope={uid:'owner-a',schoolId:'a',runTransaction:async fn=>fn(tx,ref('schools/a'))};
 const seed=(p,d)=>m.set(root+p,d),get=p=>m.get(root+p);
 seed('classes/c',{name:'Grade 1',active:true});seed('classes/c/subjects/math',{name:'Math',active:true});
 const yearId='y1',year={title:'2025–2026',start:'2025-01-01',end:'2026-01-01',status:'active',terms:['First Term','Final Term']};
 const topic={id:'topic1',chapter:'Numbers',topic:'Addition',periods:2,due:'2025-01-05',term:'First Term',pages:'',objective:''};
 const act=(action,b={})=>academicAction(scope,{action,yearId,classId:'c',subjectId:'math',...b});
 const plan='syllabus_classes/c/years/y1/plans/math',yr='academic_years/y1';
 const setup=()=>act('academicSaveYear',{expectedUpdatedAt:null,value:year});
 return {root,m,writes,seed,get,act,scope,year,topic,plan,yr,setup,db:{collection:n=>query(n),runTransaction:async fn=>fn(tx)}};
}


async function setupExam(){
 const f=fixture();await f.setup();
 const student='ST-2026-0001',other='ST-2026-0002',teacher='EMP-2026-0001';
 f.seed('staff/'+teacher,{active:true,roleType:'teacher'});f.seed('teacher_assignments/a',{active:true,staffId:teacher,classId:'c',className:'Grade 1',subjectId:'math'});
 for(const i of [student,other])f.seed('students/'+i,{active:true,status:'admitted',classId:'c',fullName:i});
 const req=(action,v={})=>examAction(f.scope,{action,...v});
 const publish={kind:'term',year:2025,category:'Final Term',title:'Final Term',startDate:'2025-11-01',endDate:'2025-11-20',skipSunday:false,excludedDates:{},plannedClassIds:['c'],expectedUpdatedAt:null,papers:[{assignmentId:'a',date:'2025-11-03',type:'Theory',maxMarks:100,startMinute:540,durationMinutes:60}]};
 return {...f,student,other,req,publish};
}
test('term scheduling freezes roster, validates complete marks, releases and closes atomically',async()=>{
 const f=await setupExam(),{student,other,req,publish}=f;
 const {paperIds:[examId]}=await req('examPublish',publish);
 assert.equal(f.get('examinations/'+examId).expectedStudentIds.length,2);
 await assert.rejects(req('examClose',{cycleId:'2025_final'}),{status:409});
 await req('examSaveMarks',{examId,scores:{[student]:0},expected:{[student]:null}});
 await assert.rejects(req('examSubmit',{examId}),{status:409});
 await assert.rejects(req('examSaveMarks',{examId,scores:{[student]:2},expected:{[student]:null}}),{status:409});
 await req('examSaveMarks',{examId,scores:{[other]:80},expected:{[other]:null}});
 await req('examSubmit',{examId});await req('examSetResult',{examId,release:true});
 await req('examClose',{cycleId:'2025_final'});
 assert.equal(f.get('exam_term_cycles/2025_final').status,'closed');
 await assert.rejects(req('examSetResult',{examId,release:false}),{status:409});
 assert(f.writes.every(x=>x.startsWith(f.root)));
});
test('draft versions and class test duplicate protection; foreign assignments rejected',async()=>{
 const f=await setupExam(),{req,publish}=f;
 const value={...publish,classSchedules:{c:{papers:publish.papers,pendingDates:[]}}};
 await req('examSaveDraft',{year:2025,category:'Final Term',expectedUpdatedAt:null,value});
 await assert.rejects(req('examPublish',publish),{status:409});
 const expectedUpdatedAt=version(f.get('exam_term_drafts/2025_final').updatedAt);
 await req('examDiscardDraft',{year:2025,category:'Final Term',expectedUpdatedAt});
 const test={...publish,kind:'test',category:'Monthly Test'};
 await req('examPublish',test);await assert.rejects(req('examPublish',test),{status:409});
 await assert.rejects(req('examPublish',{...publish,papers:[{...publish.papers[0],assignmentId:'foreign'}]}),{status:409});
 await assert.rejects(directoryAction(f.scope,{action:'examPublish'},()=>null),{status:403});
});
test('release independently verifies actual marks and blocks future submission',async()=>{
 const f=await setupExam(),{req,publish}=f;
 const {paperIds:[examId]}=await req('examPublish',publish);
 await req('examSaveMarks',{examId,scores:{[f.student]:4,[f.other]:5},expected:{[f.student]:null,[f.other]:null}});
 await req('examSubmit',{examId});
 f.m.delete(f.root+'examinations/'+examId+'/marks/'+f.student);
 await assert.rejects(req('examSetResult',{examId,release:true}),{status:409});
 assert.equal(f.get('examinations/'+examId).resultStatus,'submitted');
});
