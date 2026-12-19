import test from 'node:test';
import assert from 'node:assert/strict';
import {leaveAction,leaveInput,parentAllowed,reviewAllowed} from '../src/leave.js';
import {OWNER} from '../src/policy.js';
const date=new Date(Date.now()+5*3600000).toISOString().slice(0,10);
const parent={role:'parent',active:true,linkedStudentIds:['child']};
const input={action:'leaveSubmit',studentId:'child',requestId:'a'.repeat(32),fromDate:date,toDate:date,reason:'Family appointment'};
function mock(extra={}){
 const docs=new Map(Object.entries({'users/p':{data:parent},'users/q':{data:{...parent,linkedStudentIds:['other']}},['users/'+OWNER]:{data:{role:'owner',active:true}},'users/principal':{data:{role:'principal',active:true}},'users/teacher':{data:{role:'teacher',active:true}},'students/child':{data:{active:true,status:'admitted',classId:'c',fullName:'Child'}},'classes/c':{data:{active:true,name:'Grade 2'}},...extra}));
 const db={get:async p=>docs.get(p),queryAll:async()=>[...docs.values()].filter(x=>x.path?.startsWith('school_leave_requests/')),
   write:(path,data,version)=>({path,data,version}),transaction:async fn=>{const out=await fn('tx');for(const w of out.writes)docs.set(w.path,{...w,version:'v1'});return out.result;},
   leavePage:async()=>({rows:[...docs.values()].filter(x=>x.path?.startsWith('school_leave_requests/')),cursor:''})};
 return {db,docs};
}
test('validate dates, lengths and permissions; reject impossible and past dates',()=>{
 assert.equal(leaveInput(input).reason,input.reason);
 for(const x of [{fromDate:'2026-02-31'},{fromDate:'2000-01-01'},{toDate:'2000-01-01'},{reason:'x'},{reason:'x'.repeat(501)}])assert.throws(()=>leaveInput({...input,...x}),e=>e.status===400);
 assert.equal(parentAllowed('p',parent,'child'),true);assert.equal(parentAllowed('p',parent,'other'),false);
 assert.equal(parentAllowed('p',{...parent,permissions:{parent_attendance:false}},'child'),false);
 assert.equal(reviewAllowed('teacher',{role:'teacher',active:true}),false);
});
test('submission is atomic, retry-safe, and rejects foreign children and overlapping requests',async()=>{
 const {db,docs}=mock();
 await assert.rejects(leaveAction(db,'q',input),e=>e.status===403);
 const a=await leaveAction(db,'p',input),id=a.request.id;
 assert.equal(a.request.status,'pending');
 const event=docs.get('school_leave_events/'+id+'_submitted').data;
 assert.equal(event.parentUid,'p');assert.equal(event.reason,undefined);assert.equal(event.studentName,undefined);
 assert.equal((await leaveAction(db,'p',input)).existing,true);
 await assert.rejects(leaveAction(db,'p',{...input,requestId:'b'.repeat(32)}),e=>e.status===409);
});
test('only owner/principal can decide, no attendance mutations, parent history is scoped',async()=>{
 const {db,docs}=mock();
 const a=await leaveAction(db,'p',input),id=a.request.id;
 await assert.rejects(leaveAction(db,'teacher',{action:'leaveReview',id,decision:'approved'}),e=>e.status===403);
 const result=await leaveAction(db,'principal',{action:'leaveReview',id,decision:'approved',note:'Approved'});
 assert.equal(result.request.status,'approved');
 assert.equal(docs.get('school_leave_events/'+id+'_decision').data.decision,'approved');
 assert.ok([...docs.keys()].every(x=>!x.startsWith('attendance_days/')&&!x.startsWith('parent_attendance/')));
 await assert.rejects(leaveAction(db,OWNER,{action:'leaveReview',id,decision:'rejected'}),e=>e.status===409);
 assert.equal((await leaveAction(db,'p',{action:'leaveList',studentId:'child'})).rows.length,1);
 await assert.rejects(leaveAction(db,'q',{action:'leaveList',studentId:'child'}),e=>e.status===403);
 assert.equal((await leaveAction(db,'q',{action:'leaveList',studentId:'other'})).rows.length,0);
});
