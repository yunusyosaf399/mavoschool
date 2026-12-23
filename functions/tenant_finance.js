'use strict';
const {TenantAccessError}=require('./tenant_authorization');
const {Timestamp}=require('firebase-admin/firestore');
const {version}=require('./tenant_admission');
const {isDeepStrictEqual}=require('node:util');
const fail=(m,s=400)=>{throw new TenantAccessError(m,s);};
const id=x=>typeof x==='string'&&/^[A-Za-z0-9_-]{1,250}$/.test(x);
const money=x=>Number.isSafeInteger(x)&&x>=0&&x<=100000000000;
const text=(x,n)=>{if(typeof x!=='string'||x.length>n)fail('Invalid finance text');return x.trim();};
const list=(v,n)=>Array.isArray(v)&&v.length>0&&v.length<=n&&v.every(id)&&new Set(v).size===v.length;
const categories=['Certificate Fee','Uniform Fee','Fines','Examination Fee','Promotions Fee','2nd Time Tuition Fee','Other'];
const methods=['Cash','Bank Transfer','Bank Deposit','Easypaisa','JazzCash','Other'];
const actions=['financeSetTuition','financeSetTransport','financeGenerateFees','financeOneTimeFees','financeCollectFee'];
function schoolMonth(offset=0){const d=new Date(Date.now()+5*3600000);return new Date(Date.UTC(d.getUTCFullYear(),d.getUTCMonth()+offset,1)).toISOString().slice(0,7);}
const className=c=>[c.name,c.section].filter(Boolean).join(' – ');
async function get(tx,ref){return (await tx.get(ref)).data();}
async function placement(tx,school,sid){
 const s=await get(tx,school.collection('students').doc(sid));
 if(s?.active!==true||s.status!=='admitted'||!id(s.classId))fail('Student is not actively admitted',409);
 const c=await get(tx,school.collection('classes').doc(s.classId));
 if(c?.active!==true)fail('Student class is inactive',409);
 return {studentId:sid,studentName:s.fullName??sid,rollNo:s.rollNo??'',classId:s.classId,className:className(c)};
}
function scholarship(b,policy){
 if(!policy)return {};
 if(policy.studentId!==b.studentId||policy.category!==b.category)fail('Scholarship identity mismatch',409);
 const month=Number(b.month.replace('-','')),matches=[];
 for(const p of [policy.current,policy.previous]){
  if(!p||typeof p.id!=='string'||!Number.isInteger(p.from)||!Number.isInteger(p.to))fail('Invalid scholarship policy',409);
  if(p.id&&p.from<=month&&p.to>=month)matches.push(p);
 }
 if(matches.length>1)fail('Overlapping scholarship periods',409);
 if(!matches.length)return {};
 const p=matches[0];
 if(!Number.isInteger(p.bps)||p.bps<1||p.bps>10000||typeof p.note!=='string')fail('Invalid scholarship policy',409);
 const discount=Math.floor((b.amountMinor*p.bps+5000)/10000),net=b.amountMinor-discount;
 return {originalAmountMinor:b.amountMinor,adjustmentMinor:discount,amountMinor:net,status:net===0?'paid':'unpaid',scholarshipId:p.id,scholarshipBasisPoints:p.bps,scholarshipNote:p.note};
}
async function financeAction(scope,b){
 if(!actions.includes(b.action))fail('Invalid fee action',403);
 return scope.runTransaction(async(tx,school)=>{
  const tuition=school.collection('finance_tuition_rates'),transport=school.collection('finance_transport_rates'),bills=school.collection('finance_fee_bills'),ledger=school.collection('finance_ledger'),now=Timestamp.now();
  if(b.action==='financeSetTuition'){
   if(!id(b.classId)||!money(b.amountMinor)||b.amountMinor===0)fail('Enter a positive class fee');
   const c=await get(tx,school.collection('classes').doc(b.classId)),ref=tuition.doc(b.classId),old=await get(tx,ref);
   if(c?.active!==true)fail('Class is inactive',409);
   if(version(old?.updatedAt)!==b.expectedUpdatedAt)fail('Tuition rate changed. Refresh.',409);
   tx.set(ref,{classId:b.classId,className:className(c),amountMinor:b.amountMinor,currency:'PKR',updatedBy:scope.uid,updatedAt:now,createdAt:old?.createdAt??now});
   return {};
  }
  if(b.action==='financeSetTransport'){
   if(!list(b.studentIds,150)||!money(b.amountMinor))fail('Choose students and a valid transport rate');
   const rows=[];
   for(const sid of b.studentIds){const p=await placement(tx,school,sid);rows.push(p);}
   for(const p of rows){const {rollNo,...student}=p;tx.set(transport.doc(p.studentId),{...student,amountMinor:b.amountMinor,active:b.amountMinor>0,currency:'PKR',updatedBy:scope.uid,updatedAt:now});}
   return {saved:rows.length};
  }
  if(['financeGenerateFees','financeOneTimeFees'].includes(b.action)){
   const one=b.action==='financeOneTimeFees';
   if(!list(b.studentIds,100))fail('Select up to 100 students per batch');
   const month=b.month;
   if(one&&(!id(b.groupId)||!categories.includes(b.category)||!money(b.amountMinor)||!b.amountMinor))fail('Invalid one-time fee');
   const description=one?text(b.description??'',1000):'';
   if(one&&b.category==='Other'&&!description)fail('Enter a description for Other fees');
   const group=one?school.collection('finance_fee_batches').doc(b.groupId):null;
   const request=one?{month,category:b.category,amountMinor:b.amountMinor,description,studentIds:[...b.studentIds].sort()}:null;
   if(group){const prior=await get(tx,group);if(prior){if(prior.createdBy!==scope.uid||!isDeepStrictEqual(prior.request,request))fail('One-time fee batch reference already used',409);return {created:0,existing:request.studentIds.length,missingSetup:0};}}
   if(![schoolMonth(),schoolMonth(-1)].includes(month)||one&&month!==schoolMonth())fail('Choose the current or previous school month');
   if(!one&&(typeof b.tuition!=='boolean'||typeof b.transport!=='boolean'||!b.tuition&&!b.transport))fail('Select tuition or transport');
   const pending=[];let existing=0,missingSetup=0;
   for(const sid of b.studentIds){
    const p=await placement(tx,school,sid);
    for(const kind of one?['one_time']:[...(b.tuition?['tuition']:[]),...(b.transport?['transport']:[])]){
     const key=one?'ONE-'+b.groupId+'-'+sid:'FEE-'+month.replace('-','')+'-'+kind+'-'+sid,ref=bills.doc(key),old=await get(tx,ref);
     if(old){
      if(old.billId!==key||old.studentId!==sid||old.category!==kind||old.month!==month||one&&(old.batchId!==b.groupId||old.subcategory!==b.category||old.description!==description||(old.originalAmountMinor??old.amountMinor)!==b.amountMinor))fail('Existing bill identity or request changed',409);
      existing++;continue;
     }
     const rate=one?{amountMinor:b.amountMinor}:await get(tx,kind==='tuition'?tuition.doc(p.classId):transport.doc(sid));
     if(!rate||rate.amountMinor===0||kind==='transport'&&rate.active===false){missingSetup++;continue;}
     if(!money(rate.amountMinor)||rate.amountMinor<=0||!one&&(kind==='tuition'?rate.classId!==p.classId:rate.studentId!==sid||rate.active!==true))fail('Fee setup is inconsistent',409);
     let data={billId:key,month,category:kind,subcategory:one?b.category:'',title:one?b.category:kind==='tuition'?'Monthly tuition':'Monthly transport',description,...p,amountMinor:rate.amountMinor,paidMinor:0,status:'unpaid',currency:'PKR',generatedBy:scope.uid,createdAt:now,updatedAt:now,...(one?{batchId:b.groupId}:{sourceRateId:kind==='tuition'?p.classId:sid})};
     if(!one){const policy=await get(tx,school.collection('finance_recurring_scholarships').doc(sid+'_'+kind));data={...data,...scholarship(data,policy)};}
     pending.push([ref,data]);
    }
   }
   if(group&&(existing!==0||missingSetup!==0||pending.length!==request.studentIds.length))fail('One-time fee batch cannot be verified',409);
   for(const [ref,data] of pending)tx.create(ref,data);
   if(group)tx.create(group,{request,createdBy:scope.uid,createdAt:now});
   return {created:pending.length,existing,missingSetup};
  }
  if(!id(b.billId)||!id(b.paymentId)||!money(b.amountMinor)||!b.amountMinor||!money(b.expectedPaidMinor)||!money(b.expectedAmountMinor)||!methods.includes(b.method))fail('Invalid fee payment');
  const ref=bills.doc(b.billId),receipt=ledger.doc(b.paymentId),[bill,old]=await Promise.all([get(tx,ref),get(tx,receipt)]);
  const request={billId:b.billId,amountMinor:b.amountMinor,expectedPaidMinor:b.expectedPaidMinor,expectedAmountMinor:b.expectedAmountMinor,method:b.method,reference:text(b.reference??'',200),description:text(b.notes??'',1000),payerName:text(b.payerName??'',200)};
  if(old){if(old.createdBy!==scope.uid||old.sourceType!=='fee'||!isDeepStrictEqual(old.paymentRequest,request))fail('Payment reference already used',409);return {receiptId:receipt.id,existing:true};}
  if(!bill||bill.billId!==b.billId||!id(bill.studentId)||!['tuition','transport','one_time'].includes(bill.category)||bill.currency!=='PKR'||!money(bill.amountMinor)||!money(bill.paidMinor)||bill.paidMinor>bill.amountMinor||bill.paidMinor!==b.expectedPaidMinor||bill.amountMinor!==b.expectedAmountMinor||b.amountMinor>bill.amountMinor-bill.paidMinor||!['unpaid','partial'].includes(bill.status))fail('Bill balance changed or payment exceeds remaining balance. Reload and verify.',409);
  const student=await get(tx,school.collection('students').doc(bill.studentId));
  if(!student||student.status==='draft')fail('Student record unavailable',409);
  const paid=bill.paidMinor+b.amountMinor;
  tx.update(ref,{paidMinor:paid,lastPaymentId:receipt.id,status:paid===bill.amountMinor?'paid':'partial',updatedAt:now,updatedBy:scope.uid});
  tx.create(receipt,{entryId:receipt.id,direction:'credit',category:bill.category,subcategory:bill.subcategory??'',sourceType:'fee',sourceId:b.billId,amountMinor:b.amountMinor,currency:'PKR',displayName:bill.studentName??'',payerName:request.payerName||bill.studentName||'',recipientName:'',studentId:bill.studentId,staffId:'',classId:bill.classId??'',className:bill.className??'',billMonth:bill.month,postedMonth:schoolMonth(),method:b.method,reference:request.reference,description:request.description,createdAt:now,createdBy:scope.uid,paymentRequest:request});
  return {receiptId:receipt.id,existing:false};
 });
}
module.exports={financeActions:actions,financeAction};
