'use strict';
const {test}=require('node:test');
const assert=require('node:assert/strict');
const {attendanceAction}=require('../tenant_attendance');
const {directoryAction}=require('../tenant_directory');
function fixture(){
 const root='schools/a/',m=new Map(),writes=[];
 const ref=(path,filters=[],cap=null)=>({path,filters,cap,collection:n=>ref(path+'/'+n),doc:n=>ref(path+'/'+n),where:(k,op,v)=>{assert.ok(['==','>=','<='].includes(op));return ref(path,[...filters,[k,op,v]],cap);},limit:n=>ref(path,filters,n)});
 const tx={get:async r=>r.cap===null?({data:()=>m.get(r.path)}):({docs:[...m.entries()].filter(([k,v])=>k.startsWith(r.path+'/')&&!k.slice(r.path.length+1).includes('/')&&r.filters.every(([field,op,value])=>op==='=='?v[field]===value:op==='>='?v[field]>=value:v[field]<=value)).slice(0,r.cap).map(([k,v])=>({id:k.split('/').pop(),data:()=>v}))}),set:(r,d,opt)=>{writes.push(r.path);m.set(r.path,opt?.merge?{...m.get(r.path),...d}:d);},delete:r=>{writes.push(r.path);m.delete(r.path);}};
 const scope={uid:'owner-a',schoolId:'a',runTransaction:async fn=>fn(tx,ref('schools/a'))};
 const seed=(p,d)=>m.set(root+p,d),get=p=>m.get(root+p);
 for(const c of ['one','two'])seed('classes/'+c,{name:c,active:true});
 for(const s of ['s1','s2'])seed('students/'+s,{status:'admitted',active:true,classId:'one'});
 for(const s of ['t1','t2'])seed('staff/'+s,{roleType:'teacher',active:true,fullName:s});
 const date='2026-01-01',day='attendance_days/one_20260101';
 const save=(changes,expected)=>attendanceAction(scope,{action:'attendanceSave',classId:'one',date,changes,expected});
 const teacher=(staffId='t1')=>({uid:'teacher-a',schoolId:'a',runTransaction:async fn=>fn(tx,ref('schools/a'),{uid:'teacher-a',role:'teacher',staffId})});
 return {root,m,writes,scope,seed,get,save,date,day,teacher};
}
test('attendance preserves untouched marks, projects parents and retries idempotently',async()=>{
 const f=fixture();
 assert.equal((await f.save({s1:'present',s2:'late'},{s1:'unmarked',s2:'unmarked'})).saved,2);
 assert.equal((await f.save({s1:'absent'},{s1:'present'})).saved,1);
 assert.equal(f.get(f.day+'/marks/s2').status,'late');
 assert.equal(f.get('parent_attendance/s1/days/one_20260101').status,'absent');
 assert.equal((await f.save({s1:'absent'},{s1:'present'})).saved,0);
 assert.equal(f.get(f.day).revision,2);assert(f.writes.every(p=>p.startsWith(f.root)));
});
test('stale marks and foreign or inactive students cannot change attendance',async()=>{
 const f=fixture();await f.save({s1:'present'},{s1:'unmarked'});
 const count=f.writes.length;
 await assert.rejects(f.save({s1:'late'},{s1:'unmarked'}),{status:409});
 f.m.set('schools/b/students/s3',{status:'admitted',active:true,classId:'one'});
 await assert.rejects(f.save({s2:'late',s3:'present'},{s2:'unmarked',s3:'unmarked'}),{status:409});
 f.seed('students/s2',{status:'admitted',active:false,classId:'one'});
 await assert.rejects(f.save({s2:'present'},{s2:'unmarked'}),{status:409});
 assert.equal(f.writes.length,count);
});
test('one class per attendance teacher and one teacher per class; reassignment retains marks',async()=>{
 const f=fixture(),assign=(staffId,classId)=>attendanceAction(f.scope,{action:'attendanceAssignClass',staffId,classId});
 await f.save({s1:'present'},{s1:'unmarked'});
 await assign('t1','one');await assign('t2','two');await assign('t1','two');
 assert.equal(f.get('attendance_class_assignments/one'),undefined);
 assert.equal(f.get('attendance_teacher_links/t2'),undefined);
 assert.equal(f.get('attendance_class_assignments/two').staffId,'t1');
 await attendanceAction(f.scope,{action:'attendanceRemoveClass',classId:'two'});
 assert.equal(f.get('attendance_teacher_links/t1'),undefined);
 assert.equal(f.get(f.day+'/marks/s1').status,'present');
});
test('future dates, invalid statuses and disabled route are rejected',async()=>{
 const f=fixture();await assert.rejects(attendanceAction(f.scope,{action:'attendanceSave',classId:'one',date:'2200-01-01',changes:{s1:'present'},expected:{s1:'unmarked'}}),{status:400});
 await assert.rejects(f.save({s1:'invalid'},{s1:'unmarked'}),{status:400});
 await assert.rejects(directoryAction(f.scope,{action:'attendanceSave',classId:'one'},()=>null),{status:403});
 assert.equal(f.writes.length,0);
});

