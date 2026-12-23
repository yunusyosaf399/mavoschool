'use strict';
const {test}=require('node:test');
const assert=require('node:assert/strict');
const {academicAction}=require('../tenant_academic');
const {version}=require('../tenant_admission');
const {directoryAction}=require('../tenant_directory');
function fixture(){
 const root='schools/a/',m=new Map(),writes=[];
 const ref=path=>({path,id:path.split('/').at(-1),collection:n=>query(path+'/'+n),doc:n=>ref(path+'/'+n)});
 const query=(path,cap=Infinity)=>({...ref(path),q:true,cap,limit:n=>query(path,n)});
 const snap=r=>({id:r.id,data:()=>m.get(r.path)});
 const tx={get:async r=>r.q?{docs:[...m.keys()].filter(p=>p.startsWith(r.path+'/')&&!p.slice(r.path.length+1).includes('/')).sort().slice(0,r.cap).map(p=>snap(ref(p)))}:snap(r),create:(r,d)=>{assert(!m.has(r.path));writes.push(r.path);m.set(r.path,d);},set:(r,d)=>{writes.push(r.path);m.set(r.path,d);},update:(r,d)=>{writes.push(r.path);m.set(r.path,{...m.get(r.path),...d});},delete:r=>{writes.push(r.path);m.delete(r.path);}};
 const scope={uid:'owner-a',schoolId:'a',runTransaction:async fn=>fn(tx,ref('schools/a'))};
 const seed=(p,d)=>m.set(root+p,d),get=p=>m.get(root+p);
 seed('classes/c',{name:'Grade 1',active:true});seed('classes/c/subjects/math',{name:'Math',active:true});
 const yearId='y1',year={title:'2025–2026',start:'2025-01-01',end:'2026-01-01',status:'active',terms:['First Term','Final Term']};
 const topic={id:'topic1',chapter:'Numbers',topic:'Addition',periods:2,due:'2025-01-05',term:'First Term',pages:'',objective:''};
 const act=(action,b={})=>academicAction(scope,{action,yearId,classId:'c',subjectId:'math',...b});
 const plan='syllabus_classes/c/years/y1/plans/math',yr='academic_years/y1';
 const setup=()=>act('academicSaveYear',{expectedUpdatedAt:null,value:year});
 return {root,m,writes,seed,get,act,scope,year,topic,plan,yr,setup};
}
test('academic year protects calendar, duplicate sessions, dated terms and closing',async()=>{
 const f=fixture();await f.setup();
 await assert.rejects(f.act('academicSaveYear',{yearId:'other',expectedUpdatedAt:null,value:{...f.year,title:'2026–2027',start:'2025-12-01',end:'2026-12-01'}}),{status:409});
 await f.act('academicSaveTerm',{expectedUpdatedAt:null,value:{term:'First Term',startDate:'2025-01-01',endDate:'2025-03-01'}});
 await assert.rejects(f.act('academicSaveTerm',{expectedUpdatedAt:null,value:{term:'Final Term',startDate:'2025-02-01',endDate:'2025-04-01'}}),{status:409});
 await assert.rejects(f.act('academicSaveYear',{expectedUpdatedAt:version(f.get(f.yr).updatedAt),value:{...f.year,status:'archived'}}),{status:409});
 await assert.rejects(f.act('academicSaveYear',{expectedUpdatedAt:version(f.get(f.yr).updatedAt),value:{...f.year,end:'2026-02-01'}}),{status:409});
 assert(f.writes.every(p=>p.startsWith(f.root)));
});
test('published syllabus, progress, lesson and revisions preserve topic identities',async()=>{
 const f=fixture();await f.setup();
 await f.act('academicSavePlan',{expectedUpdatedAt:null,value:{book:'Math',topics:[f.topic],published:true}});
 const v=version(f.get(f.plan).updatedAt);
 await assert.rejects(f.act('academicSavePlan',{expectedUpdatedAt:v,value:{book:'Changed',topics:[f.topic],published:false}}),{status:409});
 await f.act('academicSaveProgress',{expectedUpdatedAt:null,itemId:'p1',value:{completed:[],partial:{topic1:50},note:'Half'}});
 await assert.rejects(f.act('academicSaveProgress',{expectedUpdatedAt:null,itemId:'p2',value:{completed:['topic1'],partial:{}}}),{status:409});
 await f.act('academicLogLesson',{itemId:'l1',value:{topicId:'topic1',date:'2025-01-02',periods:2,notes:'Done'}});
 await f.act('academicProposeRevision',{itemId:'r1',expectedUpdatedAt:v,value:{after:[{...f.topic,topic:'Addition revised'}],reason:'Update'}});
 await f.act('academicDecideRevision',{itemId:'r1',approve:true});
 assert.equal(f.get(f.plan).topics[0].topic,'Addition revised');assert.equal(f.get(f.plan+'/progress/current').partial.topic1,50);
 await assert.rejects(f.act('academicDecideRevision',{itemId:'r1',approve:true}),{status:409});
});
test('copy is draft only, cross-school class is denied, route is gated',async()=>{
 const f=fixture();await f.setup();await f.act('academicSavePlan',{expectedUpdatedAt:null,value:{book:'Math',topics:[f.topic],published:true}});
 await f.act('academicSaveYear',{yearId:'y2',expectedUpdatedAt:null,value:{title:'2026–2027',start:'2026-01-02',end:'2027-01-01',terms:[],status:'planning'}});
 await f.act('academicCopyPlan',{yearId:'y2',sourceYearId:'y1'});
 const copy=f.get('syllabus_classes/c/years/y2/plans/math');assert.equal(copy.published,false);assert.equal(copy.topics[0].due,'');assert.equal(copy.topics[0].term,'');
 assert.equal((await f.act('academicCopyPlan',{yearId:'y2',sourceYearId:'y1'})).copied,false);
 f.m.set('schools/b/classes/foreign',{active:true});
 await assert.rejects(f.act('academicSavePlan',{classId:'foreign',expectedUpdatedAt:null,value:{book:'',topics:[f.topic],published:false}}),{status:409});
 await assert.rejects(directoryAction(f.scope,{action:'academicSaveYear'},()=>null),{status:403});
});

