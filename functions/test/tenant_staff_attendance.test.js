'use strict';
const {test}=require('node:test');
const assert=require('node:assert/strict');
const {tenantStaffAttendance}=require('../tenant_staff_attendance');
const {authorizeTeacherLeave}=require('../tenant_authorization');
const {directoryAction}=require('../tenant_directory');
function fixture(){
 const root='schools/a/',m=new Map(),writes=[],id='EMP-2026-0001',other='EMP-2026-0002';
 const ref=path=>({path,id:path.split('/').at(-1),collection:n=>query(path+'/'+n),doc:n=>ref(path+'/'+n)});
 const query=(path,filters=[],cap=Infinity,from='',after=false,to='\uffff')=>({...ref(path),q:true,filters,cap,from,after,to,where:(k,op,v)=>query(path,[...filters,[k,v]],cap,from,after,to),limit:n=>query(path,filters,n,from,after,to),orderBy:()=>query(path,filters,cap,from,after,to),startAt:n=>query(path,filters,cap,n,false,to),startAfter:n=>query(path,filters,cap,n,true,to),endAt:n=>query(path,filters,cap,from,after,n)});
 const snap=r=>({id:r.id,exists:m.has(r.path),data:()=>m.get(r.path)});
 const tx={get:async r=>r.q?{docs:[...m.keys()].filter(p=>p.startsWith(r.path+'/')&&!p.slice(r.path.length+1).includes('/')&&(r.after?p.split('/').at(-1)>r.from:p.split('/').at(-1)>=r.from)&&p.split('/').at(-1)<=r.to&&r.filters.every(([k,v])=>m.get(p)[k]===v)).sort().slice(0,r.cap).map(p=>snap(ref(p)))}:snap(r),create:(r,d)=>{assert(!m.has(r.path));writes.push(r.path);m.set(r.path,d);},set:(r,d)=>{writes.push(r.path);m.set(r.path,d);},update:(r,d)=>{assert(m.has(r.path));writes.push(r.path);m.set(r.path,{...m.get(r.path),...d});},delete:r=>{writes.push(r.path);m.delete(r.path);}};
 const school=ref('schools/a'),scope={uid:'owner-a',schoolId:'a',runTransaction:async fn=>fn(tx,school)};
 const seed=(p,d)=>m.set(root+p,d),get=p=>m.get(root+p);
 seed('staff/'+id,{active:true,fullName:'Teacher A',roleType:'teacher',staffNo:id,email:'teacher@example.test'});
 seed('staff/'+other,{active:true,fullName:'Teacher B',roleType:'teacher',staffNo:other});
 m.set('schools/a',{status:'active'});m.set('school_links/teacher-a',{schoolId:'a'});
 seed('members/teacher-a',{role:'teacher',active:true});seed('users/teacher-a',{role:'teacher',active:true,email:'teacher@example.test',staffId:id});
 const db={collection:n=>query(n),runTransaction:async fn=>fn(tx)};
 const auth={verifyIdToken:async()=>({uid:'teacher-a',email_verified:true,email:'teacher@example.test'})};
 const date=new Date(Date.now()+5*3600000).toISOString().slice(0,10);
 const request=(action,b={})=>tenantStaffAttendance(scope,{action,date,...b});
 return {root,m,writes,id,other,seed,get,scope,request,date,db,auth};
}
test('staff register uses revisions, preserves inactive history, rejects foreign staff',async()=>{
 const f=fixture(),{request,id,other,date}=f;
 let r=await request('staffAttendanceLoad');assert.equal(r.rows.length,2);
 r=await request('staffAttendanceSave',{revision:0,marks:[{id,status:'present'},{id:other,status:'late'}]});assert.equal(r.revision,1);
 await assert.rejects(request('staffAttendanceSave',{revision:0,marks:[{id,status:'absent'}]}),{status:409});
 f.m.set('schools/b/staff/EMP-2026-0003',{active:true});
 await assert.rejects(request('staffAttendanceSave',{revision:1,marks:[{id:'EMP-2026-0003',status:'present'}]}),{status:409});
 f.seed('staff/'+other,{active:false,roleType:'teacher'});
 r=await request('staffAttendanceLoad');assert.equal(r.rows.find(x=>x.id===other).status,'late');assert.equal(r.rows.find(x=>x.id===other).active,false);
 await request('staffAttendanceSave',{revision:1,marks:[{id,status:'unmarked'}]});
 const report=await request('staffAttendanceAnalytics',{from:date,to:date,role:'all'});
 assert.equal(report.total.late,1);assert.equal(report.total.present,0);assert.equal(report.staff[0].name,'Teacher B');
 assert(f.writes.every(p=>p.startsWith(f.root)));
});
test('teacher self-service uses linked identity; owner approves without automatically marking attendance',async()=>{
 const f=fixture(),{request,date,id,other,db,auth}=f;
 const scope=await authorizeTeacherLeave({auth,db,token:'ok',schoolId:'a'});
 const self=(action,b={})=>tenantStaffAttendance(scope,{action,date,...b},true);
 await self('staffLeaveSubmit',{staffId:other,reason:'Medical appointment'});
 const mine=await self('staffLeaveList');assert.equal(mine.rows[0].staffId,id);
 assert.equal((await request('staffLeaveList',{reviewer:true,pending:true})).rows.length,1);
 await assert.rejects(self('staffLeaveList',{reviewer:true}),{status:403});
 await assert.rejects(self('staffLeaveReview',{staffId:id,decision:'approved',note:''}),{status:403});
 await request('staffLeaveReview',{staffId:id,decision:'approved',note:'Approved'});
 const rows=(await request('staffAttendanceLoad')).rows;
 assert.equal(rows.find(r=>r.id===id).approvedLeave,true);assert.equal(rows.find(r=>r.id===id).status,'unmarked');
 assert.equal((await self('staffLeaveList')).rows[0].status,'approved');
 f.seed('members/teacher-a',{role:'teacher',active:false});
 await assert.rejects(self('staffLeaveList'),{status:403});
 await assert.rejects(authorizeTeacherLeave({auth,db,token:'ok',schoolId:'b'}),{status:403});
});
test('staff attendance owner route remains gated',async()=>{
 const f=fixture();await assert.rejects(directoryAction(f.scope,{action:'staffAttendanceLoad',date:f.date},()=>null),{status:403});
});
