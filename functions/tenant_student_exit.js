'use strict';
// Ported from the original school-admin module. Owner identity and data paths
// are provided by the verified tenant transaction, never legacy constants.
const {safeId,fail}=require('./tenant_student_store');
const {libraryClearance,requireLibraryClearance}=require('./tenant_exit_library');
const {sourceSession,verifyClosingStudent}=require('./tenant_year_closing');
const {requireDismissalDecision}=require('./tenant_student_discipline');
const {enrollmentStatus,studentStatusMutation,studentFeeBalances}=require('./tenant_student_status');

const exits=['graduated','withdrawn','dismissed'];
const departments=['accounts','library','property','academic'];
const pathFor=id=>'student_exit_clearances/'+id;
const pkDate=()=>new Date(Date.now()+5*3600000).toISOString().slice(0,10);
const money=n=>Number.isSafeInteger(n)&&n>=0;
const fmt=n=>'Rs '+(n/100).toLocaleString('en-US',{minimumFractionDigits:2,maximumFractionDigits:2});
function add(a,b){const n=a+b;if(!money(n))fail(409,'Invalid financial total. Reconcile accounts.');return n;}
function required(v){if(typeof v!=='string'||!v.trim()||v.trim().length>1000)fail(400,'Enter a reason or evidence reference (1–1000 characters).');return v.trim();}
function auth(uid,u){if(u?.uid!==uid||u.role!=='owner')fail(403,'Owner or principal access required.');}
function owner(db,uid){if(uid!==db.ownerUid)fail(403,'Only the owner may finalize a student exit or refund an advance.');}
async function balances(db,tx,id){
 const fees=await studentFeeBalances(db,tx,id);
 const sales=await db.queryAll('inventory_sales','customerId',id,tx,2000);
 let materialMinor=0,unpaidSales=0;
 for(const {data:s} of sales){
  if(s.customerType!=='student')continue;
  if(!money(s.totalMinor)||!money(s.paidMinor)||s.paidMinor>s.totalMinor)fail(409,'Material balance cannot be verified. Reconcile inventory sales.');
  const due=s.totalMinor-s.paidMinor;materialMinor=add(materialMinor,due);if(due)unpaidSales++;
 }
 const wallet=await db.get('finance_student_advances/'+id,tx),advanceMinor=wallet?.data.balanceMinor??0;
 if(!money(advanceMinor)||wallet&&wallet.data.studentId!==id)fail(409,'Advance balance cannot be verified.');
 return {feeMinor:fees.outstandingMinor,unpaidBills:fees.unpaidBills,materialMinor,unpaidSales,advanceMinor,checkedBills:fees.checkedBills,wallet};
}
function publicBalance({wallet,...rest}){return rest;}
function requireZero(b){
 if(b.feeMinor||b.materialMinor||b.advanceMinor)fail(409,'Exit clearance blocked. Fee dues: '+fmt(b.feeMinor)+'; material dues: '+fmt(b.materialMinor)+'; unused advance: '+fmt(b.advanceMinor)+'. Settle all dues and refund or allocate the remaining advance first.');
}
function currentMatches(c,d){
 return c.expectedStatus===enrollmentStatus(d)&&c.expectedChangeId===(d.lastStatusChangeId??'')&&c.classId===d.classId;
}
const exitActions=['studentExitList','studentExitGet','studentExitCreate','studentExitReview','studentExitFinalize','studentExitReject','studentExitRefundAdvance'];
async function studentExitAction(db,uid,b){
 if(b.action==='studentExitList'){
  auth(uid,db.account);
  if(typeof (b.cursor??'')!=='string'||(b.cursor??'').length>5000)fail(400,'Invalid cursor.');
  const page=await db.list('student_exit_clearances',{size:50,cursor:b.cursor||''});
  return {rows:page.rows.map(r=>r.data),cursor:page.cursor};
 }
 if(!safeId(b.id))fail(400,'Select a valid student.');
 return db.transaction(async tx=>{
  const account=db.account;auth(uid,account);
  const id=b.id,path=pathFor(id),student=await db.get('students/'+id,tx),record=await db.get(path,tx),c=record?.data;
  if(!student||student.data.status==='draft')fail(409,'Only admitted students may use exit clearance.');
  const d=student.data;
  if(b.action==='studentExitGet')return {writes:[],result:{case:c??null,balances:publicBalance(await balances(db,tx,id)),library:await libraryClearance(db,tx,id),currentStatus:enrollmentStatus(d),lastChangeId:d.lastStatusChangeId??''}};
  if(b.action==='studentExitCreate'){
   if(!safeId(b.operationId)||!exits.includes(b.target))fail(400,'Select an exit status.');
   const reason=required(b.reason);
   if(c?.operationId===b.operationId){
    if(c.requestedBy!==uid||c.target!==b.target||c.reason!==reason)fail(409,'Request reference already used.');
    return {writes:[],result:{case:c}};
   }
   if(b.yearClosingSourceId!==undefined){
    owner(db,uid);
    if(b.target!=='graduated')fail(400,'Academic closing can only request graduation.');
    const source=await sourceSession(tx,db.school,b.yearClosingSourceId);
    await verifyClosingStudent(tx,db.school,source,id,d);
   }
   if(c?.state==='pending')fail(409,'An exit request is already pending. Open its clearance register.');
   if(await db.get(path+'/cases/'+b.operationId,tx)||await db.get('students/'+id+'/status_history/'+b.operationId,tx))fail(409,'Exit operation reference already used.');
   const previous=enrollmentStatus(d);
   if(c?.state==='approved'&&c.target===previous&&c.approvedStatusChangeId===(d.lastStatusChangeId??'')&&b.target===previous)fail(409,'This enrollment already has approved clearance.');
   if(previous!==b.expectedStatus||(d.lastStatusChangeId??'')!==b.expectedChangeId)fail(409,'Enrollment changed. Reload the student.');
   if(previous===b.target&&!/^\d{4}-\d{2}-\d{2}$/.test(d.enrollmentStatusDate||''))fail(409,'This historical exit lacks a verified effective date. Contact the owner.');
   if((b.target==='dismissed'||previous==='dismissed'||exits.includes(previous))&&uid!==db.ownerUid)owner(db,uid);
   const dismissal=b.target==='dismissed'&&previous!=='dismissed'?await requireDismissalDecision(db,tx,id,d,b.disciplineId):null;
   const row={...(dismissal?{disciplineId:dismissal.data.id}:{}),studentId:id,studentName:d.fullName||'',admissionNo:d.admissionNo||id,classId:d.classId||'',operationId:b.operationId,
    expectedStatus:previous,expectedChangeId:d.lastStatusChangeId??'',target:b.target,reason,state:'pending',checks:{},requestedBy:uid,requestedDate:pkDate(),revision:0};
   return {writes:[db.write(path,row,record?.version,undefined,['requestedAt'])],result:{case:row}};
  }
  if(!c||c.operationId!==b.operationId)fail(409,'Exit request changed. Reload.');
  if(b.action==='studentExitFinalize'&&c.state==='approved')return {writes:[],result:{case:c}};
  if(c.state!=='pending')fail(409,'This request has already been reviewed.');
  if(b.revision!==c.revision)fail(409,'Exit review changed. Reload and review again.');
  if(b.action==='studentExitReject'){
   owner(db,uid);
   const patch={state:'rejected',reviewNote:required(b.note),reviewedBy:uid,revision:c.revision+1};
   return {writes:[db.write(path,patch,record.version,Object.keys(patch),['reviewedAt']),
     db.write(path+'/cases/'+c.operationId,{...c,...patch},null,null,['reviewedAt'])],result:{case:{...c,...patch}}};
  }
  if(!currentMatches(c,d))fail(409,'Enrollment or class changed. Reject this request and create a fresh one.');
  if(b.action==='studentExitReview'){
   if(!departments.includes(b.department)||typeof b.cleared!=='boolean')fail(400,'Select a clearance department.');
   const note=required(b.note);
   if(b.department==='accounts'&&b.cleared)requireZero(await balances(db,tx,id));
   if(b.department==='library'&&b.cleared)await requireLibraryClearance(db,tx,id);
   const checks={...c.checks,[b.department]:{cleared:b.cleared,note,by:uid,date:pkDate()}};
   const patch={checks,revision:c.revision+1};
   // Retain every review, even if a department later changes its decision.
   return {writes:[db.write(path,patch,record.version,Object.keys(patch),['updatedAt']),
    db.write(path+'/events/'+c.operationId+'-'+String(patch.revision),{caseId:c.operationId,department:b.department,...checks[b.department]},null,null,['recordedAt'])],result:{case:{...c,...patch}}};
  }
  if(b.action==='studentExitRefundAdvance'){
   owner(db,uid);
   if(b.confirmed!==true||!safeId(b.refundId)||!['Cash','Bank Transfer','Bank Deposit','Easypaisa','JazzCash','Other'].includes(b.method))fail(400,'Confirm the actual advance refund and payment method.');
   const note=required(b.note),reference=required(b.reference),finance=await balances(db,tx,id);
   if(finance.feeMinor||finance.materialMinor)fail(409,'Settle outstanding fees and material dues before refunding the advance.');
   if(!finance.wallet||finance.advanceMinor<=0||b.expectedAdvanceMinor!==finance.advanceMinor)fail(409,'Advance balance changed or is already zero. Refresh.');
   const ledgerId='EXITREF-'+b.refundId;
   if(!safeId(ledgerId)||await db.get('finance_ledger/'+ledgerId,tx))fail(409,'Refund reference already used. Refresh.');
   const walletPatch={balanceMinor:0,lastPaymentId:ledgerId,updatedBy:uid};
   const checks={...c.checks};delete checks.accounts;
   const patch={checks,revision:c.revision+1,advanceRefund:{ledgerId,amountMinor:finance.advanceMinor,method:b.method,reference,by:uid,date:pkDate()}};
   const ledger={entryId:ledgerId,sourceType:'fee_advance_reversal',sourceId:id,studentId:id,staffId:'',displayName:d.fullName||'',payerName:'',recipientName:d.guardianName||d.fullName||'',direction:'debit',category:'fee_advance',currency:'PKR',postedMonth:pkDate().slice(0,7),amountMinor:finance.advanceMinor,method:b.method,reference,description:'Student exit advance refund',createdBy:uid,classId:d.classId||'',className:'',billMonth:'',subcategory:'',exitClearanceId:c.operationId};
   return {writes:[db.write(finance.wallet.path,walletPatch,finance.wallet.version,Object.keys(walletPatch),['updatedAt']),
    db.write('finance_ledger/'+ledgerId,ledger,null,null,['createdAt']),db.write(path,patch,record.version,Object.keys(patch),['updatedAt']),
    db.write(path+'/events/'+c.operationId+'-'+String(patch.revision),{caseId:c.operationId,department:'accounts',type:'advance_refund',...patch.advanceRefund,note},null,null,['recordedAt'])],result:{case:{...c,...patch}}};
  }
  if(b.action!=='studentExitFinalize')fail(400,'Invalid exit clearance action.');
  owner(db,uid);
  if(b.confirmed!==true||departments.some(k=>c.checks?.[k]?.cleared!==true))fail(409,'All four departments must confirm clearance before owner approval.');
  const note=required(b.note),finance=await balances(db,tx,id);requireZero(finance);
  const library=await requireLibraryClearance(db,tx,id);
  const dismissal=c.target==='dismissed'&&c.expectedStatus!=='dismissed'?await requireDismissalDecision(db,tx,id,d,c.disciplineId):null;
  let mutation={writes:[],result:{id,status:c.target}},statusChangeId=c.expectedChangeId,effectiveDate=d.enrollmentStatusDate;
  // Historical exits can be cleared retrospectively without rewriting their date.
  if(c.expectedStatus!==c.target){
   mutation=await studentStatusMutation(db,tx,uid,account,{id,status:c.target,expectedStatus:c.expectedStatus,expectedChangeId:c.expectedChangeId,operationId:c.operationId,reason:c.reason},true);
   statusChangeId=c.operationId;effectiveDate=pkDate();
  }
  const patch={state:'approved',reviewNote:note,reviewedBy:uid,approvedStatusChangeId:statusChangeId,effectiveDate,financialClearance:publicBalance(finance),libraryClearance:{outstandingCount:library.outstandingCount},revision:c.revision+1};
  const decisionWrites=dismissal?[db.write(dismissal.path,{consumedBy:c.operationId,consumedDate:pkDate(),revision:dismissal.data.revision+1},dismissal.version,['consumedBy','consumedDate','revision'],['consumedAt'])]:[];
  return {writes:[...mutation.writes,...decisionWrites,db.write(path,patch,record.version,Object.keys(patch),['reviewedAt']),
    db.write(path+'/cases/'+c.operationId,{...c,...patch},null,null,['reviewedAt'])],result:{case:{...c,...patch}}};
 },{retryAborted:true});
}

module.exports={exitActions,studentExitAction,balances,requireZero};
