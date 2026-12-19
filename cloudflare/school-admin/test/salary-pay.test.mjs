import test from 'node:test';
import assert from 'node:assert/strict';
import {payEmployeeSalary} from '../src/salary-pay.js';
import {OWNER} from '../src/policy.js';
function fixture(){
 const docs=new Map();let seq=0,commits=0;
 const set=(path,data)=>docs.set(path,{path,version:'v'+(++seq),data:structuredClone(data)});
 set('users/'+OWNER,{role:'owner',active:true});
 set('users/principal',{role:'principal',active:true});
 set('users/teacher',{role:'teacher',active:true});
 set('school_admin_control/mode',{mode:'production'});
 for(const [id,month,total,paid,staffId] of [['b','2026-02',40000,10000,'emp'],['a','2025-12',30000,20000,'emp'],['c','2026-03',40000,0,'emp'],['other','2025-01',50000,0,'other']]){
   set('finance_salary_bills/'+id,{staffId,staffName:'Teacher',category:'salary',month,amountMinor:total,paidMinor:paid});
 }
 const db={get:async p=>docs.has(p)?structuredClone(docs.get(p)):null,
   queryAll:async(collection,field,value)=>[...docs.values()].filter(d=>d.path.startsWith(collection+'/')&&d.data[field]===value).map(d=>structuredClone(d)),
   write:(path,data,version,mask,stamp=[])=>({path,data,version,mask,stamp}),
   transaction:async fn=>{const {writes,result}=await fn('tx');
     for(const w of writes){if(w.version)assert.equal(docs.get(w.path)?.version,w.version);else assert.equal(docs.has(w.path),false);}
     for(const w of writes)set(w.path,{...(w.mask?docs.get(w.path).data:{}),...w.data,...Object.fromEntries(w.stamp.map(k=>[k,'server-time']))});
     commits++;return result;}
 };
 return {db,docs,set,get commits(){return commits;}};
}
const paymentId='abcdefghijklmnopqrst';
const request={staffId:'emp',paymentId,amountMinor:25000,method:'Cash',expected:[
 {billId:'a',amountMinor:10000,paidMinor:20000,totalMinor:30000},
 {billId:'b',amountMinor:15000,paidMinor:10000,totalMinor:40000}
]};
const ledger=f=>[...f.docs.values()].filter(d=>d.path.startsWith('finance_ledger/'));
test('settles oldest arrears first with one grouped receipt and no duplicate debit',async()=>{
 const f=fixture();
 assert.equal((await payEmployeeSalary(f.db,OWNER,request)).receiptId,paymentId);
 assert.equal(f.docs.get('finance_salary_bills/a').data.paidMinor,30000);
 assert.equal(f.docs.get('finance_salary_bills/b').data.paidMinor,25000);
 assert.equal(f.docs.get('finance_salary_bills/c').data.paidMinor,0);
 assert.equal(f.docs.get('finance_salary_bills/other').data.paidMinor,0);
 assert.equal(ledger(f).length,2);
 assert.equal(ledger(f).reduce((n,d)=>n+d.data.amountMinor,0),25000);
 assert.ok(ledger(f).every(d=>d.data.direction==='debit'&&d.data.salaryPaymentId===paymentId));
 await payEmployeeSalary(f.db,OWNER,request);
 assert.equal(ledger(f).length,2);
 const event=f.docs.get('school_salary_events/'+paymentId).data;
 assert.equal(event.amountMinor,25000);assert.equal(event.remainingMinor,55000);
 assert.equal(event.months,'2025-12,2026-02');assert.equal(event.status,'pending');
 assert.equal([...f.docs.keys()].filter(p=>p.startsWith('school_salary_events/')).length,1);
 await assert.rejects(()=>payEmployeeSalary(f.db,OWNER,{...request,notes:'changed'}),e=>e.status===409);
});
test('stale allocation, skipping older dues, overpaying and unauthorized staff do not write',async()=>{
 const f=fixture();
 await assert.rejects(()=>payEmployeeSalary(f.db,OWNER,{...request,expected:[{billId:'b',amountMinor:25000,paidMinor:10000,totalMinor:40000}]}),e=>e.status===409);
 await assert.rejects(()=>payEmployeeSalary(f.db,OWNER,{...request,amountMinor:90000}),e=>e.status===409);
 await assert.rejects(()=>payEmployeeSalary(f.db,'teacher',request),e=>e.status===403);
 f.set('finance_salary_bills/a',{...f.docs.get('finance_salary_bills/a').data,paidMinor:25000});
 await assert.rejects(()=>payEmployeeSalary(f.db,OWNER,request),e=>e.status===409);
 assert.equal(ledger(f).length,0);assert.equal(f.commits,0);
 assert.equal(f.docs.has('school_salary_events/'+paymentId),false);
});
