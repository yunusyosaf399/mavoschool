'use strict';
const {TenantAccessError}=require('./tenant_authorization');
const {registryId}=require('./tenant_files');
const fail=(message,status=403)=>{throw new TenantAccessError(message,status);};
const id=x=>typeof x==='string'&&/^[A-Za-z0-9_-]{1,250}$/.test(x);
const month=x=>typeof x==='string'&&/^\d{4}-(0[1-9]|1[0-2])$/.test(x);
const money=x=>Number.isSafeInteger(x)&&x>=0&&x<=100000000000;
const pick=(data,keys)=>Object.fromEntries(keys.filter(k=>data[k]!==undefined).map(k=>[k,data[k]]));
const financeMemberActions=role=>role==='parent'?['financeParentChildren','financeParentFees','financeParentConcessions','financeParentConcessionPrint']:role==='teacher'?['financeTeacherSalary']:[];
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
const concessionFields=['studentId','billId','studentName','admissionNo','month','scope','amountMinor','note','date','adjustmentId','adjustmentType','noticeKind','payableBeforeMinor','payableAfterMinor'];
async function concessionPrintRecord(tx,school,scope,studentId,noticeId){
 if(!id(noticeId))fail('Invalid approval notice',400);
 const d=await get(tx,school.collection('fee_concession_notices').doc(noticeId));
 if(!d||d.studentId!==studentId)fail('Approval notice unavailable',404);
 if(!money(d.amountMinor)||(['applied','reversed'].includes(d.noticeKind)&&(!money(d.payableBeforeMinor)||!money(d.payableAfterMinor))))fail('Invalid approval amounts. Ask the school office to review.',409);
 const identity=await get(tx,school);
 const branding={};
 for(const k of ['name','address','phones','phone','email']){
  if(typeof identity?.[k]==='string')branding[k]=identity[k].trim();
 }
 if(!branding.name)fail('Registered school identity unavailable',409);
 const current=await get(tx,school.collection('private_assets').doc('logo_school'));
 let logo=null;
 if(current){
  const prefix='schools/'+scope.schoolId+'/branding/logo/',path=current.path;
  const version=typeof path==='string'&&path.startsWith(prefix)?path.slice(prefix.length):'';
  if(!/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(version)||current.kind!=='logo'||current.assetId!=='school'||current.contentType!=='image/png'||!Number.isInteger(current.bytes)||current.bytes<33||current.bytes>1048576)fail('Invalid registered school logo',409);
  const registry=await get(tx,school.collection('file_registry').doc(registryId(path)));
  if(!registry||['path','kind','assetId','contentType','bytes'].some(k=>registry[k]!==current[k]))fail('Registered school logo unavailable',409);
  logo={path,version,bytes:current.bytes,contentType:'image/png'};
 }
 return {row:{id:noticeId,...pick(d,concessionFields)},branding,logo};
}
async function financeMemberAction(scope,b,role,{logoOnly=false}={}){
 if(!financeMemberActions(role).includes(b.action)||logoOnly&&b.action!=='financeParentConcessionPrint')fail('Invalid member finance action');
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
    return {rows:rows.map(r=>({id:r.id,...pick(r.data(),concessionFields)}))};
   }
   if(b.action==='financeParentConcessionPrint'){
    const {row,branding,logo}=await concessionPrintRecord(tx,school,scope,personId,b.noticeId);
    if(logoOnly){
     if(!logo||logo.version!==b.logoVersion)fail('School logo changed or unavailable. Reopen the letter.',404);
     return {path:logo.path,contentType:logo.contentType,bytes:logo.bytes};
    }
    return {row,branding,logoVersion:logo?.version??''};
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
