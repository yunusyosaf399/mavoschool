// Bounded fast lane for recent fee bill changes. The daily scan remains a
// fallback and uses exactly the same notice identities.
const S=stringValue=>({stringValue}),B=booleanValue=>({booleanValue}),I=n=>({integerValue:String(n)}),T=timestampValue=>({timestampValue});
const F=(fieldPath,op,value)=>({fieldFilter:{field:{fieldPath},op,value}});
const safeId=v=>typeof v==='string'&&v.length>0&&v.length<=250&&!v.includes('/')&&v!=='.'&&v!=='..';
const amount=n=>Number.isSafeInteger(n)&&n>=0?'PKR '+(n/100).toFixed(2):'';
const bounded=(value,max=120)=>typeof value==='string'?Array.from(value.replace(/[\u0000-\u001f\u007f]/g,' ').trim()).slice(0,max).join(''):'';
const detail=(...parts)=>parts.map(x=>bounded(x)).filter(Boolean).join(' · ');
const recent=(value,today)=>typeof value==='string'&&Number.isFinite(Date.parse(value))&&
 new Date(Date.parse(value)+5*3600000).toISOString().slice(0,10)>=new Date(Date.parse(today+'T00:00:00Z')-86400000).toISOString().slice(0,10)&&
 new Date(Date.parse(value)+5*3600000).toISOString().slice(0,10)<=today;
export function feeEventItems(bill,today){
 const d=bill.data,label=detail(d.title||d.category,d.month),items=[];
 if(!safeId(bill.id)||!safeId(d.studentId)||!Number.isSafeInteger(d.amountMinor)||d.amountMinor<0)return items;
 if(recent(d.createdAt,today))items.push({category:'feeGenerated',key:bill.id,detail:detail(label,'Bill: '+amount(d.amountMinor))});
 if(recent(d.updatedAt,today)&&Number.isSafeInteger(d.paidMinor)&&d.paidMinor>0&&d.paidMinor<=d.amountMinor&&['partial','paid'].includes(d.status)){
  const payment=typeof d.lastPaymentId==='string'&&d.lastPaymentId?d.lastPaymentId:String(d.paidMinor);
  items.push({category:'feePayment',key:bill.id+'|'+payment+'|'+d.paidMinor,detail:detail(label,'Paid to date: '+amount(d.paidMinor),'Balance: '+amount(d.amountMinor-d.paidMinor))});
 }
 return items;
}
export function parentFeeTarget(u,studentId){
 return u?.active===true&&u.removed!==true&&u.role==='parent'&&u.permissions?.parent_fees!==false&&Array.isArray(u.linkedStudentIds)&&u.linkedStudentIds.includes(studentId);
}
export async function scanFeeEvents(db,budget,settings,now,makeNotice){
 if(!settings.enabled||!settings.push||!settings.categories.feeDue)return;
 const path='school_automation/fee_runtime',cutoff=new Date(now-5000).toISOString();
 const state=await db.get(path),old=state?.data||{};
 if(Date.parse(old.leaseUntil)>now)return;
 const today=new Date(now+5*3600000).toISOString().slice(0,10);
 // No mass notification of historical bills on first deployment; the daily
 // scan remains responsible for its existing recent-event and balance checks.
 let cursorTime=typeof old.cursorTime==='string'&&Number.isFinite(Date.parse(old.cursorTime))&&Date.parse(old.cursorTime)<=Date.parse(cutoff)
  ?old.cursorTime:new Date(now-300000).toISOString();
 let cursorPath=cursorTime===old.cursorTime&&typeof old.cursorPath==='string'&&old.cursorPath.startsWith('finance_fee_bills/')?old.cursorPath:'';
 let processed=Number.isSafeInteger(old.processed)?old.processed:0,failures=Number.isSafeInteger(old.pushFailures)?old.pushFailures:0;
 const pack=lease=>({cursorTime:T(cursorTime),cursorPath:S(cursorPath),processed:I(processed),pushFailures:I(failures),leaseUntil:T(new Date(lease).toISOString()),updatedAt:T(new Date(now).toISOString())});
  const rows=await db.query('finance_fee_bills',{filters:[F('updatedAt','GREATER_THAN_OR_EQUAL',T(cursorTime)),F('updatedAt','LESS_THAN_OR_EQUAL',T(cutoff))],
   fields:['studentId','title','month','category','amountMinor','paidMinor','status','createdAt','updatedAt','lastPaymentId'],
   orderField:'updatedAt',orderType:'timestampValue',after:cursorPath,afterValue:cursorTime,pageSize:5});
 // An initialized idle poll has no work: avoid both lease and checkpoint writes.
 // Keep the last durable cursor so late arrivals remain discoverable.
 const initialized=cursorTime===old.cursorTime;
 if(initialized&&!rows.length)return;
 let locked;
 try{locked=await db.patch(path,pack(now+110000),state);}catch(e){if(/status (400|409|412)$/.test(e.message))return;throw e;}
 try{
  let count=0;
  for(const bill of rows){
   // Reserve enough requests for the current batch and checkpoint. If the
   // budget is low, retain the cursor and process the remainder next tick.
   if(budget.count>22)break;
   const items=feeEventItems(bill,today);
   if(items.length){
    const student=(await db.get('students/'+bill.data.studentId))?.data;
    if(student&&student.active!==false&&(student.status??'admitted')==='admitted'&&safeId(student.classId)){
     const parents=await db.query('users',{filters:[F('linkedStudentIds','ARRAY_CONTAINS',S(bill.data.studentId))],
      fields:['role','active','removed','linkedStudentIds','permissions'],limit:20});
     for(const parent of parents.filter(p=>parentFeeTarget(p.data,bill.data.studentId))){
      // If interrupted partway, do not advance the bill cursor; stable IDs
      // prevent duplicate inbox creation on the retry.
      if(budget.count>30)return;
      const notices=await Promise.all(items.map(item=>makeNotice(parent.id,item)));
      const created=await db.createNotices(parent.id,notices);
      if(created.length){
       try{failures+=await db.push(parent.id,created);}
       catch(_){failures++;console.warn('Fast fee push failed; notice retained in inbox');}
      }
     }
    }
   }
   cursorTime=bill.data.updatedAt;cursorPath=bill.path;processed++;count++;
  }
  if(count===rows.length&&rows.length<5){cursorTime=cutoff;cursorPath='';}
 }finally{
  await db.patch(path,pack(0),locked);
 }
}
