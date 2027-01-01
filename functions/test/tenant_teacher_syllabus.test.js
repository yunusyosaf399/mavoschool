'use strict';
const {test}=require('node:test');
const assert=require('node:assert/strict');
const {authorizeTeacherTimetable}=require('../tenant_authorization');
const {teacherSyllabusAction}=require('../tenant_teacher_syllabus');
const root='schools/a',uid='teacher-a',staffId='EMP-2026-0001',other='EMP-2026-0002';
const y='y1',year=root+'/academic_years/'+y,plan=root+'/syllabus_classes/c/years/'+y+'/plans/math';
const topic={id:'t1',chapter:'Numbers',topic:'Addition',pages:'1–2',objective:'Add numbers',periods:4,due:'',term:''};
const currentVersion='2026-01-01T00:00:00.000000000Z';
function fixture(){
 const profile=root+'/users/'+uid;
 const map=new Map([
 [root,{status:'active'}],['school_links/'+uid,{schoolId:'a'}],[root+'/members/'+uid,{role:'teacher',active:true}],
 [profile,{role:'teacher',active:true,email:'teacher@example.test',staffId,permissions:{teacher_syllabus:true}}],
 [root+'/staff/'+staffId,{active:true,roleType:'teacher',email:'teacher@example.test'}],
 [year,{title:'2026–2027',start:'2026-01-01',end:'2028-12-31',terms:['First Term'],status:'active'}],
 [root+'/teacher_assignments/a1',{active:true,staffId,classId:'c',subjectId:'math'}],
 [root+'/teacher_assignments/a2',{active:true,staffId:other,classId:'c',subjectId:'math'}],
 [root+'/teacher_assignments/draft',{active:true,staffId,classId:'c',subjectId:'science'}],
 [root+'/classes/c',{active:true,name:'Grade 1'}],[root+'/classes/c/subjects/math',{active:true,name:'Math'}],
 [root+'/classes/c/subjects/science',{active:true,name:'Science'}],
 [plan,{classId:'c',yearId:y,subjectId:'math',published:true,book:'Original book',topics:[topic],updatedAt:currentVersion,privateNotes:'excluded'}],
 [root+'/syllabus_classes/c/years/'+y+'/plans/science',{classId:'c',yearId:y,subjectId:'science',published:false,topics:[topic]}],
 [plan+'/daily_lesson_plans/foreign',{date:'2026-01-01',topicId:'t1',topic:'Addition',periods:1,status:'planned',createdBy:'teacher-b',updatedAt:currentVersion}],
 ['schools/b/syllabus_classes/c/years/'+y+'/plans/math',{published:true,book:'Other school'}],
 ]);
 const ref=path=>({path,id:path.split('/').at(-1),collection:n=>query(path+'/'+n),doc:n=>ref(path+'/'+n)});
 const query=(path,filters=[],cap=Infinity)=>({...ref(path),q:true,filters,cap,where:(k,op,v)=>{assert.equal(op,'==');return query(path,[...filters,[k,v]],cap);},limit:n=>query(path,filters,n),orderBy:()=>query(path,filters,cap)});
 const reads=[],writes=[];
 const snap=p=>({id:p.split('/').at(-1),data:()=>map.get(p)});
 const tx={get:async r=>{
  reads.push(r.path);
  return r.q?{docs:[...map.keys()].filter(p=>p.startsWith(r.path+'/')&&!p.slice(r.path.length+1).includes('/')&&r.filters.every(([k,v])=>map.get(p)[k]===v)).slice(0,r.cap).map(snap)}:snap(r.path);
 },set:(r,d)=>{writes.push(r.path);map.set(r.path,d);},create:(r,d)=>{assert(!map.has(r.path));writes.push(r.path);map.set(r.path,d);},update:(r,d)=>{assert(map.has(r.path));writes.push(r.path);map.set(r.path,{...map.get(r.path),...d});}};
 const db={collection:n=>query(n),runTransaction:async fn=>fn(tx)};
 const authorize=()=>authorizeTeacherTimetable({auth:{verifyIdToken:async()=>({uid,email:'teacher@example.test',email_verified:true})},db,token:'ok',schoolId:'a'});
 const act=(scope,memberAction,values={})=>teacherSyllabusAction(scope,{memberAction,yearId:y,assignmentId:'a1',...values});
 return {map,profile,reads,writes,authorize,act};
}
test('teacher sees assigned published curriculum only, with period-weighted completion',async()=>{
 const f=fixture(),scope=await f.authorize();
 f.map.set(plan+'/progress/current',{completed:[],partial:{t1:50},note:'Teaching',updatedAt:currentVersion});
 const result=await f.act(scope,'teacherSyllabusList');
 assert.deepEqual(result.items.map(x=>[x.assignmentId,x.completion]),[['a1',0.5]]);
 const detail=await f.act(scope,'teacherSyllabusDetail');
 assert.equal(detail.plan.topics[0].objective,'Add numbers');
 assert.equal(detail.progress.updatedAt,currentVersion);
 assert.equal(detail.dailyLessons[0].canFinish,false);
 assert(!Object.hasOwn(detail.plan,'privateNotes'));
 assert(f.reads.every(p=>p.startsWith(root)||p==='school_links/'+uid));
 assert.equal(f.writes.length,0);
});
test('progress changes use original optimistic version and append history atomically',async()=>{
 const f=fixture(),scope=await f.authorize();
 const value={completed:[],partial:{t1:50},note:'Half complete'};
 await f.act(scope,'academicSaveProgress',{itemId:'progress1',value,expectedUpdatedAt:null});
 assert.deepEqual(f.map.get(plan+'/progress/current').partial,{t1:50});
 assert.equal(f.map.get(plan+'/progress_history/progress1').createdBy,uid);
 await assert.rejects(f.act(scope,'academicSaveProgress',{itemId:'progress2',value,expectedUpdatedAt:null}),{status:409});
 const detail=await f.act(scope,'teacherSyllabusDetail');
 await f.act(scope,'academicSaveProgress',{itemId:'progress2',value:{completed:['t1'],partial:{},note:''},expectedUpdatedAt:detail.progress.updatedAt});
 assert.deepEqual(f.map.get(plan+'/progress/current').completed,['t1']);
 assert.equal(f.writes.length,4);
});
test('own daily lesson can be completed and logged once; another teacher cannot finish it',async()=>{
 const f=fixture(),scope=await f.authorize();
 await f.act(scope,'academicCreateDailyLesson',{itemId:'daily1',value:{topicId:'t1',date:'2026-01-01',periods:1,objective:'Teach addition',activities:'Exercises',homework:'Practice'}});
 const d=await f.act(scope,'teacherSyllabusDetail'),row=d.dailyLessons.find(x=>x.id==='daily1');
 assert.equal(row.canFinish,true);
 await assert.rejects(f.act(scope,'academicFinishDailyLesson',{itemId:'foreign',completed:true,expectedUpdatedAt:currentVersion}),{status:403});
 await f.act(scope,'academicFinishDailyLesson',{itemId:'daily1',completed:true,expectedUpdatedAt:row.updatedAt,notes:'Taught'});
 assert.equal(f.map.get(plan+'/daily_lesson_plans/daily1').status,'completed');
 assert.equal(f.map.get(plan+'/lessons/daily1').notes,'Taught');
 await assert.rejects(f.act(scope,'academicFinishDailyLesson',{itemId:'daily1',completed:true,expectedUpdatedAt:row.updatedAt}),{status:409});
});
test('teachers cannot publish, approve revisions, target another assignment or bypass revoked permissions',async()=>{
 const f=fixture(),scope=await f.authorize();
 await assert.rejects(f.act(scope,'academicSavePlan'),{status:403});
 await assert.rejects(f.act(scope,'academicDecideRevision'),{status:403});
 await assert.rejects(f.act(scope,'teacherSyllabusDetail',{classId:'other'}),{status:400});
 await assert.rejects(f.act(scope,'teacherSyllabusDetail',{assignmentId:'a2'}),{status:403});
 await assert.rejects(f.act(scope,'teacherSyllabusDetail',{assignmentId:'draft'}),{status:404});
 await assert.rejects(f.act(scope,'teacherSyllabusDetail',{yearId:'old'}),{status:409});
 f.map.set(root+'/teacher_assignments/a1',{...f.map.get(root+'/teacher_assignments/a1'),active:false});
 await assert.rejects(f.act(scope,'academicLogLesson',{itemId:'x',value:{}}),{status:403});
 f.map.set(f.profile,{...f.map.get(f.profile),permissions:{teacher_classwork:true}});
 await assert.rejects(f.act(scope,'teacherSyllabusList'),{status:403});
 assert.equal(f.writes.length,0);
});
test('teacher can propose a revision without changing published topics',async()=>{
 const f=fixture(),scope=await f.authorize();
 await f.act(scope,'academicProposeRevision',{itemId:'r1',expectedUpdatedAt:currentVersion,value:{after:[{...topic,objective:'New objective'}],reason:'Improve lesson'}});
 assert.equal(f.map.get(plan+'/revisions/r1').status,'pending');
 assert.equal(f.map.get(plan).topics[0].objective,'Add numbers');
 assert.equal(f.writes.length,1);
});
