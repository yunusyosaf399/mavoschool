'use strict';
const {makeStore,fail,safeId}=require('./tenant_student_store');
const schoolDate=()=>new Date(Date.now()+5*3600000).toISOString().slice(0,10);

const root='finance_fee_adjustments',notices='fee_concession_notices';
const types=['scholarship','sibling_discount','concession','waiver'];
const money=n=>Number.isSafeInteger(n)&&n>=0&&n<=100000000000;
const str=(s,min,max,label)=>{if(typeof s!=='string'||s.trim().length<min||s.trim().length>max)fail(400,'Enter '+label+' ('+min+'–'+max+' characters).');return s.trim();};
const billStatus=(amount,paid)=>amount===paid?'paid':paid===0?'unpaid':'partial';
const auth=(uid,u)=>{if(u?.uid!==uid||u.role!=='owner'||u.active!==true)fail(403,'Verified school owner required.');};
function financial(d){
 if(!d||!money(d.amountMinor)||!money(d.paidMinor)||d.paidMinor>d.amountMinor)fail(409,'Invalid fee bill. Reconcile its balances first.');
 const gross=d.originalAmountMinor??d.amountMinor,adjusted=d.adjustmentMinor??0;
 if(!money(gross)||!money(adjusted)||gross-adjusted!==d.amountMinor)fail(409,'Fee adjustment history is inconsistent. Reconcile the bill.');
 return {gross,adjusted,amount:d.amountMinor,paid:d.paidMinor,remaining:d.amountMinor-d.paidMinor};
}
function adjustmentAmount(b,balance){
 if(b.mode==='full')return balance;
 if(b.mode==='fixed'&&money(b.value)&&b.value>0&&b.value<=balance)return b.value;
 if(b.mode==='percent'&&Number.isSafeInteger(b.value)&&b.value>0&&b.value<=10000){
  const n=Math.floor((balance*b.value+5000)/10000);
  if(n>0&&n<=balance)return n;
 }
 fail(400,'Enter a positive adjustment no greater than the unpaid fee balance.');
}
function notice(row,id,kind,note,uid,before,after){
 return {studentId:row.studentId,billId:row.billId,studentName:row.studentName,admissionNo:row.admissionNo,month:row.month,scope:row.scope,
   amountMinor:row.amountMinor,note,date:schoolDate(),approvedBy:uid,adjustmentId:row.id,adjustmentType:row.type,noticeKind:kind,
   payableBeforeMinor:before, payableAfterMinor:after, createdAt:new Date().toISOString()};
}
const scholarshipRoot='finance_recurring_scholarships';
const monthKey=v=>typeof v==='string'&&/^\d{4}-(0[1-9]|1[0-2])$/.test(v)&&v>='2000-01'&&v<='2100-12'?Number(v.replace('-','')):0;
const monthLabel=n=>String(n).slice(0,4)+'-'+String(n).slice(4);
const currentMonth=()=>monthKey(schoolDate().slice(0,7));
const previousMonth=n=>n%100===1?n-89:n-1;
const emptyPeriod=()=>({id:'',from:0,to:0,bps:0,note:''});
const scholarshipPath=(studentId,category)=>scholarshipRoot+'/'+studentId+'_'+category;
async function recurringRequest(db,tx,uid,b,path,c){
 if(!safeId(b.studentId)||!['tuition','transport'].includes(b.category)||!Number.isSafeInteger(b.value)||b.value<1||b.value>10000)fail(400,'Choose tuition or transport and a percentage from 0.01 to 100.');
 const reason=str(b.reason,5,1000,'confidential supporting reason'),parentNote=str(b.parentNote,5,500,'parent-visible note');
 const from=monthKey(b.startMonth),to=b.endMonth?monthKey(b.endMonth):999912;
 if(!from||!to||to<from)fail(400,'Choose valid scholarship months.');
 if(c){
  if(c.recurring!==true||c.requestedBy!==uid||c.studentId!==b.studentId||c.category!==b.category||c.value!==b.value||c.from!==from||c.to!==to||c.reason!==reason||c.parentNote!==parentNote)fail(409,'Adjustment reference already used.');
  return {writes:[],result:{adjustment:c}};
 }
 if(from<currentMonth())fail(400,'Start from the current or a future month.');
 const student=(await db.get('students/'+b.studentId,tx))?.data;
 if(!student||student.active!==true||(student.status??'admitted')!=='admitted')fail(409,'Select an active admitted student.');
 const d={id:b.id,studentId:b.studentId,studentName:String(student.fullName??'Student').slice(0,200),admissionNo:String(student.admissionNo??b.studentId).slice(0,120),recurring:true,category:b.category,type:'scholarship',mode:'percent',value:b.value,from,to,month:b.startMonth,endMonth:b.endMonth||'',scope:b.category==='tuition'?'Monthly tuition':'Monthly transport',reason,parentNote,state:'pending',requestedBy:uid,requestedDate:schoolDate(),revision:0};
 return {writes:[db.write(path,d,null,null,['requestedAt'])],result:{adjustment:d}};
}
async function recurringDecision(db,tx,uid,b,path,row,c,note){
 const policyPath=scholarshipPath(c.studentId,c.category),old=await db.get(policyPath,tx),existing=old?.data;
 if(b.action==='feeAdjustmentDecide'&&b.decision==='approve'){
  if(c.state!=='pending'||c.from<currentMonth())fail(409,'Request is no longer current. Reject and create a fresh request.');
  const student=(await db.get('students/'+c.studentId,tx))?.data;
  if(!student||student.active!==true||(student.status??'admitted')!=='admitted')fail(409,'Student is no longer active.');
  const prior=existing?.current??emptyPeriod(),older=existing?.previous??emptyPeriod();
  if(prior.id&&prior.to>=c.from&&prior.to>=prior.from)fail(409,'A scholarship already covers these months. Stop it or choose a later start month.');
  if(older.id&&older.to>=previousMonth(currentMonth())&&older.to>=older.from)fail(409,'Previous scholarship history is still needed for billing. Choose a later approval date.');
  const current={id:c.id,from:c.from,to:c.to,bps:c.value,note:c.parentNote};
  const patch={state:'approved',reviewNote:note,reviewedBy:uid,reviewedDate:schoolDate(),revision:c.revision+1};
  return {writes:[db.write(policyPath,{studentId:c.studentId,category:c.category,current,previous:prior},old?.version,null,['updatedAt']),db.write(path,patch,row.version,Object.keys(patch),['reviewedAt'])],result:{adjustment:{...c,...patch}}};
 }
 if(b.action==='feeAdjustmentReverse'){
  if(c.state!=='approved'||existing?.current?.id!==c.id)fail(409,'Only the current approved scholarship can be stopped.');
  const end=Math.min(existing.current.to,currentMonth());
  const current={...existing.current,to:end};
  const patch={state:'stopped',endMonth:monthLabel(end),stopNote:note,stoppedBy:uid,stoppedDate:schoolDate(),revision:c.revision+1};
  return {writes:[db.write(policyPath,{...existing,current},old.version,null,['updatedAt']),db.write(path,patch,row.version,Object.keys(patch),['stoppedAt'])],result:{adjustment:{...c,...patch}}};
 }
 fail(400,'Invalid scholarship action.');
}
const adjustmentActions=['feeAdjustmentList','feeAdjustmentRequest','feeAdjustmentDecide','feeAdjustmentReverse','feeConcessionList'];
async function feeAdjustmentAction(db,uid,b){
 if(b.action==='feeConcessionList'){
  auth(uid,db.account);
  if(!safeId(b.studentId))fail(400,'Invalid student.');
  const rows=await db.queryAll(notices,'studentId',b.studentId,undefined,1000);
  return {rows:rows.map(r=>({id:r.path.split('/').pop(),...Object.fromEntries(['studentId','billId','studentName','admissionNo','month','scope','amountMinor','note','date','adjustmentId','adjustmentType','noticeKind','payableBeforeMinor','payableAfterMinor'].filter(k=>r.data[k]!==undefined).map(k=>[k,r.data[k]]))})).sort((a,b)=>b.date.localeCompare(a.date)||a.id.localeCompare(b.id))};
 }
 if(b.action==='feeAdjustmentList'){
  auth(uid,db.account);
  if(b.studentId!=null){
   if(!safeId(b.studentId))fail(400,'Invalid student.');
   const rows=await db.queryAll(root,'studentId',b.studentId,undefined,500);
   return {rows:rows.map(r=>r.data),cursor:''};
  }
  if(typeof(b.cursor??'')!=='string'||(b.cursor??'').length>5000)fail(400,'Invalid cursor.');
  const page=await db.list(root,{size:50,cursor:b.cursor||''});
  return {rows:page.rows.map(r=>r.data),cursor:page.cursor};
 }
 if(!safeId(b.id)||b.id.length>100)fail(400,'Invalid adjustment reference.');
 return db.transaction(async tx=>{
  auth(uid,db.account);
  const path=root+'/'+b.id,row=await db.get(path,tx),c=row?.data;
  if(b.action==='feeAdjustmentRequest'){
   if(b.recurring===true)return recurringRequest(db,tx,uid,b,path,c);
   if(!safeId(b.studentId)||!safeId(b.billId)||!types.includes(b.type)||!['fixed','percent','full'].includes(b.mode))fail(400,'Choose a student, bill and adjustment type.');
   const reason=str(b.reason,5,1000,'confidential supporting reason'),parentNote=str(b.parentNote,5,500,'parent-visible note');
   const value=b.mode==='full'?0:b.value;
   if(c){
    if(c.requestedBy!==uid||c.studentId!==b.studentId||c.billId!==b.billId||c.type!==b.type||c.mode!==b.mode||c.value!==value||c.reason!==reason||c.parentNote!==parentNote)fail(409,'Adjustment reference already used.');
    return {writes:[],result:{adjustment:c}};
   }
   const student=(await db.get('students/'+b.studentId,tx))?.data,bill=(await db.get('finance_fee_bills/'+b.billId,tx))?.data;
   if(!student||student.status==='draft'||!bill||bill.studentId!==b.studentId||!['tuition','transport','one_time'].includes(bill.category))fail(409,'Student or eligible fee bill not found.');
   const f=financial(bill);
   if(f.amount!==b.expectedAmountMinor||f.paid!==b.expectedPaidMinor||f.adjusted!==(b.expectedAdjustmentMinor??0))fail(409,'Fee balance changed. Reload before requesting.');
   const amountMinor=adjustmentAmount({...b,value},f.remaining);
   if(!amountMinor)fail(409,'No outstanding balance.');
   const d={id:b.id,studentId:b.studentId,billId:b.billId,studentName:String(student.fullName??'Student').slice(0,200),admissionNo:String(student.admissionNo??b.studentId).slice(0,120),
     month:String(bill.month??''),scope:String(bill.title??bill.category),type:b.type,mode:b.mode,value,amountMinor,
     originalAmountMinor:f.gross,expectedAmountMinor:f.amount,expectedPaidMinor:f.paid,expectedAdjustmentMinor:f.adjusted,
     reason,parentNote,state:'pending',requestedBy:uid,requestedDate:schoolDate(),revision:0};
   return {writes:[db.write(path,d,null,null,['requestedAt'])],result:{adjustment:d}};
  }
  if(!c)fail(404,'Adjustment request not found.');
  if(uid!==db.ownerUid)fail(403,'School owner required.');
  if(b.action==='feeAdjustmentDecide'&&c.state==='approved'&&b.decision==='approve')return {writes:[],result:{adjustment:c}};
  if(b.action==='feeAdjustmentReverse'&&['reversed','stopped'].includes(c.state))return {writes:[],result:{adjustment:c}};
  if(b.revision!==c.revision||b.confirmed!==true)fail(409,'Confirm the current request revision. Refresh before retrying.');
  const note=str(b.note,5,1000,'owner review note');
  if(b.action==='feeAdjustmentDecide'&&b.decision==='reject'){
   if(c.state!=='pending')fail(409,'Request is not pending.');
   const patch={state:'rejected',reviewNote:note,reviewedBy:uid,reviewedDate:schoolDate(),revision:c.revision+1};
   return {writes:[db.write(path,patch,row.version,Object.keys(patch),['reviewedAt'])],result:{adjustment:{...c,...patch}}};
  }
  if(c.recurring===true)return recurringDecision(db,tx,uid,b,path,row,c,note);
  const billPath='finance_fee_bills/'+c.billId,bill=await db.get(billPath,tx),student=(await db.get('students/'+c.studentId,tx))?.data;
  if(!student||student.status==='draft'||bill?.data.studentId!==c.studentId)fail(409,'Student or bill no longer matches.');
  const f=financial(bill.data);
  let patch,delta,publicNote,kind;
  if(b.action==='feeAdjustmentDecide'&&b.decision==='approve'){
   if(c.state!=='pending')fail(409,'Request is not pending.');
   if(f.amount!==c.expectedAmountMinor||f.paid!==c.expectedPaidMinor||f.adjusted!==c.expectedAdjustmentMinor||c.amountMinor>f.remaining)fail(409,'The reviewed bill changed. Reject and create a fresh request.');
   delta=c.amountMinor;kind='applied';publicNote=c.parentNote;
   patch={state:'approved',reviewNote:note,reviewedBy:uid,reviewedDate:schoolDate(),approvedBeforeMinor:f.amount,approvedAfterMinor:f.amount-delta,revision:c.revision+1};
  }else if(b.action==='feeAdjustmentReverse'){
   if(c.state!=='approved'||student.active===false||f.adjusted<c.amountMinor)fail(409,'Only approved adjustments on active enrollments can be reversed.');
   delta=-c.amountMinor;kind='reversed';publicNote=str(b.parentNote,5,500,'parent-visible reversal note');
   patch={state:'reversed',reversalNote:note,reversalParentNote:publicNote,reversedBy:uid,reversedDate:schoolDate(),reversedBeforeMinor:f.amount,reversedAfterMinor:f.amount-delta,revision:c.revision+1};
  }else fail(400,'Invalid adjustment action.');
  const amount=f.amount-delta,adjusted=f.adjusted+delta;
  if(!money(amount)||!money(adjusted)||amount<f.paid||f.gross-adjusted!==amount)fail(409,'Adjustment would produce an invalid balance.');
  const update={originalAmountMinor:f.gross,adjustmentMinor:adjusted,amountMinor:amount,status:billStatus(amount,f.paid),updatedBy:uid,lastAdjustmentId:c.id};
  const noticeId=(kind==='applied'?'ADJ-':'REV-')+c.id,noticePath=notices+'/'+noticeId;
  if(await db.get(noticePath,tx))fail(409,'Adjustment notice already exists. Reload.');
  return {writes:[db.write(billPath,update,bill.version,Object.keys(update),['updatedAt']),
    db.write(path,patch,row.version,Object.keys(patch),[kind==='applied'?'reviewedAt':'reversedAt']),
    db.write(noticePath,notice(c,noticeId,kind,publicNote,uid,f.remaining,amount-f.paid),null,null,['createdAt'])],result:{adjustment:{...c,...patch}}};
 },{retryAborted:true});
}

async function tenantAdjustmentAction(scope,b){if(!adjustmentActions.includes(b.action))fail(403,'Invalid adjustment action');return scope.runTransaction((tx,school)=>feeAdjustmentAction(makeStore(scope,tx,school),scope.uid,b));}
module.exports={adjustmentActions,tenantAdjustmentAction};
