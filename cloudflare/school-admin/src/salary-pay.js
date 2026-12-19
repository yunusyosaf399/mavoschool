import {financeActor} from './quick-pay.js';
import {fail,safeId} from './policy.js';
const methods=['Cash','Bank Transfer','Bank Deposit','Easypaisa','JazzCash','Other'];
const max=100000000000;
const money=v=>Number.isSafeInteger(v)&&v>=0&&v<=max;
const text=(v,maxLength)=>typeof v==='string'&&v.trim().length<=maxLength?v.trim():fail(400,'Invalid payment text.');
export function salaryAllocations(bills,amount){
  if(!money(amount)||amount===0)fail(400,'Enter a positive salary payment.');
  const sorted=[...bills].sort((a,b)=>a.data.month.localeCompare(b.data.month)||a.path.localeCompare(b.path));
  let remaining=amount;
  const allocations=[];
  for(const bill of sorted){
    const d=bill.data;
    if(!money(d.amountMinor)||!money(d.paidMinor)||d.paidMinor>d.amountMinor||!/^\d{4}-(0[1-9]|1[0-2])$/.test(d.month))fail(409,'Invalid salary bill. Review accounts before payment.');
    const applied=Math.min(remaining,d.amountMinor-d.paidMinor);
    if(applied>0){allocations.push({bill,amountMinor:applied});remaining-=applied;}
  }
  if(remaining!==0)fail(409,'Payment exceeds the outstanding salary balance.');
  if(allocations.length>100)fail(400,'Choose an amount covering at most 100 salary bills.');
  return allocations;
}
export async function payEmployeeSalary(db,uid,body){
  const {staffId,paymentId,amountMinor,method}=body;
  if(!safeId(staffId)||!/^[A-Za-z0-9]{20}$/.test(paymentId||'')||!money(amountMinor)||amountMinor===0||!methods.includes(method))fail(400,'Invalid salary payment.');
  const reference=text(body.reference??'',200),notes=text(body.notes??'',500);
  if(!Array.isArray(body.expected)||body.expected.length>100||body.expected.length===0)fail(400,'Review salary allocation first.');
  const expected=body.expected.map(a=>{
    if(!safeId(a?.billId)||!money(a.amountMinor)||a.amountMinor===0||!money(a.paidMinor)||!money(a.totalMinor))fail(400,'Invalid expected allocation.');
    return {billId:a.billId,amountMinor:a.amountMinor,paidMinor:a.paidMinor,totalMinor:a.totalMinor};
  });
  const fingerprint=JSON.stringify({staffId,paymentId,amountMinor,method,reference,notes,expected});
  return db.transaction(async tx=>{
    const account=await db.get('users/'+uid,tx),mode=(await db.get('school_admin_control/mode',tx))?.data?.mode;
    financeActor(uid,account?.data,mode);
    const firstPath='finance_ledger/'+paymentId;
    const prior=await db.get(firstPath,tx);
    if(prior){
      if(prior.data.createdBy!==uid||prior.data.salaryRequest!==fingerprint)fail(409,'Payment reference already used.');
      return {writes:[],result:{receiptId:paymentId}};
    }
    const rows=await db.queryAll('finance_salary_bills','staffId',staffId,tx,2000);
    if(rows.some(b=>b.data.staffId!==staffId||b.data.category!=='salary'))fail(409,'Invalid employee salary records.');
    const allocations=salaryAllocations(rows,amountMinor);
    const actual=allocations.map(({bill,amountMinor})=>({billId:bill.path.split('/').pop(),amountMinor,paidMinor:bill.data.paidMinor,totalMinor:bill.data.amountMinor}));
    if(JSON.stringify(actual)!==JSON.stringify(expected))fail(409,'Salary balances or oldest-month allocation changed. Reload and review before paying.');
    const postedMonth=new Date(Date.now()+5*3600000).toISOString().slice(0,7);
    const writes=[];
    for(let i=0;i<allocations.length;i++){
      const {bill,amountMinor:amount}=allocations[i],d=bill.data,id=i===0?paymentId:paymentId+'_'+i;
      const paidMinor=d.paidMinor+amount;
      writes.push(db.write(bill.path,{paidMinor,status:paidMinor===d.amountMinor?'paid':'partial',lastPaymentId:id,lastSalaryNotificationId:id,updatedBy:uid},bill.version,['paidMinor','status','lastPaymentId','lastSalaryNotificationId','updatedBy'],['updatedAt']));
      writes.push(db.write('finance_ledger/'+id,{
        entryId:id,direction:'debit',category:'salary',subcategory:d.subcategory||'',sourceType:'salary',sourceId:bill.path.split('/').pop(),
        amountMinor:amount,currency:'PKR',displayName:d.staffName||'',payerName:'',recipientName:d.staffName||'',
        studentId:'',staffId,classId:'',className:'',billMonth:d.month,postedMonth,method,reference,description:notes,createdBy:uid,
        salaryPaymentId:paymentId,...(i===0?{salaryRequest:fingerprint}:{}),
      },null,null,['createdAt']));
    }
    // Durable, server-only notification job in the same commit as the debit.
    // One event for the complete payment, even if several months are settled.
    writes.push(db.write('school_salary_events/'+paymentId,{
      staffId,paymentId,amountMinor,months:[...new Set(allocations.map(a=>a.bill.data.month))].join(','),
      remainingMinor:rows.reduce((n,b)=>n+b.data.amountMinor-b.data.paidMinor,0)-amountMinor,
      status:'pending',cursor:'',leaseUntil:'',nextAttemptAt:'',attempts:0,
      createdAt:new Date().toISOString(),
    }));
    return {writes,result:{receiptId:paymentId}};
  },{retryAborted:true});
}
