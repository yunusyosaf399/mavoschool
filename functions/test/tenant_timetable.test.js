'use strict';
const {test}=require('node:test');
const assert=require('node:assert/strict');
const {academicAction}=require('../tenant_academic');
const {timetableAction}=require('../tenant_timetable');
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

async function setup(){
 const f=fixture();await f.setup();
 const a='EMP-2026-0001',b='EMP-2026-0002',c='EMP-2026-0003';
 for(const sid of [a,b,c])f.seed('staff/'+sid,{active:true,roleType:'teacher'});
 f.seed('classes/d',{name:'Grade 2',active:true});f.seed('classes/d/subjects/math',{name:'Math',active:true});
 for(const [sid,cid,aid] of [[a,'c','a1'],[b,'d','a2'],[a,'d','a3']])f.seed('teacher_assignments/'+aid,{staffId:sid,classId:cid,subjectId:'math',className:cid,active:true});
 const request=(action,v={})=>timetableAction(f.scope,{action,yearId:'y1',scheduleId:'sch1',...v});
 await request('timetableCreate',{value:{mode:'daily',days:[1,2,3,4,5],fridayEnd:720}});
 const period=(aid='a1',sid=a,cid='c',start=480,end=540)=>({assignmentId:aid,staffId:sid,classId:cid,subjectId:'math',weekday:1,startMinute:start,endMinute:end});
 const root=f.yr+'/timetable_schedules/sch1';
 return {...f,a,b,c,request,period,root};
}
test('daily and weekly timetable keeps versioned archive and rejects overlaps and foreign assignments',async()=>{
 const f=await setup();
 await f.request('timetableSave',{itemId:'p1',expectedUpdatedAt:null,value:f.period()});
 await assert.rejects(f.request('timetableSave',{itemId:'p2',expectedUpdatedAt:null,value:f.period('a3',f.a,'d')}),{status:409});
 await assert.rejects(f.request('timetableSave',{itemId:'p2',expectedUpdatedAt:null,value:{...f.period(),assignmentId:'foreign'}}),{status:409});
 await f.request('timetableAddDraft',{expectedRevision:1,entries:[{id:'p2',value:f.period('a2',f.b,'d')}]});
 await assert.rejects(f.request('timetableAddDraft',{expectedRevision:1,entries:[{id:'p3',value:f.period('a2',f.b,'d',600,660)}]}),{status:409});
 await f.request('timetableArchive');
 await f.request('timetableCreate',{scheduleId:'sch2',value:{mode:'weekly',days:[1,2,3,4,5,6],fridayEnd:0}});
 assert.equal(f.get(f.root).status,'archived');assert.equal(f.get(f.root+'/periods/p1').staffId,f.a);
 assert(f.writes.every(x=>x.startsWith(f.root.split('academic_years')[0])||x.startsWith('schools/a/')));
});
test('coverage verifies approved leave, authoritative periods, Friday cutoff and substitute availability',async()=>{
 const f=await setup();
 await f.request('timetableSave',{itemId:'p1',expectedUpdatedAt:null,value:f.period()});
 await f.request('timetableSave',{itemId:'p2',expectedUpdatedAt:null,value:f.period('a2',f.b,'d')});
 await f.request('timetableSave',{itemId:'p3',expectedUpdatedAt:null,value:f.period('a1',f.a,'c',720,780)});
 const day='2025-01-03';f.seed('teacher_leave_days/'+day,{approvedStaffIds:[f.a]});
 const b={date:day,timetableRevision:3,expectedRevision:0,expectedApproved:[f.a],absent:[],covers:[{periodId:'p1',substituteId:f.c,startMinute:0}]};
 await assert.rejects(f.request('timetableSaveCoverage',{...b,expectedApproved:[]}),{status:409});
 await assert.rejects(f.request('timetableSaveCoverage',{...b,covers:[{periodId:'p1',substituteId:f.b}]}),{status:409});
 await assert.rejects(f.request('timetableSaveCoverage',{...b,covers:[{periodId:'p3',substituteId:f.c}]}),{status:409});
 await f.request('timetableSaveCoverage',b);
 assert.equal(f.get(f.yr+'/substitution_days/'+day).covers[0].startMinute,480);
 assert.equal(f.get(f.yr+'/substitution_assignments/'+day+'_p1').substituteId,f.c);
 await f.request('timetableSaveCoverage',{...b,expectedRevision:1,covers:[]});
 assert.equal(f.get(f.yr+'/substitution_assignments/'+day+'_p1'),undefined);
});
test('timetable route is disabled until opt-in',async()=>{const f=await setup();await assert.rejects(directoryAction(f.scope,{action:'timetableCreate'},()=>null),{status:403});});
