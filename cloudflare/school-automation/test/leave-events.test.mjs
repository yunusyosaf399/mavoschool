import test from 'node:test';
import assert from 'node:assert/strict';
import {eligibleStaff,eligibleParent,leaveContent,processLeaveEvent,assignedAttendanceStaff} from '../src/leave-events.js';
const owner='tQt6vca2zuagZipvknBwcmSRcrc2';
const event={requestId:'request',kind:'submitted',parentUid:'p',studentId:'s',fromDate:'2026-12-03',toDate:'2026-12-05',status:'pending',cursor:'',leaseUntil:'',notified:0,pushFailures:0};
test('staff and decision targets are restricted, with no private reasons in payload',()=>{
 for(const role of ['examiner','accountant','clerk','canteen_seller','inventory_manager','it_admin','parent']){
  assert.equal(eligibleStaff('staff',{role,active:true,staffId:'assigned'},'assigned'),false);
 }
 assert.equal(eligibleStaff(owner,{role:'owner',active:true},null),true);
 assert.equal(eligibleStaff('other',{role:'owner',active:true},null),false);
 assert.equal(eligibleStaff('principal',{role:'principal',active:true},null),true);
 assert.equal(eligibleStaff('teacher',{role:'teacher',active:true,staffId:'assigned'},'assigned'),true);
 assert.equal(eligibleStaff('teacher',{role:'teacher',active:true,staffId:'different'},'assigned'),false);
 assert.equal(eligibleStaff('teacher',{role:'teacher',active:true,staffId:'assigned',permissions:{teacher_attendance:false}},'assigned'),false);
 assert.equal(eligibleStaff('teacher',{role:'teacher',active:true,staffId:'assigned',removed:true},'assigned'),false);
 assert.equal(eligibleParent({role:'parent',active:true,linkedStudentIds:['s']},'s'),true);
 assert.equal(eligibleParent({role:'parent',active:true,linkedStudentIds:['x']},'s'),false);
 const content=leaveContent({...event,reason:'private medical reason',studentName:'Private name'});
 assert.equal(content.priority,'high');assert.match(content.detail,/2026-12-03/);assert.doesNotMatch(JSON.stringify(content),/private medical reason|Private name/);
 assert.equal(leaveContent({...event,kind:'decision',decision:'approved'}).title,'Leave request approved');
});
function mock(job,users){
 let saved={id:'event',path:'school_leave_events/event',data:job,updateTime:'v1'};
 const inbox=new Map(),pushes=[];
 const decode=f=>Object.fromEntries(Object.entries(f).map(([k,v])=>[k,v.stringValue??(v.integerValue!==undefined?Number(v.integerValue):v.booleanValue)]));
 const db={query:async(c,o)=>c==='school_leave_events'?(saved.data.status==='pending'?[saved]:[]):users.filter(x=>x.data[o.filters[0].fieldFilter.field.fieldPath]===o.filters[0].fieldFilter.value.stringValue),
  get:async p=>p==='users/'+owner?users.find(x=>x.id===owner)??null:({ 'users/p':{data:{role:'parent',active:true,linkedStudentIds:['s']}},
    'students/s':{data:{active:true,status:'admitted',classId:'c'}},'classes/c':{data:{active:true}},
    'attendance_class_assignments/c':{data:{active:true,classId:'c',staffId:'assigned'}},
    'attendance_teacher_links/assigned':{data:{active:true,classId:'c',staffId:'assigned'}},
    'staff/assigned':{data:{active:true,roleType:'teacher'}} }[p]??null),
  patch:async(p,f)=>{saved={...saved,data:decode(f),updateTime:'v2'};return saved;},
  createNotices:async(uid,items)=>{if(inbox.has(uid))return [];inbox.set(uid,items[0]);return items;},
  pushLeave:async(uid)=>{pushes.push(uid);return {accepted:['a'.repeat(64)],retry:false,noDevices:false,failed:0};}};
 return {db,inbox,pushes,get saved(){return saved;}};
}
test('leave submissions notify only owner, principals and assigned attendance teachers, decisions only parent',async()=>{
 const users=['accountant','clerk','examiner','inventory_manager','it_admin','parent','principal','teacher','canteen_seller'].map((role,i)=>({id:'u'+i,path:'users/u'+i,data:{role,active:true,staffId:role==='teacher'?'assigned':'other'}}));
 users.push({id:'u9',path:'users/u9',data:{role:'teacher',active:true,staffId:'different'}});
 users.push({id:owner,path:'users/zz-owner',data:{role:'owner',active:true}});
 const m=mock(event,users),budget={count:0};
 assert.equal(await processLeaveEvent(m.db,budget),true);
 assert.equal(m.saved.data.status,'done');
 assert.equal(await processLeaveEvent(m.db,budget),false);
 assert.deepEqual([...m.inbox.keys()].sort(),[owner,'u6','u7'].sort());assert.equal(m.pushes.length,3);assert.equal(m.inbox.get('u7').priority,'high');
 const decision=mock({...event,kind:'decision',decision:'rejected'},users);
 await processLeaveEvent(decision.db,budget);
 assert.deepEqual([...decision.inbox.keys()],['p']);assert.equal(decision.saved.data.status,'done');
});

test('attendance assignment must agree in both directions',async()=>{
 const m=mock(event,[]);assert.equal(await assignedAttendanceStaff(m.db,event),'assigned');
 const original=m.db.get;m.db.get=async p=>p==='attendance_teacher_links/assigned'?{data:{active:true,classId:'other',staffId:'assigned'}}:original(p);
 assert.equal(await assignedAttendanceStaff(m.db,event),null);
});


