'use strict';
const {test}=require('node:test');
const assert=require('node:assert/strict');
const {academicAction}=require('../tenant_academic');
const {examAction}=require('../tenant_exams');
const {gradeAction}=require('../tenant_dmc');
const {authorizeClassworkMember}=require('../tenant_authorization');
const {Timestamp}=require('firebase-admin/firestore');
const {version}=require('../tenant_admission');
const {directoryAction}=require('../tenant_directory');
function fixture(){
 const root='schools/a/',m=new Map(),writes=[];
 const ref=path=>({path,id:path.split('/').at(-1),collection:n=>query(path+'/'+n),doc:n=>ref(path+'/'+n)});
 const query=(path,cap=Infinity,filters=[])=>({...ref(path),q:true,cap,filters,limit:n=>query(path,n,filters),where:(k,op,v)=>query(path,cap,[...filters,[k,v,op]])});
 const snap=r=>({id:r.id,data:()=>m.get(r.path)});
 const tx={get:async r=>r.q?{docs:[...m.keys()].filter(p=>p.startsWith(r.path+'/')&&!p.slice(r.path.length+1).includes('/')).filter(p=>r.filters.every(([k,v,op])=>op==='array-contains'?m.get(p)[k]?.includes(v):m.get(p)[k]===v)).sort().slice(0,r.cap).map(p=>snap(ref(p)))}:snap(r),create:(r,d)=>{assert(!m.has(r.path));writes.push(r.path);m.set(r.path,d);},set:(r,d)=>{writes.push(r.path);m.set(r.path,d);},update:(r,d)=>{writes.push(r.path);m.set(r.path,{...m.get(r.path),...d});},delete:r=>{writes.push(r.path);m.delete(r.path);}};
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

test('school grading policy and DMC recompute verified marks, freeze issue and reject stale preview',async()=>{
 const f=await setupExam();f.m.set('schools/a',{name:'School A',phone:'123'});
 const {paperIds:[examId]}=await f.req('examPublish',f.publish);
 await f.req('examSaveMarks',{examId,scores:{[f.student]:80,[f.other]:70},expected:{[f.student]:null,[f.other]:null}});
 await f.req('examSubmit',{examId});await f.req('examSetResult',{examId,release:true});await f.req('examClose',{cycleId:'2025_final'});
 const grade=(action,b={})=>gradeAction(f.scope,{action,...b});
 const policy={name:'Term only',weights:{term:100,first:0,mid:0,final:0,tests:0,homework:0,assignment:0,attendance:0,activities:0},thresholds:[90,80,70,60,50,0]};
 await assert.rejects(grade('gradeCreate',{policyId:'bad',policy:{...policy,weights:{...policy.weights,term:99}},classes:['c']}),{status:409});
 await grade('gradeCreate',{policyId:'p1',policy,classes:['c']});
 const actual={obtained:80,maximum:100};
 const preview={policyId:'p1',policy,percentage:80,grade:'A',subjects:[{subjectId:'math',actual,calculated:80,grade:'A',components:{term:actual}}]};
 const args={cycleId:'2025_final',classId:'c',studentId:f.student,policyId:'p1',start:'2025-11-01',end:'2025-11-20',preview};
 await assert.rejects(grade('issueDmc',{...args,preview:{...preview,percentage:90}}),{status:409});
 const {card}=await grade('issueDmc',args);
 assert.equal(card.percentage,80);assert.equal(card.classPosition,1);assert.equal(card.schoolPosition,1);assert.equal(card.branding.name,'School A');
 await grade('gradeCreate',{policyId:'p2',policy:{...policy,name:'New'},classes:['c']});
 assert.deepEqual((await grade('issueDmc',args)).card,card);
 assert(f.writes.every(x=>x.startsWith(f.root)));
 await assert.rejects(directoryAction(f.scope,{action:'issueDmc'},()=>null),{status:403});
});
test('weighted manual activity evidence cannot replace missing graded scores or change issued DMC',async()=>{
 const f=await setupExam();f.m.set('schools/a',{name:'School A'});
 const {paperIds:[examId]}=await f.req('examPublish',f.publish);
 await f.req('examSaveMarks',{examId,scores:{[f.student]:80,[f.other]:70},expected:{[f.student]:null,[f.other]:null}});
 await f.req('examSubmit',{examId});await f.req('examSetResult',{examId,release:true});await f.req('examClose',{cycleId:'2025_final'});
 const grade=(action,b={})=>gradeAction(f.scope,{action,...b});
 const policy={name:'Weighted',weights:{term:80,first:0,mid:0,final:0,tests:0,homework:20,assignment:0,attendance:0,activities:0},thresholds:[90,80,70,60,50,0]};
 await grade('gradeCreate',{policyId:'p1',policy,classes:['c']});
 const actual={obtained:80,maximum:100},homework={obtained:10,maximum:10};
 const args={cycleId:'2025_final',classId:'c',studentId:f.student,policyId:'p1',start:'2025-11-01',end:'2025-11-20'};
 const preview={policyId:'p1',policy,percentage:84,grade:'A',subjects:[{subjectId:'math',actual,calculated:84,grade:'A',components:{term:actual,homework}}]};
 await assert.rejects(grade('issueDmc',{...args,preview}),{status:409});
 await grade('gradeSaveManual',{...args,scores:{math:{homework}},expected:{}});
 await assert.rejects(grade('gradeSaveManual',{...args,scores:{math:{homework}},expected:{}}),{status:409});
 f.seed('classwork/w',{classId:'c',subject:'Math',active:true,kind:'homework',dueDate:'2025-11-10'});
 f.seed('classwork/w/grade_settings/current',{maximum:10});
 await assert.rejects(grade('issueDmc',{...args,preview}),{status:409});
 f.seed('classwork/w/grade_scores/'+f.student,{studentId:f.student,classId:'c',score:10,maximum:10});
 assert.equal((await grade('issueDmc',{...args,preview})).card.percentage,84);
 await assert.rejects(grade('gradeSaveManual',{...args,scores:{math:{homework}},expected:{math:{homework}}}),{status:409});
});

test('member policy and DMC reads expose only assigned classes and linked child issued snapshots',async()=>{
 const f=await setupExam();f.m.set('schools/a',{name:'School A'});
 const {paperIds:[examId]}=await f.req('examPublish',f.publish);
 await f.req('examSaveMarks',{examId,scores:{[f.student]:80,[f.other]:70},expected:{[f.student]:null,[f.other]:null}});
 await f.req('examSubmit',{examId});await f.req('examSetResult',{examId,release:true});await f.req('examClose',{cycleId:'2025_final'});
 const grade=(action,b={})=>gradeAction(f.scope,{action,...b});
 const policy={name:'Exam only',weights:{term:100,first:0,mid:0,final:0,tests:0,homework:0,assignment:0,attendance:0,activities:0},thresholds:[90,80,70,60,50,0]};
 await grade('gradeCreate',{policyId:'p1',policy,classes:['c']});
 f.seed('grade_class_policies/unassigned',{policyId:'secret',policy});
 const teacher={uid:'teacher',role:'teacher',staffId:'EMP-2026-0001'},parent={uid:'parent',role:'parent',email:'p@example.test',linkedStudentIds:[f.student]};
 const member=(actor,action,b={})=>examAction({...f.scope,uid:actor.uid,runTransaction:fn=>f.scope.runTransaction((tx,s)=>fn(tx,s,actor))},{action,...b},actor.role);
 const policies=(await member(teacher,'examTeacherPolicies')).items;
 assert.equal(policies.length,1);assert.equal(policies[0].policyId,'p1');
 f.seed('students/'+f.student,{...f.get('students/'+f.student),details:{guardian:{email:parent.email}}});
 assert.equal((await member(parent,'examParentDmc',{studentId:f.student})).items.length,0);
 const actual={obtained:80,maximum:100},preview={policyId:'p1',policy,percentage:80,grade:'A',subjects:[{subjectId:'math',actual,calculated:80,grade:'A',components:{term:actual}}]};
 await grade('issueDmc',{cycleId:'2025_final',classId:'c',studentId:f.student,policyId:'p1',start:'2025-11-01',end:'2025-11-20',preview});
 const card=(await member(parent,'examParentDmc',{studentId:f.student})).items[0];
 assert.equal(card.percentage,80);assert.equal(card.photoPath,undefined);assert.equal(card.issuedBy,undefined);
 await assert.rejects(member(parent,'examParentDmc',{studentId:f.other}),{status:403});
 f.seed('teacher_assignments/a',{...f.get('teacher_assignments/a'),active:false});
 assert.deepEqual((await member(teacher,'examTeacherPolicies')).items,[]);
});
