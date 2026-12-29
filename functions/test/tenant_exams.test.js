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

test('closure blocks marks, rescheduling preserves roster and old date, and stale calendar changes fail',async()=>{
 const f=await setupExam(),{req,publish}=f;
 const year=new Date().getUTCFullYear()+1,startDate=year+'-01-01',endDate=year+'-01-20',oldDate=year+'-01-03',newDate=year+'-01-21';
 f.seed(f.yr,{...f.year,title:year+'–'+(year+1),start:startDate,end:year+'-12-31'});
 const {paperIds:[examId]}=await req('examPublish',{...publish,year,startDate,endDate,papers:[{...publish.papers[0],date:oldDate}]});
 const cycleId=year+'_final',cp='exam_term_cycles/'+cycleId,pp='examinations/'+examId;
 const firstVersion=version(f.get(cp).updatedAt);
 await req('examClosure',{cycleId,date:oldDate,reason:'Public holiday',remove:false,expectedUpdatedAt:firstVersion});
 await assert.rejects(req('examClosure',{cycleId,date:oldDate,remove:true,expectedUpdatedAt:'stale'}),{status:409});
 await assert.rejects(req('examSaveMarks',{examId,scores:{[f.student]:5},expected:{[f.student]:null}}),{status:409});
 await assert.rejects(req('examReschedule',{examId,date:oldDate,startMinute:540,endMinute:600,reason:'Holiday',expectedUpdatedAt:version(f.get(pp).updatedAt)}),{status:409});
 const before=f.get(pp).expectedStudentIds;
 await req('examReschedule',{examId,date:newDate,startMinute:540,endMinute:630,reason:'Holiday',expectedUpdatedAt:version(f.get(pp).updatedAt)});
 assert.equal(f.get(pp).examDate,newDate);assert.deepEqual(f.get(pp).expectedStudentIds,before);
 assert.equal(f.get(pp).rescheduleHistory[0].previousDate,oldDate);assert.equal(f.get(cp).slots['c__'+oldDate],undefined);
 assert.equal(f.get(cp).slots['c__'+newDate],examId);assert.equal(f.get(cp).endDate,newDate);
 await req('examSaveMarks',{examId,scores:{[f.student]:5},expected:{[f.student]:null}});
 await assert.rejects(req('examClosure',{cycleId,date:newDate,reason:'Late closure',remove:false,expectedUpdatedAt:version(f.get(cp).updatedAt)}),{status:409});
 await assert.rejects(req('examReschedule',{examId,date:year+'-01-22',startMinute:540,endMinute:600,reason:'Change',expectedUpdatedAt:version(f.get(pp).updatedAt)}),{status:409});
 await req('examClosure',{cycleId,date:oldDate,remove:true,expectedUpdatedAt:version(f.get(cp).updatedAt)});
 assert.equal(f.get(pp).examDate,newDate);
});
test('archive and restore a class test without losing recorded marks; term archive forbidden',async()=>{
 const f=await setupExam(),{req,publish}=f;
 const {paperIds:[examId]}=await req('examPublish',{...publish,kind:'test',category:'Monthly Test'});
 const p='examinations/'+examId;
 await req('examSaveMarks',{examId,scores:{[f.student]:4},expected:{[f.student]:null}});
 await req('examSetActive',{examId,active:false,expectedUpdatedAt:version(f.get(p).updatedAt)});
 await assert.rejects(req('examSaveMarks',{examId,scores:{[f.other]:5},expected:{[f.other]:null}}),{status:409});
 await req('examSetActive',{examId,active:true,expectedUpdatedAt:version(f.get(p).updatedAt)});
 assert.equal(f.get(p+'/marks/'+f.student).score,4);
 const {paperIds:[term]}=await req('examPublish',publish);
 await assert.rejects(req('examSetActive',{examId:term,active:false,expectedUpdatedAt:version(f.get('examinations/'+term).updatedAt)}),{status:409});
});

