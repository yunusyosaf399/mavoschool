'use strict';
const {TenantAccessError}=require('./tenant_authorization');
const {Timestamp}=require('firebase-admin/firestore');
const {version}=require('./tenant_admission');
const {isDeepStrictEqual}=require('node:util');
const fail=(m,s=400)=>{throw new TenantAccessError(m,s);};
const id=x=>typeof x==='string'&&/^[A-Za-z0-9_-]{1,200}$/.test(x);
const money=x=>Number.isSafeInteger(x)&&x>=0&&x<=100000000000;
const text=(x,n)=>{if(typeof x!=='string'||x.length>n)fail('Invalid expense text');return x.trim();};
const categories={"Utilities":["WiFi Bill","Electricity","Water","Gas","Telephone"],"Hospitality":["Hotel Expenses","Guest Refreshments","School Events"],"Stationery":["Ink","Copy Paper","Printer","Toner","Office Supplies"],"Laboratory":["Lab Equipment","Chemicals","Repairs"],"Examinations":["Printing","Invigilation","Exam Materials"],"Transport":["Vehicle Fuel","Vehicle Maintenance","Tires","Driver Allowance"],"Uniform & Tailoring":["Tailor Expenses","Fabric","Stitching"],"Maintenance":["General Maintenance","Building Repair","Cleaning"],"Staff Support":["Mobile Packages for Teachers","Second Tuition Payment to Teacher"],"Building":["Building Rent","Security","Property Charges"],"Other":["Other"]};
const methods=['Cash','Bank Transfer','Bank Deposit','Easypaisa','JazzCash','Other'];
const actions=['expenseCreatePlan','expenseDisablePlan','expenseGenerate','expenseCreateBill','expenseDirectPayment','expensePayBill'];
function schoolMonth(offset=0){const d=new Date(Date.now()+5*3600000);return new Date(Date.UTC(d.getUTCFullYear(),d.getUTCMonth()+offset,1)).toISOString().slice(0,7);}
function details(b,needsName=true){
 if(!Object.hasOwn(categories,b.category)||!categories[b.category].includes(b.subcategory)||!money(b.amountMinor)||!b.amountMinor)fail('Choose a valid expense category and positive amount');
 const name=needsName?text(b.name,200):b.subcategory,description=text(b.description??'',1000);
 if(!name||b.subcategory==='Other'&&!description)fail('Enter expense name and description where required');
 return {name,category:b.category,subcategory:b.subcategory,description,amountMinor:b.amountMinor};
}
async function expenseAction(scope,b){
 if(!actions.includes(b.action))fail('Invalid expense action',403);
 return scope.runTransaction(async(tx,school)=>{
  const plans=school.collection('finance_recurring_plans'),bills=school.collection('finance_recurring_bills'),ledger=school.collection('finance_ledger'),now=Timestamp.now(),get=async ref=>(await tx.get(ref)).data();
  if(b.action==='expenseCreatePlan'){
   if(!id(b.operationId)||!Number.isInteger(b.scheduleDay)||b.scheduleDay<1||b.scheduleDay>31||b.automaticEnabled!==false)fail('Invalid manual monthly expense plan');
   const request={...details(b),scheduleDay:b.scheduleDay},ref=plans.doc(b.operationId),old=await get(ref);
   if(old){if(old.createdBy!==scope.uid||!isDeepStrictEqual(old.creationRequest,request))fail('Expense plan reference already used',409);return {id:ref.id};}
   tx.create(ref,{...request,planId:ref.id,active:true,automaticEnabled:false,scheduleTimeZone:'Asia/Karachi',scheduleMinute:0,schedulerBackend:'manual',currency:'PKR',creationRequest:request,createdBy:scope.uid,updatedBy:scope.uid,createdAt:now,updatedAt:now});
   return {id:ref.id};
  }
  if(b.action==='expenseDisablePlan'){
   if(!id(b.planId))fail('Invalid plan');
   const ref=plans.doc(b.planId),old=await get(ref);
   if(!old||old.planId!==b.planId)fail('Plan unavailable',409);
   if(old.active===false)return {};
   if(version(old.updatedAt)!==b.expectedUpdatedAt)fail('Expense plan changed. Reload.',409);
   tx.update(ref,{active:false,automaticEnabled:false,updatedAt:now,updatedBy:scope.uid});return {};
  }
  if(b.action==='expenseGenerate'){
   if(![schoolMonth(),schoolMonth(-1)].includes(b.month)||!Array.isArray(b.planIds)||!b.planIds.length||b.planIds.length>100||!b.planIds.every(id)||new Set(b.planIds).size!==b.planIds.length)fail('Select up to 100 plans and current or previous month');
   const pending=[];let existing=0;
   for(const pid of b.planIds){
    const ref=bills.doc('EXP-'+b.month.replace('-','')+'-'+pid),[p,old]=await Promise.all([get(plans.doc(pid)),get(ref)]);
    if(old){if(old.billId!==ref.id||old.planId!==pid||old.month!==b.month||old.category!=='expense')fail('Expense bill identity mismatch',409);existing++;continue;}
    if(p?.active!==true||p.planId!==pid||p.currency!=='PKR')fail('Expense plan no longer active',409);
    const v=details(p);
    pending.push([ref,{billId:ref.id,planId:pid,expenseKind:'recurring',month:b.month,category:'expense',expenseCategory:v.category,subcategory:v.subcategory,title:v.name,description:v.description,amountMinor:v.amountMinor,paidMinor:0,status:'unpaid',currency:'PKR',generatedBy:scope.uid,createdAt:now,updatedAt:now}]);
   }
   for(const [ref,data] of pending)tx.create(ref,data);
   return {created:pending.length,existing};
  }
  if(!id(b.operationId))fail('Invalid operation reference');
  if(b.action==='expenseCreateBill'){
   const v=details(b),ref=bills.doc(b.operationId),old=await get(ref);
   if(old){if(old.generatedBy!==scope.uid||!isDeepStrictEqual(old.creationRequest,v))fail('Expense reference already used',409);return {id:ref.id};}
   tx.create(ref,{billId:ref.id,planId:'',expenseKind:'one_time',month:schoolMonth(),category:'expense',expenseCategory:v.category,subcategory:v.subcategory,title:v.name,description:v.description,amountMinor:v.amountMinor,paidMinor:0,status:'unpaid',currency:'PKR',generatedBy:scope.uid,creationRequest:v,createdAt:now,updatedAt:now});return {id:ref.id};
  }
  if(!methods.includes(b.method))fail('Invalid payment method');
  const ref=ledger.doc(b.operationId),old=await get(ref);
  const payment={method:b.method,reference:text(b.reference??'',200),notes:text(b.notes??'',1000)};
  const direct=b.action==='expenseDirectPayment';
  let request,source,sourceId=b.operationId,sourceType='direct_expense',billMonth='';
  if(direct){const v=details(b,false);request={...v,...payment};source={expenseCategory:v.category,subcategory:v.subcategory,title:v.name};}
  else{
   if(!id(b.billId)||!money(b.amountMinor)||!b.amountMinor||!money(b.expectedPaidMinor)||!money(b.expectedAmountMinor))fail('Invalid expense payment');
   request={billId:b.billId,amountMinor:b.amountMinor,expectedPaidMinor:b.expectedPaidMinor,expectedAmountMinor:b.expectedAmountMinor,...payment};sourceType='recurring_expense';sourceId=b.billId;
  }
  if(old){if(old.createdBy!==scope.uid||old.sourceType!==sourceType||!isDeepStrictEqual(old.paymentRequest,request))fail('Payment reference already used',409);return {id:ref.id};}
  if(!direct){
   const billRef=bills.doc(b.billId),p=await get(billRef);
   if(!p||p.billId!==b.billId||p.category!=='expense'||p.currency!=='PKR'||!money(p.amountMinor)||!money(p.paidMinor)||p.paidMinor!==b.expectedPaidMinor||p.amountMinor!==b.expectedAmountMinor||b.amountMinor>p.amountMinor-p.paidMinor||!['unpaid','partial'].includes(p.status))fail('Expense balance changed or payment exceeds outstanding amount',409);
   source=p;billMonth=p.month;const paid=p.paidMinor+b.amountMinor;
   tx.update(billRef,{paidMinor:paid,status:paid===p.amountMinor?'paid':'partial',lastPaymentId:ref.id,updatedAt:now,updatedBy:scope.uid});
  }
  tx.create(ref,{entryId:ref.id,direction:'debit',category:'expense',subcategory:source.subcategory,expenseCategory:source.expenseCategory,sourceType,sourceId,amountMinor:request.amountMinor,currency:'PKR',displayName:source.title,payerName:'',recipientName:source.title,studentId:'',staffId:'',classId:'',className:'',billMonth,postedMonth:schoolMonth(),method:payment.method,reference:payment.reference,description:direct?request.description:payment.notes,createdAt:now,createdBy:scope.uid,paymentRequest:request});return {id:ref.id};
 });
}
module.exports={expenseActions:actions,expenseAction};
