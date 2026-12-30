'use strict';
const {test}=require('node:test');
const assert=require('node:assert/strict');
const {authorizeTeacherTimetable}=require('../tenant_authorization');
const {teacherTimetableAction}=require('../tenant_teacher_timetable');
const root='schools/a',uid='teacher-a',staffId='EMP-2026-0001',other='EMP-2026-0002',year=root+'/academic_years/y1',schedule=year+'/timetable_schedules/s1';
const period={assignmentId:'a1',staffId,classId:'c',className:'Grade 1',subjectId:'math',subject:'Math',weekday:1,startMinute:480,endMinute:540};
function fixture(){
 const profile=root+'/users/'+uid;
 const map=new Map([
 [root,{status:'active'}],['school_links/'+uid,{schoolId:'a'}],[root+'/members/'+uid,{role:'teacher',active:true}],
 [profile,{role:'teacher',active:true,email:'teacher@example.test',staffId,permissions:{teacher_syllabus:true}}],
 [root+'/staff/'+staffId,{active:true,roleType:'teacher',email:'teacher@example.test'}],
 [year,{title:'2026',start:'2026-01-01',end:'2026-12-31',status:'active'}],
 [root+'/academic_years/old',{title:'2025',start:'2025-01-01',end:'2025-12-31',status:'archived'}],
 [year+'/timetable_state/current',{activeId:'s1'}],[schedule,{status:'active',mode:'daily',days:[1,2,3,4,5],fridayEnd:720}],
 [schedule+'/control/current',{revision:2}],[schedule+'/periods/p1',period],
 [schedule+'/periods/p2',{...period,startMinute:720,endMinute:780}],
 [schedule+'/periods/other',{...period,staffId:other,className:'Other teacher'}],
 [root+'/teacher_assignments/a1',{active:true,staffId,classId:'c',subjectId:'math'}],
 [root+'/classes/c',{active:true,name:'Grade 1'}],[root+'/classes/c/subjects/math',{active:true,name:'Math'}],
 [year+'/substitution_assignments/one',{date:'2026-12-01',periodId:'p1',staffId:other,substituteId:staffId,classId:'c',className:'Grade 1',subject:'Math',startMinute:480,endMinute:540,scheduleId:'s1',timetableRevision:2}],
 [year+'/substitution_assignments/stale',{date:'2026-11-01',periodId:'p1',staffId:other,substituteId:staffId,classId:'c',className:'Grade 1',subject:'Math',startMinute:480,endMinute:540,scheduleId:'s1',timetableRevision:1}],
 [year+'/substitution_assignments/other',{date:'2026-12-01',substituteId:other,private:'other teacher'}],
 ['schools/b/academic_years/y1',{status:'active'}],
 ]);
 const ref=path=>({path,id:path.split('/').at(-1),collection:n=>query(path+'/'+n),doc:n=>ref(path+'/'+n)});
 const query=(path,filters=[],cap=Infinity)=>({...ref(path),q:true,filters,cap,where:(k,op,v)=>{assert.equal(op,'==');return query(path,[...filters,[k,v]],cap);},limit:n=>query(path,filters,n)});
 const reads=[];
 const snap=p=>({id:p.split('/').at(-1),data:()=>map.get(p)});
 const tx={get:async r=>{
  reads.push(r.path);
  return r.q?{docs:[...map.keys()].filter(p=>p.startsWith(r.path+'/')&&!p.slice(r.path.length+1).includes('/')&&r.filters.every(([k,v])=>map.get(p)[k]===v)).slice(0,r.cap).map(snap)}:snap(r.path);
 }};
 const db={collection:n=>query(n),runTransaction:async fn=>fn(tx)};
 const authorize=()=>authorizeTeacherTimetable({auth:{verifyIdToken:async()=>({uid,email:'teacher@example.test',email_verified:true})},db,token:'ok',schoolId:'a'});
 const read=(scope,b={})=>teacherTimetableAction(scope,{memberAction:'teacherTimetableRead',...b});
 const substitutions=(scope,b={})=>teacherTimetableAction(scope,{memberAction:'teacherSubstitutionsRead',...b});
 return {map,profile,reads,authorize,read,substitutions};
}
test('personal timetable returns only current assigned periods and daily Friday settings',async()=>{
 const f=fixture(),scope=await f.authorize(),r=await f.read(scope);
 assert.equal(r.staffId,staffId);assert.equal(r.year.id,'y1');
 assert.equal(r.schedule.mode,'daily');assert.equal(r.schedule.fridayEnd,720);
 assert.equal(r.revision,2);assert.deepEqual(r.items.map(p=>p.id),['p1','p2']);
 assert(r.items.every(p=>p.staffId===staffId));
 assert(f.reads.every(p=>p.startsWith(root)||p==='school_links/'+uid));
 f.map.set(root+'/teacher_assignments/a1',{...f.map.get(root+'/teacher_assignments/a1'),active:false});
 assert.deepEqual((await f.read(scope)).items,[]);
});
test('substitution notices are own-only and identify stale schedule revisions',async()=>{
 const f=fixture(),scope=await f.authorize(),r=await f.substitutions(scope,{yearId:'y1'});
 assert.deepEqual(r.items.map(p=>[p.id,p.stale]),[['one',false],['stale',true]]);
 assert(r.items.every(p=>!Object.hasOwn(p,'staffId')&&!Object.hasOwn(p,'substituteId')));
 f.map.set(year+'/timetable_state/current',{activeId:''});
 assert.equal((await f.read(scope)).schedule,null);
 assert((await f.substitutions(scope)).items.every(p=>p.stale));
});
test('teacher permissions and identity are rechecked and arbitrary staff or year targets are rejected',async()=>{
 const f=fixture(),scope=await f.authorize();
 await assert.rejects(f.read(scope,{staffId:other}),{status:400});
 await assert.rejects(f.substitutions(scope,{substituteId:other}),{status:400});
 await assert.rejects(f.read(scope,{yearId:'old'}),{status:409});
 await assert.rejects(f.read(scope,{memberAction:'timetableSave'}),{status:403});
 f.map.set(f.profile,{...f.map.get(f.profile),permissions:{teacher_academics:true}});
 await assert.rejects(f.read(scope),{status:403});
 await assert.rejects(f.authorize(),{status:403});
});
test('legacy weekly schedule and no active schedule remain distinct; ambiguous active years fail',async()=>{
 const f=fixture(),scope=await f.authorize();
 f.map.delete(year+'/timetable_state/current');
 f.map.set(year+'/timetable/p1',{...period,weekday:4});
 const result=await f.read(scope);
 assert.equal(result.schedule.id,'legacy');assert.equal(result.schedule.mode,'weekly');
 assert.equal(result.items[0].weekday,4);
 f.map.set(root+'/academic_years/second',{status:'active'});
 await assert.rejects(f.read(scope),{status:409});
});
