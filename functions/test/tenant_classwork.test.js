'use strict';
const {test}=require('node:test');
const assert=require('node:assert/strict');
const {academicAction}=require('../tenant_academic');
const {classworkAction}=require('../tenant_classwork');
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

async function setupWork(){
 const f=fixture(),teacher='EMP-2026-0001',student='ST-2026-0001',other='ST-2026-0002';
 f.seed('staff/'+teacher,{active:true,roleType:'teacher',email:'teacher@example.test'});
 f.seed('teacher_assignments/a',{active:true,staffId:teacher,classId:'c',className:'Grade 1',subjectId:'math'});
 for(const i of [student,other])f.seed('students/'+i,{status:'admitted',active:true,classId:'c',enrollmentStartedAt:Timestamp.fromMillis(1),details:{guardian:{email:i===student?'parent@example.test':'other@example.test'}}});
 const req=(action,v={})=>classworkAction(f.scope,{action,...v});
 const value={assignmentId:'a',title:'Exercise 1',kind:'homework',instructions:'Complete page 1',dueDate:'2026-12-22',syllabusCoverage:'Numbers'};
 const {id}=await req('classworkCreate',value);
 const path='classwork/'+id;
 f.m.set('schools/a',{status:'active'});
 function member(uid,role,email,extra,permission){
  f.m.set('school_links/'+uid,{schoolId:'a'});f.seed('members/'+uid,{active:true,role});f.seed('users/'+uid,{role,email,active:true,permissions:{[permission]:true},...extra});
  return authorizeClassworkMember({auth:{verifyIdToken:async()=>({uid,email,email_verified:true})},db:f.db,token:'ok',schoolId:'a',role});
 }
 return {...f,teacher,student,other,req,value,id,path,member};
}
test('classwork creation is unique, scores lock maximum and distinguish blank from zero',async()=>{
 const f=await setupWork();
 await assert.rejects(f.req('classworkCreate',f.value),{status:409});
 await f.req('classworkSaveScores',{workId:f.id,maximum:10,scores:{[f.student]:0}});
 assert.equal(f.get(f.path+'/grade_scores/'+f.student).score,0);assert.equal(f.get(f.path+'/grade_scores/'+f.other),undefined);
 await assert.rejects(f.req('classworkSaveScores',{workId:f.id,maximum:10,scores:{[f.student]:1}}),{status:409});
 await assert.rejects(f.req('classworkSaveScores',{workId:f.id,maximum:20,scores:{[f.other]:5}}),{status:409});
 f.m.set('schools/b/students/ST-2026-0003',{active:true,classId:'c',status:'admitted'});
 await assert.rejects(f.req('classworkSaveScores',{workId:f.id,maximum:10,scores:{[f.other]:5,'ST-2026-0003':1}}),{status:409});
 assert.equal(f.get(f.path+'/grade_scores/'+f.other),undefined);
});
test('parent access checks enrollment and guardian links; reviewed work alone exposes confirmed marks',async()=>{
 const f=await setupWork(),parent=await f.member('parent','parent','parent@example.test',{linkedStudentIds:[f.student]},'parent_exams');
 const self=(action,v={})=>classworkAction(parent,{action,studentId:f.student,workId:f.id,...v},'parent');
 assert.deepEqual((await self('classworkParentChildren')).children,[{id:f.student,name:f.student}]);
 assert.equal((await self('classworkParentList')).items.length,1);
 await assert.rejects(self('classworkParentDetail',{studentId:f.other}),{status:403});
 await self('classworkParentSubmit',{answer:'My answer'});
 await assert.rejects(self('classworkParentSubmit',{answer:'Duplicate'}),{status:409});
 await f.req('classworkSaveScores',{workId:f.id,maximum:10,scores:{[f.student]:8}});
 assert.equal((await self('classworkParentDetail')).grade,null);
 await f.req('classworkReview',{workId:f.id,studentId:f.student,feedback:'Good'});
 assert.equal((await self('classworkParentDetail')).grade.score,8);
 f.seed('students/'+f.student,{...f.get('students/'+f.student),enrollmentStartedAt:Timestamp.fromMillis(Date.now()+100000)});
 await assert.rejects(self('classworkParentDetail'),{status:403});
 f.seed('members/parent',{role:'parent',active:false});await assert.rejects(self('classworkParentList'),{status:403});
});
test('teacher permissions and current assignment are verified; owner route gated',async()=>{
 const f=await setupWork(),teacher=await f.member('teacher','teacher','teacher@example.test',{staffId:f.teacher},'teacher_classwork');
 const self=(action,v={})=>classworkAction(teacher,{action,workId:f.id,...v},'teacher');
 assert.equal((await self('classworkTeacherList')).items.length,1);
 assert.equal((await self('classworkTeacherAssignments')).items.length,1);
 f.seed('academic_years/y',{title:'2026–2027',start:'2026-01-01',end:'2027-01-01'});
 f.seed('syllabus_classes/c/years/y/plans/math',{published:true,topics:[{id:'one',topic:'Addition'}]});
 assert.equal((await self('classworkTeacherTopics',{assignmentId:'a',date:'2026-12-22'})).topics[0].id,'one');
 const register=await self('classworkTeacherRegister');assert.equal(register.roster.length,2);assert.equal(register.submissions,undefined);
 assert.deepEqual((await self('classworkTeacherSubmissions')).submissions,[]);
 f.seed('teacher_assignments/a',{...f.get('teacher_assignments/a'),active:false});
 assert.equal((await self('classworkTeacherList')).items.length,0);
 assert.equal((await self('classworkTeacherAssignments')).items.length,0);
 await assert.rejects(self('classworkTeacherTopics',{assignmentId:'a',date:'2026-12-22'}),{status:403});
 await assert.rejects(self('classworkSaveScores',{maximum:10,scores:{[f.student]:5}}),{status:403});
 await assert.rejects(directoryAction(f.scope,{action:'classworkCreate'},()=>null),{status:403});
});

