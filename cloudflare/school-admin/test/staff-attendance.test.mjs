import test from 'node:test';
import assert from 'node:assert/strict';
import {staffAction} from '../src/staff-attendance.js';
import {OWNER} from '../src/policy.js';
import {schoolDate} from '../src/leave.js';
const date=schoolDate();
function fixture(){
 const docs=new Map();
 let writes=0;
 function set(path,data){docs.set(path,{path,data,version:'v'+(++writes)});}
 set('users/'+OWNER,{role:'owner',active:true});
 set('users/p',{role:'principal',active:true});
 set('users/t',{role:'teacher',active:true,staffId:'t1'});
 set('users/o',{role:'clerk',active:true,email:'office@example.test'});
 set('users/parent',{role:'parent',active:true,staffId:'foreign'});
 set('staff/t1',{active:true,roleType:'teacher',fullName:'Teacher',staffNo:'T1'});
 set('staff/o1',{active:true,roleType:'office',fullName:'Office',staffNo:'O1',email:'office@example.test'});
 const db={get:async p=>docs.get(p),batchGet:async paths=>new Map(paths.filter(p=>docs.has(p)).map(p=>[p,docs.get(p)])),
  queryAll:async (c,k,v)=>[...docs.values()].filter(r=>r.path.split('/').length===2&&r.path.startsWith(c+'/')&&r.data[k]===v),
  list:async p=>({rows:[...docs.values()].filter(r=>r.path.startsWith(p+'/')&&r.path.split('/').length===p.split('/').length+1),cursor:''}),
  write:(path,data,version,mask)=>({path,data,version,mask}),remove:(path,version)=>({path,version,remove:true}),
  transaction:async fn=>{const out=await fn('tx');for(const w of out.writes){if(w.remove)docs.delete(w.path);else set(w.path,w.mask?{...docs.get(w.path)?.data,...w.data}:w.data);}return out.result;}};
 return {db,docs,set};
}
test('owner/principal staff register protects private staff, revision conflicts and approved leave',async()=>{
 const f=fixture(),load={action:'staffAttendanceLoad',date};
 await assert.rejects(staffAction(f.db,'t',load),e=>e.status===403);
 assert.equal((await staffAction(f.db,'p',load)).rows.length,2);
 const save={action:'staffAttendanceSave',date,revision:0,marks:[{id:'o1',status:'present'}]};
 assert.equal((await staffAction(f.db,OWNER,save)).revision,1);
 await assert.rejects(staffAction(f.db,'p',save),e=>e.status===409);
 await assert.rejects(staffAction(f.db,'p',{...save,revision:1,marks:[{id:'missing',status:'present'}]}),e=>e.status===409);
 await assert.rejects(staffAction(f.db,'parent',{...save,revision:1}),e=>e.status===403);
 const r=await staffAction(f.db,'p',load);
 assert.equal(r.rows.find(x=>x.id==='o1').status,'present');
 assert.equal(r.rows.find(x=>x.id==='t1').status,'unmarked');
 f.set('staff/o1',{active:false,roleType:'office'});
 assert.equal((await staffAction(f.db,'p',load)).rows.find(x=>x.id==='o1').active,false);
});
test('linked staff request atomically creates private request and durable notification; principal approves',async()=>{
 const f=fixture(),submit={action:'staffLeaveSubmit',date,reason:'Private family appointment'};
 await assert.rejects(staffAction(f.db,'parent',submit),e=>e.status===403);
 f.set('users/parent',{role:'parent',active:true,staffId:'o1',removed:true});
 await assert.rejects(staffAction(f.db,'o',submit),e=>e.status===403);
 await assert.rejects(staffAction(f.db,'p',{action:'staffLinkAccount',userId:'o',staffId:'o1'}),e=>e.status===403);
 await staffAction(f.db,OWNER,{action:'staffLinkAccount',userId:'o',staffId:'o1'});
 await staffAction(f.db,'o',submit);
 assert.equal((await staffAction(f.db,'o',submit)).existing,true);
 const pending=await staffAction(f.db,'p',{action:'staffLeaveList',date,reviewer:true,pending:true});
 assert.equal(pending.rows.length,1);
 const events=()=>[...f.docs.values()].filter(r=>r.path.startsWith('school_leave_events/'));
 assert.equal(events().length,1);assert.equal(events()[0].data.reason,undefined);
 assert.equal((await staffAction(f.db,'t',{action:'staffLeaveList',date})).rows.length,0);
 await assert.rejects(staffAction(f.db,'t',{action:'staffLeaveReview',date,staffId:'o1',decision:'approved',note:''}),e=>e.status===403);
 await staffAction(f.db,'p',{action:'staffLeaveReview',date,staffId:'o1',decision:'approved',note:'Approved'});
 assert.equal(events().length,2);
 assert.equal((await staffAction(f.db,'p',{action:'staffLeaveList',date,reviewer:true,pending:true})).rows.length,0);
 assert.equal((await staffAction(f.db,'o',{action:'staffLeaveList',date})).rows[0].status,'approved');
 const roster=await staffAction(f.db,OWNER,{action:'staffAttendanceLoad',date});
 const office=roster.rows.find(x=>x.id==='o1');assert.equal(office.approvedLeave,true);assert.equal(office.status,'unmarked');
});
test('staff linking requires matching email, prevents duplicate link and does not change role',async()=>{
 const f=fixture();
 f.set('users/o2',{role:'accountant',active:true,email:'office@example.test'});
 await staffAction(f.db,OWNER,{action:'staffLinkAccount',userId:'o',staffId:'o1'});
 await assert.rejects(staffAction(f.db,OWNER,{action:'staffLinkAccount',userId:'o2',staffId:'o1'}),e=>e.status===409);
 assert.equal(f.docs.get('users/o').data.role,'clerk');
});

