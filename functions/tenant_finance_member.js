'use strict';
const {TenantAccessError}=require('./tenant_authorization');
const fail=(message,status=403)=>{throw new TenantAccessError(message,status);};
const id=x=>typeof x==='string'&&/^[A-Za-z0-9_-]{1,250}$/.test(x);
const month=x=>typeof x==='string'&&/^\d{4}-(0[1-9]|1[0-2])$/.test(x);
const money=x=>Number.isSafeInteger(x)&&x>=0&&x<=100000000000;
const pick=(data,keys)=>Object.fromEntries(keys.filter(k=>data[k]!==undefined).map(k=>[k,data[k]]));
const financeMemberActions=role=>role==='parent'?['financeParentChildren','financeParentFees','financeParentConcessions']:role==='teacher'?['financeTeacherSalary']:[];
const get=async(tx,ref)=>(await tx.get(ref)).data();
async function ownRows(tx,school,collection,field,value,limit){
 const rows=(await tx.get(school.collection(collection).where(field,'==',value).limit(limit+1))).docs;
 if(rows.length>limit)fail('Financial history exceeds the safe read limit. Ask the school office for a statement.',409);
 if(rows.some(r=>r.data()[field]!==value))fail('Financial record identity mismatch',409);
 return rows;
}
function day(v){
 if(v&&typeof v.toDate==='function')v=v.toDate();
 if(v instanceof Date&&Number.isFinite(v.getTime()))return new Date(v.getTime()+5*3600000).toISOString().slice(0,10);
 if(typeof v==='string'&&/^\d{4}-\d{2}-\d{2}/.test(v))return v.slice(0,10);
 return '';
}
function bill(row,role){
 const d=row.data();
 const category=role==='parent'?['tuition','transport','one_time'].includes(d.category):d.category==='salary';
 if(d.billId!==row.id||!category||d.currency!=='PKR'||!month(d.month)||!money(d.amountMinor)||!money(d.paidMinor)||d.paidMinor>d.amountMinor||d.status!==(d.paidMinor===d.amountMinor?'paid':d.paidMinor===0?'unpaid':'partial'))fail('Invalid financial bill. Ask the school office to review.',409);
 return {id:row.id,...pick(d,['title','month','category','subcategory','amountMinor','paidMinor','status','currency','originalAmountMinor','adjustmentMinor','scholarshipBasisPoints','scholarshipNote','basicMinor','allowanceMinor','bonusMinor']),receipts:[]};
}
async function financeMemberAction(scope,b,role){
 if(!financeMemberActions(role).includes(b.action))fail('Invalid member finance action');
 return scope.runTransaction(async(tx,school,actor)=>{
  if(!actor||actor.uid!==scope.uid||actor.role!==role)fail('Verified member required');
  let personId,field,collection;
  if(role==='parent'){
   async function linked(studentId){
    if(typeof studentId!=='string'||!/^ST-\d{4}-\d{4}$/.test(studentId)||!actor.linkedStudentIds.includes(studentId))return null;
    const s=await get(tx,school.collection('students').doc(studentId));
    return s?.active===true&&s.status==='admitted'&&typeof s.details?.guardian?.email==='string'&&s.details.guardian.email.trim().toLowerCase()===actor.email?s:null;
   }
   if(b.action==='financeParentChildren'){
    const children=[];
    for(const studentId of new Set(actor.linkedStudentIds)){const s=await linked(studentId);if(s)children.push({id:studentId,name:s.fullName??studentId});}
    return {children};
   }
   if(!await linked(b.studentId))fail('Child access unavailable');
   personId=b.studentId;field='studentId';collection='finance_fee_bills';
   if(b.action==='financeParentConcessions'){
    const rows=await ownRows(tx,school,'fee_concession_notices',field,personId,500);
    return {rows:rows.map(r=>({id:r.id,...pick(r.data(),['studentId','billId','studentName','admissionNo','month','scope','amountMinor','note','date','adjustmentId','adjustmentType','noticeKind','payableBeforeMinor','payableAfterMinor'])}))};
   }
  }else{
   if(!/^EMP-\d{4}-\d{4}$/.test(actor.staffId??'')||(b.staffId!==undefined&&b.staffId!==actor.staffId))fail('Employee access unavailable');
   personId=actor.staffId;field='staffId';collection='finance_salary_bills';
  }
  const bills=await ownRows(tx,school,collection,field,personId,500);
  const items=bills.map(r=>bill(r,role)),byId=new Map(items.map(r=>[r.id,r]));
  const ledger=await ownRows(tx,school,'finance_ledger',field,personId,2500);
  const type=role==='parent'?'fee':'salary',direction=role==='parent'?'credit':'debit';
  for(const r of ledger){
   const d=r.data(),reversal=d.sourceType===type+'_reversal';
   if(d.sourceType!==type&&!reversal)continue;
   if(!byId.has(d.sourceId))fail('Receipt bill unavailable',409);
   if(d.entryId!==r.id||d.currency!=='PKR'||!money(d.amountMinor)||d.amountMinor===0||d.direction!==(reversal?(direction==='credit'?'debit':'credit'):direction))fail('Invalid financial receipt',409);
   byId.get(d.sourceId).receipts.push({id:r.id,amountMinor:reversal?-d.amountMinor:d.amountMinor,date:day(d.createdAt),method:reversal?'Reversal / refund':d.method??'',reference:d.reference??''});
  }
  let advanceMinor=0,rate={};
  if(role==='parent'){
   const wallet=await get(tx,school.collection('finance_student_advances').doc(personId));
   if(wallet&&(wallet.studentId!==personId||!money(wallet.balanceMinor)))fail('Invalid fee advance',409);
   advanceMinor=wallet?.balanceMinor??0;
   const quick=await ownRows(tx,school,'finance_quick_payments',field,personId,500);
   const reversals=await ownRows(tx,school,'finance_quick_reversal_links',field,personId,500);
   function apply(row,allocations,reversed,reference){
    if(!Array.isArray(allocations)||allocations.length>100)fail('Invalid advance history',409);
    for(const a of allocations){
     const n=reversed?a.amountMinor:a.advanceMinor;
     if(!id(a.billId)||!money(n)||!byId.has(a.billId))fail('Invalid advance allocation',409);
     if(n)byId.get(a.billId).receipts.push({id:row.id,amountMinor:reversed?-n:n,date:day(row.data().createdAt),method:reversed?'Advance application reversed (not cash)':'Advance applied (not new cash)',reference:reference??''});
    }
   }
   for(const r of quick){const s=r.data().summary;if(s?.studentId!==personId)fail('Invalid Quick Pay identity',409);apply(r,s.allocations,false,s.reference);}
   for(const r of reversals)apply(r,r.data().advanceAllocations,true,r.data().paymentId);
  }else{
   const d=await get(tx,school.collection('finance_salary_rates').doc(personId));
   if(d){if(d.staffId!==personId||d.currency!=='PKR'||!['basicMinor','allowanceMinor','bonusMinor','amountMinor'].every(k=>money(d[k]))||d.basicMinor+d.allowanceMinor+d.bonusMinor!==d.amountMinor)fail('Invalid salary rate',409);
    rate=pick(d,['basicMinor','allowanceMinor','bonusMinor','amountMinor','currency']);}
  }
  for(const item of items){
   item.receipts.sort((a,b)=>b.date.localeCompare(a.date)||a.id.localeCompare(b.id));
   if(item.receipts.reduce((sum,r)=>sum+r.amountMinor,0)!==item.paidMinor)fail('Receipt totals do not reconcile. Ask the school office to review.',409);
  }
  items.sort((a,b)=>b.month.localeCompare(a.month)||a.id.localeCompare(b.id));
  return role==='parent'?{rows:items,advanceMinor}:{rows:items,rate,truncated:false};
 });
}
module.exports={financeMemberActions,financeMemberAction};