test('offline homework, assignment and activity marks replay safely without changing locked grades',async()=>{
 const f=await setupWork(),teacher=await f.member('teacher','teacher','teacher@example.test',{staffId:f.teacher},'teacher_classwork');
 for(const kind of ['homework','assignment','activity']){
  const workId=kind==='homework'?f.id:(await f.req('classworkCreate',{...f.value,kind})).id;
  const self=(action,v={})=>classworkAction(teacher,{action,workId,...v},'teacher');
  const first=await self('classworkTeacherRegister'),offlineVersion=first.work.offlineVersion;
  assert.match(offlineVersion,/^[a-f0-9]{64}$/);assert.equal(first.configured,false);
  const save=(scores,maximum=10,ver=offlineVersion)=>self('classworkOfflineSaveScores',{scores,maximum,offlineVersion:ver});
  await assert.rejects(save({[f.student]:0},10,'0'.repeat(64)),{status:409});
  await assert.rejects(self('classworkOfflineSaveScores',{scores:{[f.student]:0},maximum:10}),{status:400});
  assert.equal((await save({[f.student]:0})).saved,1);
  assert.equal((await save({[f.student]:0})).saved,0);
  assert.equal((await self('classworkTeacherRegister')).work.offlineVersion,offlineVersion);
  await assert.rejects(save({[f.student]:1}),{status:409});
  await assert.rejects(save({[f.other]:5},20),{status:409});
  assert.equal((await save({[f.other]:5})).saved,1);
  const path='classwork/'+workId;
  assert.equal(f.get(path+'/grade_scores/'+f.student).score,0);
  assert.equal(f.get(path+'/grade_scores/'+f.other).score,5);
 }
 assert(f.writes.every(p=>p.startsWith(f.root)));
});
test('offline classwork writes reject changed work, transferred students and revoked assignment',async()=>{
 const f=await setupWork(),teacher=await f.member('teacher','teacher','teacher@example.test',{staffId:f.teacher},'teacher_classwork');
 const self=(action,v={})=>classworkAction(teacher,{action,workId:f.id,...v},'teacher');
 const {work}=await self('classworkTeacherRegister');
 const payload={maximum:10,scores:{[f.student]:4},offlineVersion:work.offlineVersion};
 const old=f.get(f.path);
 f.seed(f.path,{...old,instructions:'New instructions'});
 await assert.rejects(self('classworkOfflineSaveScores',payload),{status:409});
 f.seed(f.path,{...old,active:false});
 await assert.rejects(self('classworkOfflineSaveScores',payload),{status:409});
 f.seed(f.path,old);
 const student=f.get('students/'+f.student);
 f.seed('students/'+f.student,{...student,classId:'new-class'});
 await assert.rejects(self('classworkOfflineSaveScores',payload),{status:409});
 f.seed('students/'+f.student,student);
 f.seed('classes/c/subjects/math',{name:'Math',active:false});
 assert.equal((await self('classworkTeacherList')).items.length,0);
 await assert.rejects(self('classworkOfflineSaveScores',payload),{status:409});
 f.seed('classes/c/subjects/math',{name:'Math',active:true});
 f.seed('teacher_assignments/a',{...f.get('teacher_assignments/a'),active:false});
 await assert.rejects(self('classworkOfflineSaveScores',payload),{status:403});
 await assert.rejects(f.req('classworkOfflineSaveScores',{workId:f.id,...payload}),{status:403});
 assert.equal(f.get(f.path+'/grade_scores/'+f.student),undefined);
});
test('downloaded classwork register omits scores of students no longer in the active class',async()=>{
 const f=await setupWork(),teacher=await f.member('teacher','teacher','teacher@example.test',{staffId:f.teacher},'teacher_classwork');
 await f.req('classworkSaveScores',{workId:f.id,maximum:10,scores:{[f.student]:7,[f.other]:9}});
 f.seed('students/'+f.other,{...f.get('students/'+f.other),classId:'new-class'});
 const result=await classworkAction(teacher,{action:'classworkTeacherRegister',workId:f.id},'teacher');
 assert.deepEqual(result.roster.map(r=>r.id),[f.student]);
 assert.deepEqual(result.scores,{[f.student]:{score:7,maximum:10}});
 assert.equal(f.get(f.path+'/grade_scores/'+f.other).score,9);
});
