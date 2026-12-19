import test from 'node:test';
import assert from 'node:assert/strict';
import {feeAdjustmentAction as action} from '../src/fee-adjustments.js';
import {feeConcessionAction} from '../src/fee-concessions.js';
import {OWNER} from '../src/policy.js';

function fixture(){
 const docs=new Map();let ver=0;
 const set=(path,data)=>docs.set(path,{path,data:structuredClone(data),version:String(++ver)});
 for(const [id,role,extra] of [[OWNER,'owner',{}],['p','principal',{}],['t','teacher',{}],['g','parent',{linkedStudentIds:['s1']}],['h','parent',{linkedStudentIds:['s2']}],['x','principal',{removed:true}]])set('users/'+id,{role,active:true,...extra});
 set('students/s1',{fullName:'Student',admissionNo:'ST-1',status:'admitted',active:true});
 set('finance_fee_bills/b1',{studentId:'s1',category:'tuition',title:'Tuition',month:'2026-12',amountMinor:10000,paidMinor:2000,status:'partial'});
 const db={get:async p=>docs.get(p),queryAll:async(c,k,v)=>[...docs.values()].filter(r=>r.path.startsWith(c+'/')&&r.data[k]===v),
  write:(path,data,version,mask)=>({path,data,version,mask}),transaction:async fn=>{const r=await fn('tx');for(const w of r.writes){const old=docs.get(w.path);if(w.version)assert.equal(old?.version,w.version);else assert.equal(old,undefined);}for(const w of r.writes)set(w.path,w.mask?{...docs.get(w.path).data,...w.data}:w.data);return r.result;}};
 const req={action:'feeAdjustmentRequest',id:'a1',studentId:'s1',billId:'b1',type:'scholarship',mode:'percent',value:2500,reason:'Confidential evidence',parentNote:'Approved scholarship',expectedAmountMinor:10000,expectedPaidMinor:2000,expectedAdjustmentMinor:0};
 const decide={action:'feeAdjustmentDecide',id:'a1',revision:0,decision:'approve',confirmed:true,note:'Reviewed eligibility'};
 const reverse={action:'feeAdjustmentReverse',id:'a1',revision:1,confirmed:true,note:'Review correction',parentNote:'Reduction withdrawn'};
 return {docs,set,db,req,decide,reverse,call:(uid,b)=>action(db,uid,b),bill:()=>docs.get('finance_fee_bills/b1').data};
}
test('percentage request and owner approval reduce only the unpaid balance, preserve cash, and publish scoped notice',async()=>{
 const f=fixture();
 for(const uid of ['t','g','x'])await assert.rejects(f.call(uid,f.req),e=>e.status===403);
 const r=await f.call('p',f.req);assert.equal(r.adjustment.amountMinor,2000);assert.equal(f.bill().amountMinor,10000);
 await assert.rejects(f.call('p',f.decide),e=>e.status===403);
 await f.call(OWNER,f.decide);
 assert.equal(f.bill().amountMinor,8000);assert.equal(f.bill().paidMinor,2000);assert.equal(f.bill().originalAmountMinor,10000);assert.equal(f.bill().adjustmentMinor,2000);
 await f.call(OWNER,f.decide);assert.equal(f.bill().amountMinor,8000);
 const parent=await feeConcessionAction(f.db,'g',{action:'feeConcessionList',studentId:'s1'});
 assert.equal(parent.rows[0].noticeKind,'applied');assert.equal(parent.rows[0].payableBeforeMinor,8000);assert.equal(parent.rows[0].payableAfterMinor,6000);
 assert.ok(!JSON.stringify(parent).includes('Confidential evidence'));
 await assert.rejects(feeConcessionAction(f.db,'h',{action:'feeConcessionList',studentId:'s1'}),e=>e.status===403);
 assert.equal([...f.docs.keys()].filter(p=>p.startsWith('finance_ledger/')).length,0);
});
test('stale requests cannot apply, rejection is noncash, full waiver never reduces below paid amount',async()=>{
 const f=fixture();
 await assert.rejects(f.call(OWNER,{...f.req,mode:'fixed',value:8001}),e=>e.status===400);
 await f.call('p',f.req);
 f.set('finance_fee_bills/b1',{...f.bill(),paidMinor:3000});
 await assert.rejects(f.call(OWNER,f.decide),e=>e.status===409);
 await f.call(OWNER,{...f.decide,decision:'reject'});
 assert.equal(f.bill().amountMinor,10000);
 await f.call('p',{...f.req,id:'a2',mode:'full',type:'waiver',expectedPaidMinor:3000});
 await f.call(OWNER,{...f.decide,id:'a2'});
 assert.equal(f.bill().amountMinor,3000);assert.equal(f.bill().paidMinor,3000);assert.equal(f.bill().status,'paid');
});
test('multiple reductions retain original amount; reversal restores liability without undoing payment and cannot repeat',async()=>{
 const f=fixture();await f.call('p',f.req);await f.call(OWNER,f.decide);
 await f.call(OWNER,{...f.req,id:'a2',mode:'fixed',value:1000,expectedAmountMinor:8000,expectedAdjustmentMinor:2000});
 await f.call(OWNER,{...f.decide,id:'a2'});
 f.set('finance_fee_bills/b1',{...f.bill(),paidMinor:4000});
 await f.call(OWNER,f.reverse);await f.call(OWNER,f.reverse);
 assert.equal(f.bill().amountMinor,9000);assert.equal(f.bill().paidMinor,4000);assert.equal(f.bill().adjustmentMinor,1000);assert.equal(f.bill().originalAmountMinor,10000);
 assert.equal(f.docs.get('fee_concession_notices/REV-a1').data.noticeKind,'reversed');
 f.set('students/s1',{status:'admitted',active:false});
 await assert.rejects(f.call(OWNER,{...f.reverse,id:'a2'}),e=>e.status===409);
});

