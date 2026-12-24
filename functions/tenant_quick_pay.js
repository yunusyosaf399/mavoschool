'use strict';
const {makeStore,fail,safeId}=require('./tenant_student_store');

const MAX=100000000000, MAX_BILLS=25;
const methods=['Cash','Bank Transfer','Bank Deposit','Easypaisa','JazzCash','Other'];
const integer=(v,min=0)=>Number.isSafeInteger(v)&&v>=min&&v<=MAX;
const sum=items=>items.reduce((a,b)=>a+b,0);
const text=(v,max=200)=>typeof v==='string'&&v.trim().length<=max?v.trim():fail(400,'Invalid payment text.');
function settlement(cash,balance,useAdvance,allocated){
  if(!integer(cash)||!integer(balance)||!integer(allocated)||typeof useAdvance!=='boolean')fail(400,'Invalid money amount.');
  const used=useAdvance?Math.min(balance,allocated):0;
  const cashApplied=allocated-used;
  if(cashApplied>cash)fail(400,'Allocation exceeds cash and available advance.');
  const deposit=cash-cashApplied,newBalance=balance-used+deposit;
  if(!integer(newBalance)||cash===0&&used===0)fail(400,'No payment or balance exceeds limit.');
  return {cash,allocated,used,cashApplied,deposit,newBalance};
}
function normalized(body){
  if(!safeId(body.studentId)||!/^[A-Za-z0-9]{20}$/.test(body.paymentId||'')||!integer(body.cashMinor)||!integer(body.expectedAdvanceMinor)||typeof body.useAdvance!=='boolean'||typeof body.saveAdvance!=='boolean'||!methods.includes(body.method))fail(400,'Invalid Quick Pay request.');
  if(!Array.isArray(body.allocations)||body.allocations.length>MAX_BILLS)fail(400,'Select at most 25 bills per receipt.');
  const seen=new Set();
  const allocations=body.allocations.map(a=>{
    if(!a||!safeId(a.billId)||seen.has(a.billId)||!integer(a.amountMinor,1)||!integer(a.expectedPaidMinor)||!integer(a.expectedTotalMinor,1)||a.expectedPaidMinor+a.amountMinor>a.expectedTotalMinor)fail(400,'Invalid or duplicate bill allocation.');
    seen.add(a.billId);
    return {billId:a.billId,amountMinor:a.amountMinor,expectedPaidMinor:a.expectedPaidMinor,expectedTotalMinor:a.expectedTotalMinor};
  });
  // Preserve reviewed allocation order. Advance is applied to those rows first.
  return {studentId:body.studentId,paymentId:body.paymentId,cashMinor:body.cashMinor,expectedAdvanceMinor:body.expectedAdvanceMinor,useAdvance:body.useAdvance,saveAdvance:body.saveAdvance,method:body.method,payerName:text(body.payerName),reference:text(body.reference||''),notes:text(body.notes||'',500),allocations};
}
async function quickPay(db,uid,body){
  const b=normalized(body),signature=JSON.stringify(b),receiptPath='finance_quick_payments/'+b.paymentId;
  return db.transaction(async tx=>{
    if(db.account.uid!==uid||db.account.role!=='owner'||db.account.active!==true)fail(403,'Verified school owner required.');
    const previous=await db.get(receiptPath,tx);
    if(previous){
      if(previous.data.createdBy!==uid||previous.data.requestSignature!==signature)fail(409,'Receipt ID already used for a different payment.');
      return {writes:[],result:{receiptId:b.paymentId,...previous.data.summary}};
    }
    const student=await db.get('students/'+b.studentId,tx);
    if(!student||student.data.status==='draft'||!student.data.fullName)fail(404,'Student not found.');
    const walletPath='finance_student_advances/'+b.studentId,wallet=await db.get(walletPath,tx),balance=wallet?.data.balanceMinor??0;
    if(wallet&&wallet.data.studentId!==b.studentId||!integer(balance)||balance!==b.expectedAdvanceMinor)fail(409,'Advance balance changed. Refresh and review the payment again.');
    const allocated=sum(b.allocations.map(x=>x.amountMinor));
    const totals=settlement(b.cashMinor,balance,b.useAdvance,allocated);
    if(totals.deposit>0&&(student.data.active!==true||student.data.status!=='admitted'))fail(409,'New advance deposits are not allowed for closed enrollments.');
    if(totals.deposit>0&&!b.saveAdvance)fail(400,'Confirm storing the remaining cash as student advance, or adjust the amount.');
    const bills=[];
    for(const a of b.allocations){
      const bill=await db.get('finance_fee_bills/'+a.billId,tx),d=bill?.data;
      if(!d||d.billId!==a.billId||d.currency!=='PKR'||!['unpaid','partial'].includes(d.status)||d.studentId!==b.studentId||!['tuition','transport','one_time'].includes(d.category)||d.paidMinor!==a.expectedPaidMinor||d.amountMinor!==a.expectedTotalMinor||a.amountMinor>d.amountMinor-d.paidMinor)fail(409,'A selected bill changed or does not belong to this student. Refresh and review again.');
      bills.push({a,bill,d});
    }
    // Local school date (Pakistan) is computed on the trusted server.
    const postedMonth=new Date(Date.now()+5*3600000).toISOString().slice(0,7);
    const common={currency:'PKR',direction:'credit',postedMonth,method:b.method,reference:b.reference,description:b.notes,createdBy:uid,studentId:b.studentId,displayName:student.data.fullName,payerName:b.payerName||student.data.fullName,recipientName:'',staffId:'',quickPaymentId:b.paymentId};
    const writes=[],rows=[];
    let advanceLeft=totals.used;
    for(const {a,bill,d} of bills){
      const advanceMinor=Math.min(advanceLeft,a.amountMinor),cashMinor=a.amountMinor-advanceMinor;
      advanceLeft-=advanceMinor;
      const ledgerId=b.paymentId+'_'+a.billId;
      // Only new cash enters the cash ledger. Advance application is recorded
      // in the immutable Quick Pay receipt, not as a second cash credit.
      if(cashMinor>0){
        writes.push(db.write('finance_ledger/'+ledgerId,{...common,entryId:ledgerId,sourceType:'fee',sourceId:a.billId,category:d.category,subcategory:d.subcategory||'',classId:d.classId||'',className:d.className||'',billMonth:d.month||'',amountMinor:cashMinor},null,null,['createdAt']));
      }
      const paidMinor=d.paidMinor+a.amountMinor;
      writes.push(db.write(bill.path,{paidMinor,status:paidMinor===d.amountMinor?'paid':'partial',lastPaymentId:cashMinor>0?ledgerId:b.paymentId,updatedBy:uid},bill.version,['paidMinor','status','lastPaymentId','updatedBy'],['updatedAt']));
      rows.push({billId:a.billId,title:d.title||d.category,month:d.month||'',category:d.category,amountMinor:a.amountMinor,cashMinor,advanceMinor,remainingMinor:d.amountMinor-paidMinor});
    }
    if(totals.deposit>0){
      const id=b.paymentId+'_advance';
      writes.push(db.write('finance_ledger/'+id,{...common,entryId:id,sourceType:'fee_advance',sourceId:b.studentId,category:'fee_advance',subcategory:'',classId:student.data.classId||'',className:'',billMonth:'',amountMinor:totals.deposit},null,null,['createdAt']));
    }
    if(totals.used>0||totals.deposit>0){
      writes.push(db.write(walletPath,{studentId:b.studentId,balanceMinor:totals.newBalance,lastPaymentId:b.paymentId,updatedBy:uid},wallet?.version,null,['updatedAt']));
    }
    const summary={studentId:b.studentId,studentName:student.data.fullName,payerName:common.payerName,method:b.method,reference:b.reference,postedMonth,cashMinor:totals.cash,allocatedMinor:totals.allocated,advanceUsedMinor:totals.used,advanceAddedMinor:totals.deposit,advanceBeforeMinor:balance,advancePreviousPaymentId:wallet?.data.lastPaymentId||'',advanceBalanceMinor:totals.newBalance,allocations:rows};
    writes.push(db.write(receiptPath,{studentId:b.studentId,createdBy:uid,requestSignature:signature,summary},null,null,['createdAt']));
    return {writes,result:{receiptId:b.paymentId,...summary}};
  });
}

async function tenantQuickPay(scope,body){if(body.action!=='quickPay')fail(400,'Unknown Quick Pay action.');return scope.runTransaction((tx,school)=>quickPay(makeStore(scope,tx,school),scope.uid,body));}
module.exports={tenantQuickPay,settlement};
