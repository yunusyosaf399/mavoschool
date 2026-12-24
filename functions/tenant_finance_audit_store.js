'use strict';
const {makeStore,fail}=require('./tenant_student_store');
const {Timestamp}=require('firebase-admin/firestore');
const {version}=require('./tenant_admission');
function wire(v){
 if(v instanceof Timestamp)return version(v);
 if(Array.isArray(v))return v.map(wire);
 if(v&&typeof v==='object')return Object.fromEntries(Object.entries(v).map(([k,x])=>[k,wire(x)]));
 return v;
}
function makeFinanceAuditStore(scope,tx,school){
 const db=makeStore(scope,tx,school),get=db.get,batch=db.batchGet,write=db.write;
 db.get=async(path,...args)=>{const r=await get(path,...args);if(r&&/^finance_reconciliation_accounts\/[^/]+$/.test(path)){r.version=version(r.data.updatedAt??r.data.openedAt);if(!r.version)fail(409,'Missing reconciliation revision.');}return r;};
 db.batchGet=async(paths,...args)=>new Map([...(await batch(paths,...args))].filter(([,v])=>v!=null));
 db.write=(path,data,revision,mask,stamps)=>write(path,data,typeof revision==='string'?true:revision,mask,stamps);
 db.reconciliationLedger=async(from,through,_tx,limit)=>{
  const rows=(await tx.get(school.collection('finance_ledger').where('createdAt','>=',Timestamp.fromMillis(Date.parse(from))).where('createdAt','<',Timestamp.fromMillis(Date.parse(through))).limit(limit+1))).docs;
  if(rows.length>limit)fail(409,'Reconciliation read limit exceeded.');return rows.map(r=>({path:'finance_ledger/'+r.id,data:wire(r.data())}));
 };
 return db;
}
module.exports={makeFinanceAuditStore,wire};