test('teacher sees only the assigned class safe roster and current marks',async()=>{
 const f=fixture();
 await attendanceAction(f.scope,{action:'attendanceAssignClass',staffId:'t1',classId:'one'});
 f.seed('students/s1',{status:'admitted',active:true,classId:'one',fullName:'Student One',rollNo:'1',guardianName:'Guardian',phone:'private',health:'private'});
 f.seed('students/s2',{status:'admitted',active:true,classId:'two',fullName:'Other class'});
 f.m.set('schools/b/students/s3',{status:'admitted',active:true,classId:'one',fullName:'Other school'});
 await f.save({s1:'present'},{s1:'unmarked'});
 const teacher=f.teacher();
 const a=await attendanceAction(teacher,{action:'attendanceTeacherAssignment'},true);
 assert.equal(a.assignment.classId,'one');
 const r=await attendanceAction(teacher,{action:'attendanceTeacherRegister',classId:'one',date:f.date},true);
 assert.deepEqual(r.students,[{id:'s1',name:'Student One',rollNo:'1',guardianName:'Guardian',classId:'one'}]);
 assert.deepEqual(r.marks,{s1:'present'});
 await assert.rejects(attendanceAction(teacher,{action:'attendanceTeacherRegister',classId:'two',date:f.date},true),{status:403});
});
test('teacher saves expected marks only and reassignment revokes old queued writes',async()=>{
 const f=fixture(),teacher=f.teacher();
 await attendanceAction(f.scope,{action:'attendanceAssignClass',staffId:'t1',classId:'one'});
 const save=(changes,expected)=>attendanceAction(teacher,{action:'attendanceTeacherSave',classId:'one',date:f.date,changes,expected},true);
 assert.equal((await save({s1:'present'},{s1:'unmarked'})).saved,1);
 assert.equal((await save({s1:'present'},{s1:'unmarked'})).saved,0);
 await assert.rejects(save({s1:'late'},{s1:'unmarked'}),{status:409});
 await attendanceAction(f.scope,{action:'attendanceAssignClass',staffId:'t1',classId:'two'});
 const count=f.writes.length;
 await assert.rejects(save({s2:'absent'},{s2:'unmarked'}),{status:403});
 await assert.rejects(attendanceAction(teacher,{action:'attendanceAssignClass',classId:'one',staffId:'t1'},true),{status:400});
 assert.equal(f.writes.length,count);
});

test('daily report counts update atomically for new marks, correction, clear and retry',async()=>{
 const f=fixture();
 await f.save({s1:'present',s2:'late'},{s1:'unmarked',s2:'unmarked'});
 assert.deepEqual(f.get(f.day).reportCounts,{present:1,absent:0,late:1,leave:0,unmarked:0});
 await f.save({s1:'absent',s2:'unmarked'},{s1:'present',s2:'late'});
 assert.deepEqual(f.get(f.day).reportCounts,{present:0,absent:1,late:0,leave:0,unmarked:1});
 assert.equal(f.get(f.day).reportRevision,2);
 await f.save({s2:'unmarked'},{s2:'late'});
 assert.equal(f.get(f.day).reportRevision,2);
});
test('teacher reports restrict class and period, count historical marks, and keep unmarked separate',async()=>{
 const f=fixture();
 await attendanceAction(f.scope,{action:'attendanceAssignClass',staffId:'t1',classId:'one'});
 await f.save({s1:'present',s2:'late'},{s1:'unmarked',s2:'unmarked'});
 f.seed('attendance_days/one_20251231',{classId:'one',date:'2025-12-31'});
 f.seed('attendance_days/one_20251231/marks/s1',{studentId:'s1',classId:'one',date:'2025-12-31',status:'absent'});
 f.seed('attendance_days/two_20260101',{classId:'two',date:f.date});
 f.m.set('schools/b/attendance_days/one_20260101',{classId:'one',date:f.date});
 const report=(period,extra={})=>attendanceAction(f.teacher(),{action:'attendanceTeacherReport',classId:'one',referenceDate:f.date,period,year:2026,month:1,...extra},true);
 const monthly=await report('month');
 assert.deepEqual(monthly.rows,[{date:f.date,total:2,present:1,absent:0,late:1,leave:0}]);
 const all=await report('all');assert.equal(all.rows.length,2);assert.equal(all.rows[0].absent,1);
 f.seed('students/s2',{classId:'two',active:true,status:'admitted'});
 const recent=await report('recent');
 assert.equal(recent.rows.length,7);
 assert.deepEqual(recent.rows[6],{date:f.date,total:1,present:1,absent:0,late:0,leave:0});
 await assert.rejects(report('year',{classId:'two'}),{status:403});
 await assert.rejects(report('month',{month:13}),{status:400});
});
test('legacy day totals are rebuilt from marks on first change',async()=>{
 const f=fixture();
 f.seed(f.day,{classId:'one',date:f.date,revision:1});
 f.seed(f.day+'/marks/s1',{studentId:'s1',classId:'one',date:f.date,status:'late'});
 await f.save({s2:'present'},{s2:'unmarked'});
 assert.deepEqual(f.get(f.day).reportCounts,{present:1,absent:0,late:1,leave:0,unmarked:0});
});