test('staff analytics counts only saved marks, includes historical staff and filters role',async()=>{
 const f=fixture(),day1='2026-01-01',day2='2026-01-02';
 f.set('staff_attendance_days/'+day1,{date:day1,marks:{t1:{status:'present',name:'Teacher',role:'teacher'},o1:{status:'leave',name:'Office',role:'office'},old:{status:'absent',name:'Former staff',role:'support'}}});
 f.set('staff_attendance_days/'+day2,{date:day2,marks:{t1:{status:'late',name:'Teacher',role:'teacher'},o1:{status:'unmarked',name:'Office',role:'office'}}});
 f.db.staffAttendancePage=async(from,to,cursor)=>({rows:[...f.docs.values()].filter(r=>r.path.startsWith('staff_attendance_days/')&&r.data.date>=from&&r.data.date<=to&&r.data.date>cursor),cursor:''});
 const request={action:'staffAttendanceAnalytics',from:day1,to:day2};
 await assert.rejects(staffAction(f.db,'t',request),e=>e.status===403);
 await assert.rejects(staffAction(f.db,'parent',request),e=>e.status===403);
 const r=await staffAction(f.db,'p',request);
 assert.deepEqual(r.total,{present:1,absent:1,late:1,leave:1});
 assert.equal(r.staff.length,3);assert.equal(r.days.length,2);
 assert.equal(r.staff.find(x=>x.id==='old').absent,1);
 assert.deepEqual((await staffAction(f.db,OWNER,{...request,role:'teacher'})).total,{present:1,absent:0,late:1,leave:0});
 assert.deepEqual((await staffAction(f.db,OWNER,{...request,cursor:day1})).total,{present:0,absent:0,late:1,leave:0});
 await assert.rejects(staffAction(f.db,OWNER,{...request,from:'2026-02-31'}),e=>e.status===400);
 await assert.rejects(staffAction(f.db,OWNER,{...request,role:'parent'}),e=>e.status===400);
});