test('recurring tuition and transport approvals are independent, owner-only, and never edit existing bills',async()=>{
 const f=fixture(),start=new Date(Date.now()+5*3600000).toISOString().slice(0,7);
 const req={...f.req,id:'monthly1',recurring:true,category:'tuition',value:2500,startMonth:start,endMonth:''};
 for(const uid of ['t','g','x'])await assert.rejects(f.call(uid,req),e=>e.status===403);
 await f.call('p',req);
 assert.equal(f.docs.has('finance_recurring_scholarships/s1_tuition'),false);
 const approve={...f.decide,id:req.id};
 await assert.rejects(f.call('p',approve),e=>e.status===403);
 await f.call(OWNER,approve);
 const policy=()=>f.docs.get('finance_recurring_scholarships/s1_tuition').data;
 assert.equal(policy().current.bps,2500);
 assert.equal(policy().current.to,999912);
 assert.equal(policy().current.note,'Approved scholarship');
 assert.equal(policy().current.reason,undefined);
 await f.call(OWNER,approve);
 await f.call('p',{...req,id:'monthly2',category:'transport',value:5000});
 await f.call(OWNER,{...approve,id:'monthly2'});
 assert.equal(f.docs.get('finance_recurring_scholarships/s1_transport').data.current.bps,5000);
 await f.call('p',{...req,id:'overlap'});
 await assert.rejects(f.call(OWNER,{...approve,id:'overlap'}),e=>e.status===409);
 await f.call(OWNER,{...f.reverse,id:req.id});
 assert.equal(policy().current.to,Number(start.replace('-','')));
 assert.equal(f.docs.get('finance_fee_adjustments/monthly1').data.state,'stopped');
 assert.equal(f.bill().amountMinor,10000);
 assert.equal(f.bill().paidMinor,2000);
 assert.equal([...f.docs.keys()].filter(p=>p.startsWith('finance_ledger/')).length,0);
});
test('recurring scholarship can be scheduled with inclusive end month; invalid requests fail',async()=>{
 const f=fixture(),month=new Date(Date.now()+5*3600000).toISOString().slice(0,7);
 const req={...f.req,recurring:true,category:'transport',value:10000,startMonth:month,endMonth:month};
 for(const bad of [{category:'one_time'},{value:10001},{value:0},{startMonth:'2020-01'},{endMonth:'invalid'}])await assert.rejects(f.call(OWNER,{...req,...bad}),e=>e.status===400);
 await f.call(OWNER,req);await f.call(OWNER,f.decide);
 const policy=f.docs.get('finance_recurring_scholarships/s1_transport').data;
 assert.equal(policy.current.from,policy.current.to);
 assert.equal(policy.current.bps,10000);
});
