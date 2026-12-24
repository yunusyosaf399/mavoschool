'use strict';
const {fail,safeId}=require('./tenant_student_store');
const money=v=>Number.isSafeInteger(v)&&v>=0&&v<=100000000000;
const idOf=r=>r.path.split('/').at(-1);
const requireMoney=(v)=>{if(!money(v))fail(409,'Invalid original Quick Pay amounts. Reconcile the receipt first.');return v;};
const quickCorrectionKey=id=>'QP-'+id;
async function quickReversalPlan(db,tx,id){
 if(!safeId(id)||!safeId(quickCorrectionKey(id)))fail(400,'Invalid Quick Pay receipt reference.');
 const receipt=await db.get('finance_quick_payments/'+id,tx),s=receipt?.data.summary;
 if(!s||!safeId(s.studentId)||receipt.data.studentId!==s.studentId||!Array.isArray(s.allocations)||s.allocations.length>25)fail(409,'Quick Pay receipt is incomplete.');
 if(await db.get('finance_quick_reversal_links/'+id,tx))fail(409,'Quick Pay receipt has already been reversed.');
 const student=await db.get('students/'+s.studentId,tx);
 if(!student||student.data.status==='draft'||(s.allocations.length>0&&(student.data.active!==true||student.data.status!=='admitted')))fail(409,'Reconcile the student enrollment before reopening fees.');
 for(const k of ['cashMinor','allocatedMinor','advanceUsedMinor','advanceAddedMinor','advanceBeforeMinor','advanceBalanceMinor'])requireMoney(s[k]);
 if(!['Cash','Bank Transfer','Bank Deposit','Easypaisa','JazzCash','Other'].includes(s.method)||s.cashMinor+s.advanceUsedMinor!==s.allocatedMinor+s.advanceAddedMinor||
    s.advanceBeforeMinor-s.advanceUsedMinor+s.advanceAddedMinor!==s.advanceBalanceMinor||s.advanceUsedMinor>s.advanceBeforeMinor||
    (s.cashMinor===0&&s.advanceUsedMinor===0))fail(409,'Original Quick Pay receipt does not balance.');
 const expected=new Map(),allocations=[],seen=new Set();let allocated=0,cash=0,used=0;
 for(const a of s.allocations){
  if(!safeId(a?.billId)||seen.has(a.billId)||!['tuition','transport','one_time'].includes(a.category))fail(409,'Invalid original Quick Pay allocation.');
  seen.add(a.billId);
  for(const k of ['amountMinor','cashMinor','advanceMinor'])requireMoney(a[k]);
  if(a.amountMinor<=0||a.cashMinor+a.advanceMinor!==a.amountMinor)fail(409,'Invalid original Quick Pay allocation amount.');
  allocated+=a.amountMinor;cash+=a.cashMinor;used+=a.advanceMinor;
  if(a.cashMinor>0)expected.set(id+'_'+a.billId,{sourceId:a.billId,sourceType:'fee',category:a.category,amountMinor:a.cashMinor});
  allocations.push(a);
 }
 if(allocated!==s.allocatedMinor||used!==s.advanceUsedMinor||cash+s.advanceAddedMinor!==s.cashMinor)fail(409,'Original Quick Pay allocations do not balance.');
 if(s.advanceAddedMinor>0)expected.set(id+'_advance',{sourceId:s.studentId,sourceType:'fee_advance',category:'fee_advance',amountMinor:s.advanceAddedMinor});
 const entries=await db.queryAll('finance_ledger','quickPaymentId',id,tx,26);
 if(entries.length!==expected.size)fail(409,'Quick Pay ledger entries are incomplete.');
 const paths=[...allocations.map(a=>'finance_fee_bills/'+a.billId),...entries.map(r=>'finance_reversal_links/'+idOf(r)),'finance_student_advances/'+s.studentId];
 const records=await db.batchGet(paths,tx);
 for(const row of entries){
  const r=row.data,entryId=idOf(row),e=expected.get(entryId);
  if(!e||r.entryId!==entryId||r.direction!=='credit'||r.currency!=='PKR'||r.studentId!==s.studentId||r.method!==s.method||
    records.has('finance_reversal_links/'+entryId)||Object.keys(e).some(k=>r[k]!==e[k])||!safeId('REV-'+entryId))fail(409,'Quick Pay ledger does not reconcile or was already reversed.');
 }
 for(const row of entries)if(await db.get('finance_ledger/REV-'+idOf(row),tx))fail(409,'Reversal reference collision.');
 const billRows=allocations.map(a=>{
  const bill=records.get('finance_fee_bills/'+a.billId),b=bill?.data;
  if(!b||b.billId!==a.billId||b.currency!=='PKR'||b.status!==(b.paidMinor===b.amountMinor?'paid':b.paidMinor===0?'unpaid':'partial')||b.studentId!==s.studentId||b.category!==a.category||!money(b.amountMinor)||!money(b.paidMinor)||b.paidMinor>b.amountMinor||b.paidMinor<a.amountMinor)fail(409,'A Quick Pay bill no longer reconciles.');
  return {allocation:a,bill};
 });
 let wallet=null;
 if(s.advanceUsedMinor>0||s.advanceAddedMinor>0){
  wallet=records.get('finance_student_advances/'+s.studentId);
  // Conservative: undo only the most recent wallet-changing receipt,
  // in reverse order. Never refund advance that has been consumed later.
  if(!wallet||wallet.data.studentId!==s.studentId||wallet.data.lastPaymentId!==id||wallet.data.balanceMinor!==s.advanceBalanceMinor)
   fail(409,'The student advance has changed since this receipt. Reconcile newer advance transactions first.');
 }
 return {group:quickCorrectionKey(id),id,receipt,s,entries,billRows,wallet,
   summary:{group:quickCorrectionKey(id),quickPaymentId:id,amountMinor:s.cashMinor,sourceType:'quick_pay',displayName:s.studentName||'',method:s.method,
    originalDirection:'credit',originalIds:[id,...entries.map(idOf).sort()],allocatedMinor:s.allocatedMinor,advanceUsedMinor:s.advanceUsedMinor,advanceAddedMinor:s.advanceAddedMinor}};
}
function quickReversalWrites(db,p,uid,kind){
 const {s,id,group}=p,writes=[],correctionIds=[],postedMonth=new Date(Date.now()+5*3600000).toISOString().slice(0,7);
 for(const {allocation:a,bill} of p.billRows){
  const paidMinor=bill.data.paidMinor-a.amountMinor;
  const patch={paidMinor,status:paidMinor===0?'unpaid':paidMinor===bill.data.amountMinor?'paid':'partial',lastPaymentId:group,updatedBy:uid};
  writes.push(db.write(bill.path,patch,bill.version,Object.keys(patch),['updatedAt']));
 }
 if(p.wallet){
  // Restore the previous wallet pointer to allow reversing an earlier
  // wallet receipt after later ones have been undone. Old receipts lacking
  // the previous pointer are safely stopped at this boundary.
  const patch={balanceMinor:s.advanceBeforeMinor,lastPaymentId:s.advancePreviousPaymentId||group,updatedBy:uid};
  writes.push(db.write(p.wallet.path,patch,p.wallet.version,Object.keys(patch),['updatedAt']));
 }
 for(const row of p.entries){
  const r=row.data,original=idOf(row),reversalId='REV-'+original;
  correctionIds.push(reversalId);
  writes.push(db.write('finance_ledger/'+reversalId,{entryId:reversalId,direction:'debit',category:r.category,
   sourceType:r.sourceType+'_reversal',sourceId:r.sourceId,amountMinor:r.amountMinor,currency:'PKR',postedMonth,method:s.method,
   displayName:r.displayName||'',payerName:'',recipientName:r.payerName||'',studentId:s.studentId,staffId:'',
   classId:r.classId||'',className:r.className||'',billMonth:r.billMonth||'',subcategory:r.subcategory||'',
   reference:original,description:'Approved Quick Pay correction: '+kind,createdBy:uid,originalEntryId:original,correctionId:group},null,null,['createdAt']));
  writes.push(db.write('finance_reversal_links/'+original,{originalEntryId:original,reversalId,correctionId:group,studentId:s.studentId,staffId:''},null,null,['createdAt']));
 }
 // Public-to-linked-parent projection: amounts only, no reasons or reviewer.
 // Advance-only reversals produce no artificial cash ledger entry.
 writes.push(db.write('finance_quick_reversal_links/'+id,{studentId:s.studentId,paymentId:id,correctionId:group,cashMinor:s.cashMinor,
  allocatedMinor:s.allocatedMinor,advanceUsedMinor:s.advanceUsedMinor,advanceAddedMinor:s.advanceAddedMinor,
  advanceAllocations:p.billRows.filter(x=>x.allocation.advanceMinor>0).map(x=>({billId:x.allocation.billId,amountMinor:x.allocation.advanceMinor}))},null,null,['createdAt']));
 return {writes,correctionIds};
}

module.exports={quickReversalPlan,quickReversalWrites};