test('existing inbox notice does not suppress failed push retry; accepted device checkpoint persists',async()=>{
 const m=mock({...event,kind:'decision',decision:'approved'},[]);
 const a='a'.repeat(64),b='b'.repeat(64);
 const seen=[];
 m.db.pushLeave=async(uid,notice,previous)=>{
  seen.push({uid,id:notice.id,previous});
  return seen.length===1?{accepted:[a],retry:true,noDevices:false,failed:1}:
   {accepted:[a,b],retry:false,noDevices:false,failed:0};
 };
 await processLeaveEvent(m.db,{count:0});
 assert.equal(m.saved.data.status,'pending');
 assert.equal(m.saved.data.deliveryAttempts,1);
 assert.equal(m.saved.data.acceptedDevices,a);
 assert.equal(m.inbox.size,1);
 await processLeaveEvent(m.db,{count:0},Date.parse(m.saved.data.nextAttemptAt)+1);
 assert.equal(m.saved.data.status,'done');
 assert.equal(m.saved.data.notified,1);
 assert.equal(m.saved.data.pushFailures,0);
 assert.deepEqual(seen[1].previous,[a]);
 assert.equal(seen[0].id,seen[1].id);
 assert.equal(m.inbox.size,1);
});
test('missing device is retried and registered device can receive the original notice',async()=>{
 const m=mock({...event,kind:'decision',decision:'approved'},[]);
 let tries=0;
 m.db.pushLeave=async()=>++tries===1?{accepted:[],retry:true,noDevices:true,failed:0}:
  {accepted:['b'.repeat(64)],retry:false,noDevices:false,failed:0};
 await processLeaveEvent(m.db,{count:0});
 assert.equal(m.saved.data.status,'pending');
 await processLeaveEvent(m.db,{count:0},Date.parse(m.saved.data.nextAttemptAt)+1);
 assert.equal(m.saved.data.status,'done');
 assert.equal(m.inbox.size,1);
});
test('five failed delivery attempts retain explicit delivery failure and one inbox notice',async()=>{
 const m=mock({...event,kind:'decision',decision:'approved'},[]);
 m.db.pushLeave=async()=>({accepted:[],retry:true,noDevices:true,failed:0});
 for(let i=0;i<5;i++)await processLeaveEvent(m.db,{count:0},i?Date.parse(m.saved.data.nextAttemptAt)+1:Date.now());
 assert.equal(m.saved.data.status,'delivery_failed');
 assert.equal(m.saved.data.pushFailures,1);
 assert.equal(m.saved.data.noDeviceRecipients,1);
 assert.equal(m.inbox.size,1);
});
test('submission retry does not advance cursor past failed recipient or duplicate successful recipients',async()=>{
 const users=[{id:'p1',path:'users/p1',data:{role:'principal',active:true}},{id:'p2',path:'users/p2',data:{role:'principal',active:true}}];
 const m=mock(event,users),calls=[];
 m.db.pushLeave=async(uid)=>{
  calls.push(uid);
  const retry=uid==='p2'&&calls.filter(x=>x===uid).length===1;
  return {accepted:retry?[]:['a'.repeat(64)],retry,noDevices:false,failed:retry?1:0};
 };
 await processLeaveEvent(m.db,{count:0});
 assert.equal(m.saved.data.cursor,'users/p1');
 assert.equal(m.saved.data.status,'pending');
 await processLeaveEvent(m.db,{count:0},Date.parse(m.saved.data.nextAttemptAt)+1);
 assert.deepEqual(calls,['p1','p2','p2']);
 assert.equal(m.saved.data.status,'done');assert.equal(m.inbox.size,2);
});

test('leased and cooling-down events cannot block a different ready leave event',async()=>{
 const m=mock({...event,kind:'decision',decision:'approved'},[]);
 const original=m.db.query;
 m.db.query=async(c,o)=>c==='school_leave_events'?
  [{id:'leased',path:'school_leave_events/leased',data:{...event,leaseUntil:new Date(Date.now()+120000).toISOString()}},
   {id:'cooldown',path:'school_leave_events/cooldown',data:{...event,nextAttemptAt:new Date(Date.now()+120000).toISOString()}},
   ...await original(c,o)]:original(c,o);
 await processLeaveEvent(m.db,{count:0});
 assert.equal(m.saved.data.status,'done');
 assert.deepEqual(m.pushes,['p']);
});

test('staff leave submission targets only authorized administrators, and decision is private',async()=>{
 const users=[{id:owner,path:'users/'+owner,data:{role:'owner',active:true}},
  {id:'principal',path:'users/principal',data:{role:'principal',active:true}},
  {id:'removed',path:'users/removed',data:{role:'principal',active:true,removed:true}},
  {id:'t',path:'users/t',data:{role:'teacher',active:true,staffId:'assigned'}}];
 const staffEvent={...event,audience:'staff',staffId:'assigned',requesterUid:'t',reason:'private reason'};
 delete staffEvent.studentId;delete staffEvent.parentUid;
 const m=mock(staffEvent,users);
 await processLeaveEvent(m.db,{count:0});
 assert.deepEqual([...m.inbox.keys()].sort(),[owner,'principal'].sort());
 assert.equal(m.inbox.get(owner).category,'leaveStaffRequest');
 assert.doesNotMatch(JSON.stringify(m.inbox.get(owner)),/private reason/);
 const n=mock({...staffEvent,kind:'decision',decision:'approved'},users);
 const get=n.db.get;n.db.get=async p=>p==='users/t'?{data:users.at(-1).data}:get(p);
 await processLeaveEvent(n.db,{count:0});
 assert.deepEqual([...n.inbox.keys()],['t']);
 assert.equal(n.inbox.get('t').category,'leaveStaffDecision');
});
