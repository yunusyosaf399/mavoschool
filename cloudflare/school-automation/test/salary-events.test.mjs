import test from 'node:test';
import assert from 'node:assert/strict';
import {processSalaryEvent,salaryRecipient,salaryNotice} from '../src/salary-events.js';
const now=Date.parse('2026-12-13T08:00:00Z'),id='abcdefghijklmnopqrst';
function fixture(){
 const job={id,path:'school_salary_events/'+id,data:{paymentId:id,staffId:'emp',amountMinor:5000000,remainingMinor:4500000,months:'2026-10,2026-11',status:'pending',cursor:'',attempts:0}};
 const users=[
  {id:'teacher',path:'users/teacher',data:{role:'teacher',staffId:'emp',active:true}},
  {id:'parent',path:'users/parent',data:{role:'parent',staffId:'emp',active:true}},
  {id:'other',path:'users/other',data:{role:'teacher',staffId:'other',active:true}},
  {id:'disabled',path:'users/disabled',data:{role:'teacher',staffId:'emp',active:true,permissions:{teacher_payroll:false}}},
  {id:'inactive',path:'users/inactive',data:{role:'teacher',staffId:'emp',active:false}},
 ];
 const notices=new Map(),calls=[];
 const db={
  query:async c=>c==='school_salary_events'?(job.data.status==='pending'?[structuredClone(job)]:[]):users,
  get:async p=>p==='finance_ledger/'+id?{data:{staffId:'emp',sourceType:'salary',direction:'debit',salaryPaymentId:id}}:users.find(u=>u.path===p),
  patch:async(p,f)=>{job.data=Object.fromEntries(Object.entries(f).map(([k,v])=>[k,'integerValue'in v?Number(v.integerValue):v.stringValue]));return structuredClone(job);},
  createNotices:async(uid,items)=>{for(const item of items)if(!notices.has(uid+item.id))notices.set(uid+item.id,item);return items;},
  pushLeave:async(uid,notice,previous)=>{calls.push({uid,notice,previous});return {accepted:['a'.repeat(64)],retry:false,failed:0};},
 };
 return {job,db,notices,calls};
}
test('one high priority salary notice reaches only the linked eligible employee',async()=>{
 const f=fixture();
 await processSalaryEvent(f.db,{count:0},now);
 await processSalaryEvent(f.db,{count:0},now+1000);
 assert.equal(f.job.data.status,'done');
 assert.equal(f.notices.size,1);
 assert.equal(f.calls.length,1);
 assert.equal(f.calls[0].uid,'teacher');
 assert.equal(f.calls[0].notice.priority,'high');
 // Match the Flutter Android showAutomation notice-ID validation.
 assert.match(f.calls[0].notice.id,/^[a-f0-9]{64}$/);
 assert.match(f.calls[0].notice.detail,/PKR 50000\.00/);
 assert.match(f.calls[0].notice.detail,/2026-10, 2026-11/);
 assert.match(f.calls[0].notice.detail,/PKR 45000\.00/);
 assert.equal(await processSalaryEvent(f.db,{count:0},now+2000),false);
});
test('delivery failure retries same inbox notice and accepted device hashes',async()=>{
 const f=fixture();
 let attempts=0;
 f.db.pushLeave=async(uid,notice,previous)=>{
  attempts++;
  if(attempts===1)return {accepted:['b'.repeat(64)],retry:true,failed:1};
  assert.deepEqual(previous,['b'.repeat(64)]);
  return {accepted:previous,retry:false,failed:0};
 };
 await processSalaryEvent(f.db,{count:0},now);
 assert.equal(f.job.data.status,'pending');
 assert.equal(await processSalaryEvent(f.db,{count:0},now+1000),false);
 await processSalaryEvent(f.db,{count:0},now+61000);
 await processSalaryEvent(f.db,{count:0},now+62000);
 assert.equal(f.notices.size,1);assert.equal(attempts,2);assert.equal(f.job.data.status,'done');
});
test('missing debit cannot trigger a salary alert',async()=>{
 const f=fixture();f.db.get=async()=>null;
 await processSalaryEvent(f.db,{count:0},now);
 assert.equal(f.job.data.status,'failed');assert.equal(f.calls.length,0);
 assert.equal(salaryRecipient({role:'parent',active:true,staffId:'emp'},'emp'),false);
});

test('salary push IDs meet Android validation and are stable per receipt and recipient',async()=>{
 const f=fixture();
 const first=await salaryNotice(f.job,'teacher');
 const repeat=await salaryNotice(f.job,'teacher');
 const other=await salaryNotice(f.job,'anotherTeacher');
 const second=await salaryNotice({...f.job,id:'differentReceipt'},'teacher');
 assert.match(first.id,/^[a-f0-9]{64}$/);
 assert.equal(first.id,repeat.id);
 assert.notEqual(first.id,other.id);
 assert.notEqual(first.id,second.id);
});
