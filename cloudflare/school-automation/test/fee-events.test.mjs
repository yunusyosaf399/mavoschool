import test from 'node:test';
import assert from 'node:assert/strict';
import {feeEventItems,parentFeeTarget,scanFeeEvents} from '../src/fee-events.js';
const now=Date.parse('2026-12-03T08:03:00Z'),at='2026-12-03T08:01:00Z';
const bill={id:'bill1',path:'finance_fee_bills/bill1',data:{studentId:'s',title:'Tuition',category:'tuition',month:'2026-12',amountMinor:100000,paidMinor:30000,status:'partial',createdAt:at,updatedAt:at,lastPaymentId:'r1'}};
const settings={enabled:true,push:true,categories:{feeDue:true}};
const parent={role:'parent',active:true,linkedStudentIds:['s']};
const makeNotice=async(uid,item)=>({id:uid+'|'+item.category+'|'+item.key,...item,priority:'high'});
test('fee creation and updated balance use stable IDs and accurate minor-unit values',()=>{
 const items=feeEventItems(bill,'2026-12-03');
 assert.deepEqual(items.map(i=>i.key),['bill1','bill1|r1|30000']);
 assert.match(items[0].detail,/PKR 1000.00/);assert.match(items[1].detail,/Paid to date: PKR 300.00.*Balance: PKR 700.00/);
 assert.equal(feeEventItems({...bill,data:{...bill.data,paidMinor:100001}},'2026-12-03').length,1);
 assert.equal(parentFeeTarget(parent,'s'),true);
 for(const u of [{...parent,permissions:{parent_fees:false}},{...parent,linkedStudentIds:['different']},{...parent,active:false},{...parent,removed:true},{...parent,role:'teacher'}])assert.equal(parentFeeTarget(u,'s'),false);
});
function mock(){
 let state=null,queries=[],inbox=new Map(),pushes=[];
 const decode=f=>Object.fromEntries(Object.entries(f).map(([k,v])=>[k,v.timestampValue??v.stringValue??(v.integerValue!==undefined?Number(v.integerValue):v.booleanValue)]));
 const db={
  get:async p=>p==='school_automation/fee_runtime'?state:p==='students/s'?{data:{active:true,status:'admitted',classId:'c'}}:null,
  patch:async(p,fields)=>{state={path:p,data:decode(fields),updateTime:'v'};return state;},
  query:async(c,o)=>{queries.push({c,o});return c==='finance_fee_bills'?[bill]:[{id:'parent',data:parent},{id:'other',data:{...parent,linkedStudentIds:['z']}},{id:'denied',data:{...parent,permissions:{parent_fees:false}}}];},
  createNotices:async(uid,items)=>items.filter(i=>{if(inbox.has(i.id))return false;inbox.set(i.id,i);return true;}),
  push:async(uid,items)=>{pushes.push({uid,items});return 0;}
 };
 return {db,queries,inbox,pushes,get state(){return state;}};
}
test('fast fee scan only pushes to verified linked parent, then checkpoints without repeat delivery',async()=>{
 const m=mock();
 await scanFeeEvents(m.db,{count:0},settings,now,makeNotice);
 assert.equal(m.inbox.size,2);assert.equal(m.pushes.length,1);assert.equal(m.pushes[0].uid,'parent');
 assert.equal(m.queries[0].o.orderField,'updatedAt');assert.equal(m.queries[1].o.filters[0].fieldFilter.op,'ARRAY_CONTAINS');
 assert.equal(m.state.data.cursorTime,new Date(now-5000).toISOString());
 await scanFeeEvents(m.db,{count:0},settings,now+120000,makeNotice);
 assert.equal(m.pushes.length,1);assert.equal(m.inbox.size,2);
});
test('disabled settings and low remaining budget never send',async()=>{
 const m=mock();
 await scanFeeEvents(m.db,{count:0},{...settings,push:false},now,makeNotice);
 assert.equal(m.queries.length,0);
 await scanFeeEvents(m.db,{count:23},settings,now,makeNotice);
 assert.equal(m.pushes.length,0);
 assert.equal(m.state.data.processed,0);
 assert.equal(m.state.data.cursorTime,new Date(now-300000).toISOString());
});

test('idle initialized fee scan performs no state writes and preserves its cursor',async()=>{
 const cursorTime=new Date(now-600000).toISOString();
 const state={updateTime:'version',data:{cursorTime,cursorPath:'',processed:7,pushFailures:0,leaseUntil:new Date(0).toISOString()}};
 let queries=0;
 const db={get:async()=>state,query:async(c,o)=>{
  queries++;assert.equal(c,'finance_fee_bills');
  assert.equal(o.filters[0].fieldFilter.value.timestampValue,cursorTime);
  return [];
 },patch:async()=>assert.fail('Idle poll must not write'),createNotices:async()=>assert.fail('Idle poll must not create notices')};
 await scanFeeEvents(db,{count:0},settings,now,makeNotice);
 assert.equal(queries,1);
});
test('first empty scan establishes durable starting cursor',async()=>{
 let state=null,writes=0;
 const db={get:async()=>state,query:async()=>[],patch:async(p,fields)=>{
  writes++;state={updateTime:'v'+writes,data:{cursorTime:fields.cursorTime.timestampValue,cursorPath:fields.cursorPath.stringValue,leaseUntil:fields.leaseUntil.timestampValue}};return state;
 }};
 await scanFeeEvents(db,{count:0},settings,now,makeNotice);
 assert.ok(state);assert.ok(writes>0);
 const saved=writes;
 await scanFeeEvents(db,{count:0},settings,now+120000,makeNotice);
 assert.equal(writes,saved);
});
test('losing a fee lease race never sends notices',async()=>{
 const db={get:async()=>null,query:async()=>[bill],patch:async()=>{throw Error('Firestore status 412');},createNotices:async()=>assert.fail('Lost lease must not send')};
 await scanFeeEvents(db,{count:0},settings,now,makeNotice);
});