test('verified teacher marks are locked, only assigned papers can be accessed, and release remains owner-only',async()=>{
 const f=await setupExam(),{req,publish}=f;
 const {paperIds:[examId]}=await req('examPublish',publish);
 const actor={uid:'teacher',role:'teacher',staffId:'EMP-2026-0001'};
 const teacher={...f.scope,uid:actor.uid,runTransaction:fn=>f.scope.runTransaction((tx,s)=>fn(tx,s,actor))};
 const self=(action,v={})=>examAction(teacher,{action,examId,...v},'teacher');
 assert.equal((await self('examTeacherList')).items.length,1);
 assert.equal((await self('examTeacherRegister')).paper.expectedStudentIds.length,2);
 await self('examSaveMarks',{scores:{[f.student]:0},expected:{[f.student]:null}});
 await assert.rejects(self('examSaveMarks',{scores:{[f.student]:1},expected:{[f.student]:0}}),{status:409});
 await self('examSaveMarks',{scores:{[f.other]:5},expected:{[f.other]:null}});
 await assert.rejects(self('examSubmit',{expectedScores:{[f.student]:1,[f.other]:5}}),{status:409});
 await self('examSubmit',{expectedScores:{[f.student]:0,[f.other]:5}});
 await assert.rejects(self('examSetResult',{release:true}),{status:403});
 await assert.rejects(self('examPublish',publish),{status:403});
 f.seed('teacher_assignments/a',{...f.get('teacher_assignments/a'),active:false});
 await assert.rejects(self('examTeacherRegister'),{status:403});
 assert.equal((await self('examTeacherList')).items.length,0);
});
test('parent receives only linked child marks after term declaration and never the roster',async()=>{
 const f=await setupExam(),{req,publish}=f;
 const {paperIds:[examId]}=await req('examPublish',publish);
 f.seed('students/'+f.student,{...f.get('students/'+f.student),details:{guardian:{email:'parent@example.test'}}});
 const actor={uid:'parent',role:'parent',email:'parent@example.test',linkedStudentIds:[f.student]};
 const parent={...f.scope,uid:actor.uid,runTransaction:fn=>f.scope.runTransaction((tx,s)=>fn(tx,s,actor))};
 const self=(action,v={})=>examAction(parent,{action,studentId:f.student,...v},'parent');
 assert.equal((await self('examParentChildren')).children.length,1);
 await assert.rejects(self('examParentResults',{studentId:f.other}),{status:403});
 await req('examSaveMarks',{examId,scores:{[f.student]:8,[f.other]:9},expected:{[f.student]:null,[f.other]:null}});
 await req('examSubmit',{examId});await req('examSetResult',{examId,release:true});
 assert.equal((await self('examParentResults')).items.length,0);
 await req('examClose',{cycleId:'2025_final'});
 const items=(await self('examParentResults')).items;
 assert.equal(items.length,1);assert.equal(items[0].score,8);assert.equal(items[0].rosterSnapshot,undefined);
 f.seed('students/'+f.student,{...f.get('students/'+f.student),details:{guardian:{email:'changed@example.test'}}});
 await assert.rejects(self('examParentResults'),{status:403});
});

test('academic permission is independent of classwork permission; teacher-created tests require own active assignment',async()=>{
 const f=await setupExam(),uid='teacher-a',email='teacher@example.test',staffId='EMP-2026-0001';
 f.m.set('schools/a',{status:'active'});f.m.set('school_links/'+uid,{schoolId:'a'});
 f.seed('members/'+uid,{role:'teacher',active:true});
 f.seed('staff/'+staffId,{active:true,roleType:'teacher',email});
 const profile={role:'teacher',active:true,email,staffId,permissions:{teacher_classwork:true}};
 f.seed('users/'+uid,profile);
 const auth={verifyIdToken:async()=>({uid,email,email_verified:true})};
 const authorize=()=>authorizeClassworkMember({auth,db:f.db,token:'ok',schoolId:'a',role:'teacher',examination:true});
 await assert.rejects(authorize(),{status:403});
 f.seed('users/'+uid,{...profile,permissions:{teacher_academics:true}});
 const scope=await authorize();
 const self=(action,v={})=>examAction(scope,{action,...v},'teacher');
 assert.equal((await self('examTeacherAssignments')).items.length,1);
 const {paperIds:[examId]}=await self('examPublish',{...f.publish,kind:'test',category:'Monthly Test',year:null});
 assert.equal(f.get('examinations/'+examId).academicYear,2025);
 const list=(await self('examTeacherList')).items;assert.equal(list.length,1);assert.equal(list[0].rosterSnapshot,undefined);
 const otherStaff='EMP-2026-0002';f.seed('staff/'+otherStaff,{active:true,roleType:'teacher'});
 f.seed('teacher_assignments/other',{...f.get('teacher_assignments/a'),staffId:otherStaff});
 await assert.rejects(self('examPublish',{...f.publish,kind:'test',category:'Weekly Test',papers:[{...f.publish.papers[0],assignmentId:'other'}]}),{status:403});
 f.seed('users/'+uid,{...profile,permissions:{teacher_academics:false}});
 await assert.rejects(self('examTeacherList'),{status:403});
});

