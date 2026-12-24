'use strict';
const {makeStore,fail,safeId}=require('./tenant_student_store');
const {Timestamp}=require('firebase-admin/firestore');
const {version}=require('./tenant_admission');
const actions=['financeSetSalary','financeGenerateSalaries','payEmployeeSalary'];
const validId=x=>typeof x==='string'&&/^[A-Za-z0-9_-]{1,200}$/.test(x);
function schoolMonth(offset=0){const d=new Date(Date.now()+5*3600000);return new Date(Date.UTC(d.getUTCFullYear(),d.getUTCMonth()+offset,1)).toISOString().slice(0,7);}

const methods=['Cash','Bank Transfer','Bank Deposit','Easypaisa','JazzCash','Other'];
const max=100000000000;
const money=v=>Number.isSafeInteger(v)&&v>=0&&v<=max;
const text=(v,maxLength)=>typeof v==='string'&&v.trim().length<=maxLength?v.trim():fail(400,'Invalid payment text.');
function salaryAllocations(bills,amount){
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
async function payEmployeeSalary(db,uid,body){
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
    if(db.account.uid!==uid||db.account.role!=='owner'||db.account.active!==true)fail(403,'Verified school owner required.');
    const firstPath='finance_ledger/'+paymentId;
    const prior=await db.get(firstPath,tx);
    if(prior){
      if(prior.data.createdBy!==uid||prior.data.salaryRequest!==fingerprint)fail(409,'Payment reference already used.');
      return {writes:[],result:{receiptId:paymentId}};
    }
    const staff=await db.get('staff/'+staffId,tx);if(!staff)fail(409,'Employee record unavailable.');
    const rows=await db.queryAll('finance_salary_bills','staffId',staffId,tx,2000);
    if(rows.some(b=>{const d=b.data;return d.billId!==b.path.split('/').pop()||d.staffId!==staffId||d.category!=='salary'||d.currency!=='PKR'||!money(d.amountMinor)||d.amountMinor===0||!money(d.paidMinor)||d.paidMinor>d.amountMinor||d.status!==(d.paidMinor===d.amountMinor?'paid':d.paidMinor===0?'unpaid':'partial');}))fail(409,'Invalid employee salary records.');
    const allocations=salaryAllocations(rows,amountMinor);
    const actual=allocations.map(({bill,amountMinor})=>({billId:bill.path.split('/').pop(),amountMinor,paidMinor:bill.data.paidMinor,totalMinor:bill.data.amountMinor}));
    if(JSON.stringify(actual)!==JSON.stringify(expected))fail(409,'Salary balances or oldest-month allocation changed. Reload and review before paying.');
    const postedMonth=new Date(Date.now()+5*3600000).toISOString().slice(0,7);
    for(let i=1;i<allocations.length;i++)if(await db.get('finance_ledger/'+paymentId+'_'+i,tx))fail(409,'Payment reference collision.');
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
    return {writes,result:{receiptId:paymentId}};
  },{retryAborted:true});
}

async function salaryAction(scope,b){
 if(!actions.includes(b.action))fail(403,'Salary action unavailable.');
 return scope.runTransaction(async(tx,school)=>{
  if(b.action==='payEmployeeSalary')return payEmployeeSalary(makeStore(scope,tx,school),scope.uid,b);
  const rates=school.collection('finance_salary_rates'),bills=school.collection('finance_salary_bills'),staff=school.collection('staff'),now=Timestamp.now();
  const get=async ref=>(await tx.get(ref)).data();
  if(b.action==='financeSetSalary'){
   if(!validId(b.staffId)||!money(b.basicMinor)||!b.basicMinor||!money(b.allowanceMinor)||!money(b.bonusMinor)||!money(b.basicMinor+b.allowanceMinor+b.bonusMinor))fail(400,'Enter valid salary amounts.');
   const [s,old]=await Promise.all([get(staff.doc(b.staffId)),get(rates.doc(b.staffId))]);
   if(s?.active!==true||s.roleType!=='teacher')fail(409,'Choose an active teacher.');
   if(version(old?.updatedAt)!==b.expectedUpdatedAt)fail(409,'Salary rate changed. Refresh.');
   tx.set(rates.doc(b.staffId),{staffId:b.staffId,staffName:s.fullName??b.staffId,basicMinor:b.basicMinor,allowanceMinor:b.allowanceMinor,bonusMinor:b.bonusMinor,amountMinor:b.basicMinor+b.allowanceMinor+b.bonusMinor,notes:text(b.notes??'',1000),currency:'PKR',updatedBy:scope.uid,updatedAt:now,createdAt:old?.createdAt??now});
   return {};
  }
  if(![schoolMonth(),schoolMonth(-1)].includes(b.month)||!Array.isArray(b.staffIds)||!b.staffIds.length||b.staffIds.length>100||!b.staffIds.every(validId)||new Set(b.staffIds).size!==b.staffIds.length)fail(400,'Select up to 100 active teachers and current or previous month.');
  const pending=[];let existing=0,missingSetup=0;
  for(const sid of b.staffIds){
   const key='SAL-'+b.month.replace('-','')+'-'+sid,ref=bills.doc(key);
   const [s,r,old]=await Promise.all([get(staff.doc(sid)),get(rates.doc(sid)),get(ref)]);
   if(s?.active!==true||s.roleType!=='teacher')fail(409,'Teacher is no longer active.');
   if(old){if(old.billId!==key||old.staffId!==sid||old.month!==b.month||old.category!=='salary')fail(409,'Existing salary identity mismatch.');existing++;continue;}
   if(!r){missingSetup++;continue;}
   if(r.staffId!==sid||r.currency!=='PKR'||!money(r.basicMinor)||!r.basicMinor||!money(r.allowanceMinor)||!money(r.bonusMinor)||!money(r.amountMinor)||r.amountMinor!==r.basicMinor+r.allowanceMinor+r.bonusMinor)fail(409,'Salary setup inconsistent.');
   pending.push([ref,{billId:key,month:b.month,category:'salary',title:'Monthly salary',staffId:sid,staffName:s.fullName??sid,basicMinor:r.basicMinor,allowanceMinor:r.allowanceMinor,bonusMinor:r.bonusMinor,description:r.notes??'',amountMinor:r.amountMinor,paidMinor:0,status:'unpaid',currency:'PKR',generatedBy:scope.uid,createdAt:now,updatedAt:now}]);
  }
  for(const [ref,data] of pending)tx.create(ref,data);
  return {created:pending.length,existing,missingSetup};
 });
}
module.exports={salaryActions:actions,salaryAction,salaryAllocations};
