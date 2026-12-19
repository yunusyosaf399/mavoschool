import {fail,safeId} from './policy.js';
import {activeAccount,reviewAllowed,schoolDate} from './leave.js';

// One immutable approval notice per bill. No direct cash/bill changes.
// Amounts are approval amounts, not receipts or credits.
const visible=r=>({id:r.path.split('/').pop(),studentName:r.data.studentName,admissionNo:r.data.admissionNo,
  studentId:r.data.studentId,month:r.data.month,scope:r.data.scope,amountMinor:r.data.amountMinor,date:r.data.date,note:r.data.note,
  noticeKind:r.data.noticeKind??'legacy_notice',adjustmentType:r.data.adjustmentType??'concession',
  ...(r.data.adjustmentId?{adjustmentId:r.data.adjustmentId,payableBeforeMinor:r.data.payableBeforeMinor,payableAfterMinor:r.data.payableAfterMinor}:{})});
export async function feeConcessionAction(db,uid,b){
  if(!safeId(b.studentId))fail(400,'Choose a valid student.');
  if(b.action==='feeConcessionList'){
    const u=(await db.get('users/'+uid))?.data;
    if(!reviewAllowed(uid,u)&&!(activeAccount(uid,u)&&u.role==='parent'&&u.permissions?.parent_fees!==false&&Array.isArray(u.linkedStudentIds)&&u.linkedStudentIds.includes(b.studentId)))fail(403,'Linked child fee access required.');
    const rows=await db.queryAll('fee_concession_notices','studentId',b.studentId,undefined,1000);
    return {rows:rows.map(visible).sort((a,b)=>b.date.localeCompare(a.date)||a.id.localeCompare(b.id))};
  }
  if(b.action!=='feeConcessionApprove')fail(404,'Unknown fee concession action.');
  if(!safeId(b.billId)||!Number.isSafeInteger(b.amountMinor)||b.amountMinor<=0||b.amountMinor>100000000000||
    typeof b.note!=='string'||b.note.trim().length<5||b.note.trim().length>500)fail(400,'Enter a positive concession and parent-visible note of 5–500 characters.');
  return db.transaction(async tx=>{
    const u=(await db.get('users/'+uid,tx))?.data;
    if(!reviewAllowed(uid,u))fail(403,'Only the owner or principal may approve a concession notice.');
    const student=(await db.get('students/'+b.studentId,tx))?.data;
    const bill=(await db.get('finance_fee_bills/'+b.billId,tx))?.data;
    if(!student||student.status==='draft'||!bill||bill.studentId!==b.studentId)fail(409,'Student or bill does not match.');
    const p='fee_concession_notices/'+b.billId,old=await db.get(p,tx);
    if(old){
      if(old.data.studentId===b.studentId&&old.data.amountMinor===b.amountMinor&&old.data.note===b.note.trim())return {writes:[],result:{notice:visible(old),existing:true}};
      fail(409,'An immutable concession notice already exists for this bill. Contact the accounts office.');
    }
    const balance=bill.amountMinor-bill.paidMinor;
    if(!Number.isSafeInteger(balance)||balance<b.amountMinor)fail(409,'Concession exceeds the current outstanding fee balance.');
    const d={studentId:b.studentId,billId:b.billId,studentName:String(student.fullName??'Student').slice(0,200),
      admissionNo:String(student.admissionNo??b.studentId).slice(0,120),month:String(bill.month??'').slice(0,20),
      scope:String(bill.title??bill.category??'Fee').slice(0,200),amountMinor:b.amountMinor,note:b.note.trim(),
      date:schoolDate(),approvedBy:uid,createdAt:new Date().toISOString()};
    return {writes:[db.write(p,d,undefined,undefined,['createdAt'])],result:{notice:visible({path:p,data:d}),existing:false}};
  });
}
