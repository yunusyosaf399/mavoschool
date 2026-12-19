import test from 'node:test';
import assert from 'node:assert/strict';
import {quickPay,settlement,financeActor} from '../src/quick-pay.js';
import {OWNER} from '../src/policy.js';
function fixture(){
 const docs=new Map();let seq=0,commits=0;
 const set=(path,data)=>docs.set(path,{path,version:'v'+(++seq),data:structuredClone(data)});
 set('users/'+OWNER,{role:'owner',active:true});
 set('users/it',{role:'it_admin',active:true});set('users/t',{role:'teacher',active:true});
 set('school_admin_control/mode',{mode:'production'});
 set('students/s',{fullName:'Student',classId:'c'});
 set('finance_fee_bills/t',{studentId:'s',amountMinor:200000,paidMinor:0,category:'tuition',month:'2026-11'});
 set('finance_fee_bills/v',{studentId:'s',amountMinor:100000,paidMinor:0,category:'transport',month:'2026-11'});
 const db={get:async p=>docs.has(p)?structuredClone(docs.get(p)):null,
  write:(path,data,version,mask,stamp=[])=>({path,data,version,mask,stamp}),
  transaction:async fn=>{const {writes,result}=await fn('tx');for(const w of writes){if(w.version)assert.equal(docs.get(w.path)?.version,w.version);else assert.equal(docs.has(w.path),false);}
   for(const w of writes)set(w.path,{...(w.mask?docs.get(w.path).data:{}),...w.data,...Object.fromEntries(w.stamp.map(k=>[k,'server-time']))});commits++;return result;}};
 return {db,docs,set,get commits(){return commits;}};
}
const req=(paymentId,cashMinor,expectedAdvanceMinor,allocations,extra={})=>({studentId:'s',paymentId,cashMinor,expectedAdvanceMinor,allocations,method:'Cash',payerName:'Parent',useAdvance:true,saveAdvance:true,...extra});
const line=(billId,amountMinor,expectedPaidMinor,expectedTotalMinor)=>({billId,amountMinor,expectedPaidMinor,expectedTotalMinor});
const id='abcdefghijklmnopqrst',id2='ABCDEFGHIJKLMNOPQRST';
const cashTotal=f=>[...f.docs.entries()].filter(([p])=>p.startsWith('finance_ledger/')).reduce((n,[,d])=>n+d.data.amountMinor,0);
test('cash excess deposits once, advance applied later without double counting',async()=>{
 const f=fixture();
 const a=req(id,250000,0,[line('t',200000,0,200000)]);
 const x=await quickPay(f.db,OWNER,a);
 assert.equal(x.advanceBalanceMinor,50000);assert.equal(cashTotal(f),250000);
 assert.equal((await quickPay(f.db,OWNER,a)).receiptId,id);assert.equal(cashTotal(f),250000);
 await assert.rejects(quickPay(f.db,OWNER,{...a,cashMinor:250001}));
 const y=await quickPay(f.db,OWNER,req(id2,50000,50000,[line('v',100000,0,100000)]));
 assert.equal(y.advanceUsedMinor,50000);assert.equal(y.advanceBalanceMinor,0);
 assert.equal(f.docs.get('finance_fee_bills/v').data.paidMinor,100000);assert.equal(cashTotal(f),300000);
 assert.equal(f.docs.get('finance_quick_payments/'+id2).data.createdAt,'server-time');
});
test('stale bills, missing consent, duplicate or wrong student cause no writes',async()=>{
 const f=fixture();
 await assert.rejects(quickPay(f.db,OWNER,req(id,200000,0,[line('t',100000,0,200000)],{saveAdvance:false})));
 await assert.rejects(quickPay(f.db,OWNER,req(id,200000,0,[line('t',100000,1,200000)])));
 await assert.rejects(quickPay(f.db,OWNER,req(id,200000,0,[line('t',100000,0,200000),line('t',100000,0,200000)])));
 f.set('finance_fee_bills/v',{studentId:'other',amountMinor:100000,paidMinor:0,category:'transport'});
 await assert.rejects(quickPay(f.db,OWNER,req(id,100000,0,[line('v',100000,0,100000)])));
 assert.equal(f.commits,0);assert.equal(cashTotal(f),0);
});
test('teacher and production IT are denied; development IT allowed',async()=>{
 const f=fixture();
 for(const uid of ['it','t'])await assert.rejects(quickPay(f.db,uid,req(id,10000,0,[])));
 assert.doesNotThrow(()=>financeActor('it',{role:'it_admin',active:true},'development'));
 assert.equal(settlement(0,100,true,30).newBalance,70);
 assert.throws(()=>settlement(0,100,false,30));
});
