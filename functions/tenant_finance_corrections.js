'use strict';
const {fail,safeId}=require('./tenant_student_store');
const {quickReversalPlan,quickReversalWrites}=require('./tenant_quick_reversal');
const {makeFinanceAuditStore,wire}=require('./tenant_finance_audit_store');
const {isDeepStrictEqual}=require('node:util');

const collections={fee:'finance_fee_bills',salary:'finance_salary_bills',recurring_expense:'finance_recurring_bills'};
const money=v=>Number.isSafeInteger(v)&&v>=0&&v<=100000000000;
const idOf=row=>row.path.split('/').at(-1);
const requestPath=id=>'finance_corrections/'+id;
const markerPath=id=>'finance_reversal_links/'+id;
function authorize(uid,user){if(user?.uid!==uid||user.role!=='owner'||user.active!==true)fail(403,'Verified school owner required.');}
function reasonOf(value){if(typeof value!=='string'||!value.trim()||value.trim().length>1000)fail(400,'A reason of 1–1000 characters is required.');return value.trim();}
async function plan(db,tx,id){
 const first=await db.get('finance_ledger/'+id,tx);
 if(!first)fail(404,'Original transaction not found.');
 const d=first.data;
 if(d.quickPaymentId||d.sourceType==='fee_advance')fail(409,'Quick Pay and advance receipts require the separate advance-aware correction workflow.');
 if(!['fee','salary','recurring_expense','direct_expense'].includes(d.sourceType))fail(400,'This transaction is not eligible for reversal.');
 const group=d.salaryPaymentId||id;
 if(!safeId(group))fail(409,'Invalid payment group.');
 const rows=d.salaryPaymentId?await db.queryAll('finance_ledger','salaryPaymentId',group,tx,100):[first];
 if(!rows.some(r=>idOf(r)===id)||!rows.some(r=>idOf(r)===group))fail(409,'Incomplete salary payment group.');
 if(d.sourceType==='salary'){
  const header=rows.find(r=>idOf(r)===group)?.data;let request;try{request=JSON.parse(header?.salaryRequest);}catch(_){fail(409,'Salary receipt header unavailable.');}
  if(!request||request.paymentId!==group||request.staffId!==d.staffId||request.method!==d.method||!Array.isArray(request.expected)||request.expected.length!==rows.length||request.amountMinor!==rows.reduce((n,r)=>n+r.data.amountMinor,0)||request.expected.some((a,i)=>!rows.some(r=>idOf(r)===(i===0?group:group+'_'+i)&&r.data.sourceId===a.billId&&r.data.amountMinor===a.amountMinor)))fail(409,'Incomplete salary receipt allocations.');
 }
 const paths=rows.flatMap(r=>[markerPath(idOf(r)),...(collections[r.data.sourceType]&&safeId(r.data.sourceId)?[collections[r.data.sourceType]+'/'+r.data.sourceId]:[])]);
 if(d.sourceType==='fee'&&safeId(d.studentId))paths.push('students/'+d.studentId);
 const records=await db.batchGet(paths,tx);
 if(d.sourceType==='fee'){
  const student=records.get('students/'+d.studentId)?.data;
  if(!student||student.active!==true||student.status!=='admitted')fail(409,'Fee reversal would reopen dues for a closed or unavailable student. Reconcile the enrollment first.');
 }
 const items=[],seen=new Set();let amount=0;
 for(const row of rows.sort((a,b)=>a.path.localeCompare(b.path))){
  const r=row.data,original=idOf(row);
  if(!safeId(original)||r.entryId!==original||r.sourceType!==d.sourceType||r.direction!==(d.sourceType==='fee'?'credit':'debit')||r.currency!=='PKR'||!money(r.amountMinor)||r.amountMinor===0||r.method!==d.method||r.staffId!==d.staffId||r.studentId!==d.studentId||r.quickPaymentId||records.has(markerPath(original)))fail(409,'Invalid, inconsistent or already reversed original transaction.');
  const col=collections[r.sourceType],bill=col?records.get(col+'/'+r.sourceId):null;
  if(col){
   const b=bill?.data;
   if(!b||b.billId!==r.sourceId||b.currency!=='PKR'||b.status!==(b.paidMinor===b.amountMinor?'paid':b.paidMinor===0?'unpaid':'partial')||seen.has(bill.path)||!money(b.amountMinor)||!money(b.paidMinor)||b.paidMinor>b.amountMinor||b.paidMinor<r.amountMinor||
     (r.sourceType==='fee'&&b.studentId!==r.studentId)||(r.sourceType==='salary'&&b.staffId!==r.staffId))fail(409,'The original bill no longer reconciles. Review the account first.');
   seen.add(bill.path);
  }
  amount+=r.amountMinor;
  if(!money(amount))fail(409,'Correction amount exceeds safe limit.');
  items.push({row,bill});
 }
 return {group,items,amount,d};
}
const summary=p=>({group:p.group,amountMinor:p.amount,sourceType:p.d.sourceType,displayName:p.d.displayName||'',method:p.d.method,originalDirection:p.d.direction,originalIds:p.items.map(i=>idOf(i.row))});
async function financeCorrectionAction(db,uid,b){
 if(b.action==='financeCorrectionList'){
  authorize(uid,db.account);
  if(typeof (b.cursor??'')!=='string'||(b.cursor??'').length>5000)fail(400,'Invalid page cursor.');
  const page=await db.list('finance_corrections',{size:50,cursor:b.cursor||''});
  return {rows:page.rows.map(r=>({...r.data,id:idOf(r)})),cursor:page.cursor};
 }
 return db.transaction(async tx=>{
  authorize(uid,db.account);
  if(b.action==='financeCorrectionSubmit'){
   if(!safeId(b.entryId)&&!safeId(b.quickPaymentId))fail(400,'Select an original transaction.');
   let quickId=b.quickPaymentId;
   if(!quickId){const original=await db.get('finance_ledger/'+b.entryId,tx);quickId=original?.data.quickPaymentId||'';}
   if(quickId&&!safeId(quickId))fail(409,'Invalid Quick Pay group.');
   const reason=reasonOf(b.reason);
   if(!['recording_error','funds_returned'].includes(b.kind))fail(400,'Select the correction type.');
   const p=quickId?await quickReversalPlan(db,tx,quickId):await plan(db,tx,b.entryId),path=requestPath(p.group),old=await db.get(path,tx);
   if(old){
    if(old.data.status==='pending'&&old.data.requestedBy===uid&&old.data.reason===reason&&old.data.kind===b.kind)return {writes:[],result:{id:p.group,status:'pending'}};
    fail(409,'A correction request already exists for this receipt.');
   }
   const data={...(quickId?p.summary:summary(p)),kind:b.kind,reason,status:'pending',requestedBy:uid};
   return {writes:[db.write(path,data,null,null,['requestedAt'])],result:{id:p.group,status:'pending'}};
  }
  if(b.action!=='financeCorrectionReview'||!safeId(b.id)||!['approve','reject'].includes(b.decision))fail(400,'Invalid correction decision.');
  if(uid!==db.ownerUid)fail(403,'Only the owner can approve or reject financial corrections.');
  const note=reasonOf(b.note),path=requestPath(b.id),req=await db.get(path,tx);
  if(!req)fail(404,'Correction request not found.');
  const q=req.data,target=b.decision==='approve'?'approved':'rejected';
  if(q.status===target){if(q.reviewedBy!==uid||q.reviewNote!==note||target==='approved'&&b.confirmed!==true)fail(409,'Correction was already reviewed with a different note.');return {writes:[],result:{id:b.id,status:target,correctionIds:q.correctionIds??[]}};}
  if(q.status!=='pending')fail(409,'This correction has already been reviewed.');
  const review={status:target,reviewedBy:uid,reviewNote:note};
  if(target==='rejected')return {writes:[db.write(path,review,req.version,Object.keys(review),['reviewedAt'])],result:{id:b.id,status:target}};
  if(b.confirmed!==true)fail(400,'Confirm that this correction reflects the actual cash movement or recording error.');
  if(q.sourceType==='quick_pay'){
   const p=await quickReversalPlan(db,tx,q.quickPaymentId);
   if(p.group!==b.id||!isDeepStrictEqual(p.summary,Object.fromEntries(Object.keys(p.summary).map(k=>[k,q[k]]))))fail(409,'Original Quick Pay receipt changed.');
   const {writes,correctionIds}=quickReversalWrites(db,p,uid,q.kind);
   writes.push(db.write(path,{...review,correctionIds},req.version,[...Object.keys(review),'correctionIds'],['reviewedAt']));
   return {writes,result:{id:b.id,status:target,correctionIds}};
  }
  const p=await plan(db,tx,b.id);
  if(!isDeepStrictEqual(summary(p),Object.fromEntries(Object.keys(summary(p)).map(k=>[k,q[k]]))))fail(409,'Original receipt changed. Do not approve.');
  const writes=[],correctionIds=[],postedMonth=new Date(Date.now()+5*3600000).toISOString().slice(0,7);
  for(const {row,bill} of p.items){
   const r=row.data,original=idOf(row);
   // Separate namespace plus create-only links prevent a second reversal.
   const reversalId='REV-'+original;
   if(!safeId(reversalId))fail(409,'Original transaction reference is too long.');
   if(await db.get('finance_ledger/'+reversalId,tx))fail(409,'Reversal reference collision.');
   correctionIds.push(reversalId);
   if(bill){
    const paidMinor=bill.data.paidMinor-r.amountMinor;
    const patch={paidMinor,status:paidMinor===0?'unpaid':paidMinor===bill.data.amountMinor?'paid':'partial',updatedBy:uid,lastPaymentId:reversalId};
    if(r.sourceType==='salary')patch.lastSalaryNotificationId=reversalId;
    writes.push(db.write(bill.path,patch,bill.version,Object.keys(patch),['updatedAt']));
   }
   const reversal={entryId:reversalId,direction:r.direction==='credit'?'debit':'credit',category:r.category||'expense',
    sourceType:r.sourceType+'_reversal',sourceId:r.sourceId,amountMinor:r.amountMinor,currency:'PKR',postedMonth,
    method:r.method,displayName:r.displayName||'',payerName:r.recipientName||'',recipientName:r.payerName||'',
    studentId:r.studentId||'',staffId:r.staffId||'',classId:r.classId||'',className:r.className||'',billMonth:r.billMonth||'',
    subcategory:r.subcategory||'',expenseCategory:r.expenseCategory||'',reference:original,description:'Approved financial correction: '+q.kind,
    createdBy:uid,originalEntryId:original,correctionId:b.id};
   writes.push(db.write('finance_ledger/'+reversalId,reversal,null,null,['createdAt']));
   writes.push(db.write(markerPath(original),{originalEntryId:original,reversalId,correctionId:b.id,studentId:r.studentId||'',staffId:r.staffId||''},null,null,['createdAt']));
  }
  writes.push(db.write(path,{...review,correctionIds},req.version,[...Object.keys(review),'correctionIds'],['reviewedAt']));
  return {writes,result:{id:b.id,status:target,correctionIds}};
 },{retryAborted:true});
}

const correctionActions=['financeCorrectionList','financeCorrectionSubmit','financeCorrectionReview'];
async function tenantCorrection(scope,b){if(!correctionActions.includes(b.action))fail(400,'Unknown correction action.');return scope.runTransaction(async(tx,school)=>wire(await financeCorrectionAction(makeFinanceAuditStore(scope,tx,school),scope.uid,b)));}
module.exports={correctionActions,tenantCorrection};
