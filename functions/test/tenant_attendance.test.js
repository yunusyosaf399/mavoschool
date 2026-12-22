'use strict';
const {test}=require('node:test');
const assert=require('node:assert/strict');
const {attendanceAction}=require('../tenant_attendance');
const {directoryAction}=require('../tenant_directory');
function fixture(){
 const root='schools/a/',m=new Map(),writes=[];
 const ref=path=>({path,collection:n=>ref(path+'/'+n),doc:n=>ref(path+'/'+n)});
 const tx={get:async r=>({data:()=>m.get(r.path)}),set:(r,d,opt)=>{writes.push(r.path);m.set(r.path,opt?.merge?{...m.get(r.path),...d}:d);},delete:r=>{writes.push(r.path);m.delete(r.path);}};
 const scope={uid:'owner-a',schoolId:'a',runTransaction:async fn=>fn(tx,ref('schools/a'))};
 const seed=(p,d)=>m.set(root+p,d),get=p=>m.get(root+p);
 for(const c of ['one','two'])seed('classes/'+c,{name:c,active:true});
 for(const s of ['s1','s2'])seed('students/'+s,{status:'admitted',active:true,classId:'one'});
 for(const s of ['t1','t2'])seed('staff/'+s,{roleType:'teacher',active:true,fullName:s});
 const date='2026-01-01',day='attendance_days/one_20260101';
 const save=(changes,expected)=>attendanceAction(scope,{action:'attendanceSave',classId:'one',date,changes,expected});
 return {root,m,writes,scope,seed,get,save,date,day};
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
