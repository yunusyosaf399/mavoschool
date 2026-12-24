'use strict';
const {TenantAccessError}=require('./tenant_authorization');
const {Timestamp,FieldPath}=require('firebase-admin/firestore');
const fail=(status,message)=>{throw new TenantAccessError(message,status);};
const safeId=id=>typeof id==='string'&&/^[A-Za-z0-9_.-]{1,250}$/.test(id)&&id!=='.'&&id!=='..';
const roots=new Set(['students','classes','class_rosters','inventory_student_directory','parent_profiles','student_exit_clearances','student_discipline_cases','finance_fee_bills','finance_fee_adjustments','finance_recurring_scholarships','fee_concession_notices','finance_student_advances','finance_quick_payments','finance_salary_bills','finance_recurring_bills','finance_corrections','finance_reversal_links','finance_quick_reversal_links','finance_reconciliation_accounts','staff','finance_ledger','inventory_sales','library_books','library_loans','library_borrowers','school_leaving_certificates','school_leaving_certificate_control']);
function pathParts(path,document){
 if(typeof path!=='string')fail(403,'Invalid tenant record path.');
 const parts=path.split('/');
 if(parts.length%2!==(document?0:1)||parts.length>6||!roots.has(parts[0])||!parts.every(safeId))fail(403,'Invalid tenant record path.');
 return parts;
}
function makeStore(scope,tx,school){
 if(!scope.uid)fail(403,'Verified owner required.');
 const ref=(path,document)=>{let r=school;for(const [i,p] of pathParts(path,document).entries())r=i%2===0?r.collection(p):r.doc(p);return r;};
 const row=(path,s)=>s.exists===false||s.data()==null?null:{path,data:s.data(),version:true};
 const rows=(path,s)=>s.docs.map(d=>row(path+'/'+d.id,d));
 const store={school,ownerUid:scope.uid,account:Object.freeze({uid:scope.uid,role:'owner',active:true}),
  async get(path){return row(path,await tx.get(ref(path,true)));},
  async batchGet(paths){return new Map(await Promise.all(paths.map(async p=>[p,await store.get(p)])));},
  async queryAll(path,key,value,_tx,limit=2000){
   if(!Number.isInteger(limit)||limit<1||limit>2000)fail(400,'Invalid record limit.');
   const result=await tx.get(ref(path,false).where(key,'==',value).limit(limit+1));
   if(result.docs.length>limit)fail(409,'Record limit exceeded. Reconcile before continuing.');
   return rows(path,result);
  },
  async list(path,{size=50,cursor='' }={}){
   if(![25,50].includes(size)||(cursor!==''&&!safeId(cursor)))fail(400,'Invalid cursor.');
   let q=ref(path,false).orderBy(FieldPath.documentId());
   if(cursor)q=q.startAfter(cursor);
   const result=await tx.get(q.limit(size+1)),page=result.docs.slice(0,size);
   return {rows:page.map(d=>row(path+'/'+d.id,d)),cursor:result.docs.length>size?page.at(-1).id:''};
  },
  write(path,data,version,mask,stamps=[]){
   pathParts(path,true);
   return {path,data,version,mask,stamps};
  },
  async transaction(operation){
   const {writes,result}=await operation(tx);
   if(!Array.isArray(writes)||writes.length>490)fail(409,'Operation exceeds safe transaction size.');
   const now=Timestamp.now();
   for(const w of writes){
    const target=ref(w.path,true),data={...w.data};
    for(const key of w.stamps)data[key]=now;
    if(Array.isArray(w.mask)){
     if(w.version!==true)fail(409,'Record changed. Reload and retry.');
     tx.update(target,data);
    }else if(w.version===true)tx.set(target,data);
    else tx.create(target,data);
   }
   return result;
  }
 };
 return store;
}
module.exports={safeId,fail,makeStore};