test('daily lesson plan completion creates one teaching log; cancelled and future lessons do not',async()=>{
 const f=fixture();await f.setup();await f.act('academicSavePlan',{expectedUpdatedAt:null,value:{book:'Math',topics:[f.topic],published:true}});
 const data={date:'2025-01-03',topicId:'topic1',objective:'Practice addition',activities:'Examples',homework:'Exercise 1',periods:2};
 await f.act('academicCreateDailyLesson',{itemId:'daily1',value:data});
 const p=f.plan+'/daily_lesson_plans/daily1';
 assert.equal(f.get(p).homework,'Exercise 1');
 await f.act('academicFinishDailyLesson',{itemId:'daily1',expectedUpdatedAt:version(f.get(p).updatedAt),completed:true,notes:'Taught'});
 assert.equal(f.get(p).status,'completed');assert.equal(f.get(f.plan+'/lessons/daily1').notes,'Taught');
 await assert.rejects(f.act('academicFinishDailyLesson',{itemId:'daily1',expectedUpdatedAt:version(f.get(p).updatedAt),completed:true}),{status:409});
 await f.act('academicCreateDailyLesson',{itemId:'daily2',value:data});
 await f.act('academicFinishDailyLesson',{itemId:'daily2',expectedUpdatedAt:version(f.get(f.plan+'/daily_lesson_plans/daily2').updatedAt),completed:false});
 assert.equal(f.get(f.plan+'/lessons/daily2'),undefined);
 await f.act('academicSaveYear',{yearId:'future',expectedUpdatedAt:null,value:{title:'2199–2200',start:'2199-01-01',end:'2200-01-01',terms:[],status:'planning'}});
 await f.act('academicCopyPlan',{yearId:'future',sourceYearId:'y1'});
 const future='syllabus_classes/c/years/future/plans/math',draft=f.get(future);
 await f.act('academicSavePlan',{yearId:'future',expectedUpdatedAt:version(draft.updatedAt),value:{...draft,published:true}});
 await f.act('academicCreateDailyLesson',{yearId:'future',itemId:'future1',value:{...data,date:'2199-01-03'}});
 await assert.rejects(f.act('academicFinishDailyLesson',{yearId:'future',itemId:'future1',expectedUpdatedAt:version(f.get(future+'/daily_lesson_plans/future1').updatedAt),completed:true}),{status:409});
 assert.equal(f.get(future+'/lessons/future1'),undefined);
});

test('formative topic scores are scoped, independent of exam marks, and unique per school date',async()=>{
 const f=fixture(),day=new Date(Date.now()+5*3600000).toISOString().slice(0,10),year=Number(day.slice(0,4));
 await f.act('academicSaveYear',{expectedUpdatedAt:null,value:{...f.year,title:year+'–'+(year+1),start:year+'-01-01',end:(year+1)+'-01-01'}});
 await f.act('academicSavePlan',{expectedUpdatedAt:null,value:{book:'Math',topics:[{...f.topic,due:''}],published:true}});
 const studentId='ST-2026-0001',value={topicId:'topic1',studentId,date:day,score:0,maxMarks:10,studentName:'Forged'};
 f.seed('students/'+studentId,{active:true,status:'admitted',classId:'c',fullName:'Verified Student'});
 await f.act('academicRecordTopicResult',{value});
 const row=f.get(f.plan+'/topic_results/topic1__'+studentId+'__'+day);
 assert.equal(row.studentName,'Verified Student');assert.equal(row.score,0);
 await assert.rejects(f.act('academicRecordTopicResult',{value}),{status:409});
 await assert.rejects(f.act('academicRecordTopicResult',{value:{...value,score:11}}),{status:400});
 f.m.set('schools/b/students/ST-2026-0002',{active:true,status:'admitted',classId:'c'});
 await assert.rejects(f.act('academicRecordTopicResult',{value:{...value,studentId:'ST-2026-0002'}}),{status:409});
 assert(f.writes.every(x=>x.startsWith(f.root)));
 assert(!f.writes.some(x=>x.includes('/examinations/')));
});
