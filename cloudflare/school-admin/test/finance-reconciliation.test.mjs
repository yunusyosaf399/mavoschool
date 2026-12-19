import test from 'node:test';
import assert from 'node:assert/strict';
import {OWNER} from '../src/policy.js';
import {reconciliationAction,calculateReconciliation} from '../src/finance-reconciliation.js';
const now=Date.parse('2026-12-13T06:00:00Z');
const day='2026-12-12';
function fixture(){
 const docs=new Map();let version=0;
 const set=(path,data)=>docs.set(path,{path,data:structuredClone(data),version:'v'+(++version)});
 set('users/'+OWNER,{role:'owner',active:true});
 set('users/principal',{role:'principal',active:true});
 set('users/teacher',{role:'teacher',active:true});
 const ledger=(id,amountMinor,direction,method='Cash',extra={})=>set('finance_ledger/'+id,{entryId:id,amountMinor,direction,method,currency:'PKR',createdAt:'2026-12-12T06:00:00Z',displayName:'Fixture',...extra});
 let queried;
 const db={
  get:async p=>docs.has(p)?structuredClone(docs.get(p)):null,
  batchGet:async paths=>new Map(paths.filter(p=>docs.has(p)).map(p=>[p,structuredClone(docs.get(p))])),
  reconciliationLedger:async(from,to)=>{queried={from,to};return [...docs.values()].filter(r=>r.path.startsWith('finance_ledger/')&&Date.parse(r.data.createdAt)>=Date.parse(from)&&Date.parse(r.data.createdAt)<Date.parse(to)).map(r=>structuredClone(r));},
  list:async path=>({rows:[...docs.values()].filter(r=>r.path.startsWith(path+'/')&&r.path.split('/').length===path.split('/').length+1),cursor:''}),
  write:(path,data,version,mask,stamp=[])=>({path,data,version,mask,stamp}),
  transaction:async fn=>{
   const {writes,result}=await fn('tx');
   const seen=new Set();
   for(const w of writes){assert.ok(!seen.has(w.path));seen.add(w.path);if(w.version)assert.equal(docs.get(w.path)?.version,w.version);else assert.equal(docs.has(w.path),false);}
   for(const w of writes)set(w.path,{...(w.mask?docs.get(w.path).data:{}),...w.data,...Object.fromEntries(w.stamp.map(k=>[k,'server-time']))});
   return result;
  }
 };
 const call=(action,channel='cash',extra={},uid=OWNER)=>reconciliationAction(db,uid,{action:'financeReconciliation'+action,channel,...extra},now);
 const open=(channel='cash',openingMinor=100000,from=day,uid=OWNER)=>call('Open',channel,{openingMinor,from,reference:'Independent count'},uid);
 const preview=async(channel='cash',through=day)=>call('Preview',channel,{through});
 const closing=(p,extra={},uid=OWNER)=>call('Close',p.channel,{through:p.through,headVersion:p.headVersion,fingerprint:p.fingerprint,actualMinor:p.expectedMinor,evidence:'Count sheet 01',note:'',operationId:'operation1',matches:[],...extra},uid);
 return {docs,set,ledger,db,call,open,preview,closing,get queried(){return queried;}};
}
test('daily cash opening and closing use Pakistan midnight, separate noncash and carry forward book balance',async()=>{
 const f=fixture();
 f.ledger('fee',25000,'credit');
 f.ledger('salary',10000,'debit');
 f.ledger('bank',90000,'credit','Bank Transfer');
 f.ledger('prev',100000,'credit','Cash',{createdAt:'2026-12-11T18:59:59Z'});
 f.ledger('start',500,'credit','Cash',{createdAt:'2026-12-11T19:00:00Z'});
 f.ledger('tomorrow',100000,'credit','Cash',{createdAt:'2026-12-12T19:00:00Z'});
 await assert.rejects(f.open('cash',100000,day,'principal'),e=>e.status===403);
 await assert.rejects(f.open('cash',-1),e=>e.status===400);
 await f.open();
 await assert.rejects(f.open('cash',200000),e=>e.status===409);
 const p=await f.preview();
 assert.deepEqual(f.queried,{from:'2026-12-11T19:00:00.000Z',to:'2026-12-12T19:00:00.000Z'});
 assert.equal(p.creditMinor,25500);assert.equal(p.debitMinor,10000);assert.equal(p.expectedMinor,115500);assert.equal(p.entryCount,3);
 const original=[...f.docs.values()].filter(r=>r.path.startsWith('finance_ledger/')).map(r=>structuredClone(r));
 const r=await f.closing(p,{},'principal');assert.equal(r.closing.status,'balanced');
 await f.closing(p,{},'principal'); // safe retry
 assert.equal(f.docs.get('finance_reconciliation_accounts/cash').data.nextDate,'2026-12-13');
 assert.equal(f.docs.get('finance_reconciliation_accounts/cash').data.closedCount,1);
 assert.deepEqual([...f.docs.values()].filter(r=>r.path.startsWith('finance_ledger/')),original);
 await assert.rejects(f.preview('cash','2026-12-13'),e=>e.status===409);
 assert.equal((await f.call('History')).rows.length,1);
});
test('cash discrepancy requires owner explanation and never creates a fake payment',async()=>{
 const f=fixture();await f.open();const p=await f.preview();
 await assert.rejects(f.closing(p,{actualMinor:90000,note:'Shortage'},'principal'),e=>e.status===403);
 await assert.rejects(f.closing(p,{actualMinor:90000}),e=>e.status===400);
 const r=await f.closing(p,{actualMinor:90000,note:'Count short by Rs 100'});
 assert.equal(r.closing.differenceMinor,-10000);assert.equal(r.closing.status,'discrepancy');
 assert.equal(f.docs.get('finance_reconciliation_accounts/cash').data.balanceMinor,100000);
 assert.equal([...f.docs.keys()].filter(x=>x.startsWith('finance_ledger/')).length,0);
});
test('changed ledger or opening version invalidates approval and unauthorized roles are rejected',async()=>{
 const f=fixture();await f.open();const p=await f.preview();
 f.ledger('late',1000,'credit');
 await assert.rejects(f.closing(p),e=>e.status===409);
 await assert.rejects(f.call('Status','cash',{},'teacher'),e=>e.status===403);
 await assert.rejects(f.call('Preview','cash',{through:'2026-02-30'}),e=>e.status===400);
 assert.equal(f.docs.has('finance_reconciliation_accounts/cash/closings/'+day),false);
});
test('bank statement matches grouped receipts, requires exact direction, amount and unique reference',async()=>{
 const f=fixture();
 f.ledger('a',10000,'credit','Bank Deposit',{quickPaymentId:'receipt'});
 f.ledger('b',5000,'credit','Bank Deposit',{quickPaymentId:'receipt'});
 f.ledger('c',7000,'debit','Bank Transfer',{salaryPaymentId:'salary'});
 f.ledger('d',3000,'debit','Bank Transfer',{salaryPaymentId:'salary'});
 await f.open('bank',0);
 const p=await f.preview('bank');
 assert.equal(p.expectedMinor,5000);assert.equal(p.payments.length,2);assert.equal(p.entryCount,4);
 const matches=p.payments.map((g,i)=>({id:g.id,reference:'statement-'+i,date:day,amountMinor:g.amountMinor,direction:g.direction}));
 await assert.rejects(f.closing(p),e=>e.status===409);
 await assert.rejects(f.closing(p,{matches,actualMinor:4000}),e=>e.status===409);
 await assert.rejects(f.closing(p,{matches:matches.map(m=>({...m,reference:'same'}))}),e=>e.status===409);
 await assert.rejects(f.closing(p,{matches:matches.map(m=>({...m,direction:'credit'}))}),e=>e.status===409);
 await f.closing(p,{matches});await f.closing(p,{matches});
 assert.equal(f.docs.get('finance_reconciliation_accounts/bank').data.balanceMinor,5000);
 assert.equal([...f.docs.keys()].filter(x=>x.includes('/statement_refs/')).length,2);
});
test('statement reference cannot be reused in a later period',async()=>{
 const f=fixture();await f.open('bank',0,'2026-12-11');
 f.ledger('first',100,'credit','Bank Transfer',{createdAt:'2026-12-11T10:00:00Z'});
 f.ledger('second',100,'credit','Bank Transfer');
 const p=await f.preview('bank','2026-12-11');
 const match=g=>({id:g.id,reference:'unique-1',date:'2026-12-11',direction:g.direction,amountMinor:g.amountMinor});
 await f.closing(p,{matches:p.payments.map(match)});
 const q=await f.preview('bank');
 await assert.rejects(f.closing(q,{operationId:'second',matches:q.payments.map(g=>({...match(g),date:day}))}),e=>e.status===409);
});
test('reversals are opposite cash entries and malformed amounts fail closed',async()=>{
 const f=fixture();f.ledger('first',200,'credit');f.ledger('REV-first',200,'debit','Cash',{correctionId:'first'});
 const r=await calculateReconciliation([...f.docs.values()].filter(r=>r.path.startsWith('finance_ledger/')),'cash',0);
 assert.equal(r.expectedMinor,0);
 f.ledger('bad',1.5,'credit');
 await assert.rejects(calculateReconciliation([...f.docs.values()].filter(r=>r.path.startsWith('finance_ledger/')),'cash',0),e=>e.status===409);
});