test('inactive class or subject revokes teacher register and listing even with stale assignment',async()=>{
 const f=await setupExam();
 const {paperIds:[examId]}=await f.req('examPublish',f.publish);
 const actor={uid:'teacher',role:'teacher',staffId:'EMP-2026-0001'};
 const teacher={...f.scope,uid:actor.uid,runTransaction:fn=>f.scope.runTransaction((tx,s)=>fn(tx,s,actor))};
 const self=(action,v={})=>examAction(teacher,{action,examId,...v},'teacher');
 assert.equal((await self('examTeacherList')).items.length,1);
 f.seed('classes/c/subjects/math',{name:'Math',active:false});
 assert.equal((await self('examTeacherList')).items.length,0);
 await assert.rejects(self('examTeacherRegister'),{status:403});
 await assert.rejects(self('examTeacherTopics',{assignmentId:'a',date:'2025-11-03'}),{status:403});
 await assert.rejects(self('examSaveMarks',{scores:{[f.student]:8},expected:{[f.student]:null}}),{status:403});
 assert.equal(f.get('examinations/'+examId+'/marks/'+f.student),undefined);
});

test('offline exam replay is bound to the paper definition and cannot replace saved marks',async()=>{
 const f=await setupExam();
 const {paperIds:[examId]}=await f.req('examPublish',f.publish);
 const actor={uid:'teacher',role:'teacher',staffId:'EMP-2026-0001'};
 const teacher={...f.scope,uid:actor.uid,runTransaction:fn=>f.scope.runTransaction((tx,s)=>fn(tx,s,actor))};
 const self=(action,v={})=>examAction(teacher,{action,examId,...v},'teacher');
 const register=await self('examTeacherRegister'),offlineVersion=register.paper.offlineVersion;
 assert.match(offlineVersion,/^[a-f0-9]{64}$/);
 const save=(scores,expected,ver=offlineVersion)=>self('examOfflineSaveMarks',{scores,expected,offlineVersion:ver});
 await assert.rejects(save({[f.student]:8},{[f.student]:null},'0'.repeat(64)),{status:409});
 await assert.rejects(save({[f.student]:8},{[f.student]:0}),{status:400});
 assert.equal((await save({[f.student]:0},{[f.student]:null})).saved,1);
 assert.equal((await save({[f.student]:0},{[f.student]:null})).saved,0);
 assert.equal((await self('examTeacherRegister')).paper.offlineVersion,offlineVersion);
 await assert.rejects(save({[f.student]:1},{[f.student]:null}),{status:409});
 const path='examinations/'+examId;
 f.seed(path,{...f.get(path),maxMarks:90});
 await assert.rejects(save({[f.other]:5},{[f.other]:null}),{status:409});
 f.seed(path,{...f.get(path),maxMarks:100});
 await save({[f.other]:5},{[f.other]:null});
 await self('examSubmit',{expectedScores:{[f.student]:0,[f.other]:5}});
 await assert.rejects(save({[f.other]:5},{[f.other]:null}),{status:409});
 assert.equal(f.get(path+'/marks/'+f.student).score,0);
});
test('offline class test uploads require current teacher assignment and cannot be invoked by owners',async()=>{
 const f=await setupExam();
 const {paperIds:[examId]}=await f.req('examPublish',{...f.publish,kind:'test',category:'Monthly Test'});
 const actor={uid:'teacher',role:'teacher',staffId:'EMP-2026-0001'};
 const teacher={...f.scope,uid:actor.uid,runTransaction:fn=>f.scope.runTransaction((tx,s)=>fn(tx,s,actor))};
 const self=(action,v={})=>examAction(teacher,{action,examId,...v},'teacher');
 const {paper}=await self('examTeacherRegister');
 const payload={examId,offlineVersion:paper.offlineVersion,scores:{[f.student]:7},expected:{[f.student]:null}};
 await assert.rejects(f.req('examOfflineSaveMarks',payload),{status:403});
 f.seed('teacher_assignments/a',{...f.get('teacher_assignments/a'),active:false});
 await assert.rejects(self('examOfflineSaveMarks',payload),{status:403});
 f.seed('teacher_assignments/a',{...f.get('teacher_assignments/a'),active:true});
 assert.equal((await self('examOfflineSaveMarks',payload)).saved,1);
});
