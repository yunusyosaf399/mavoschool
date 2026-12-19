import {OWNER,fail,safeId} from './policy.js';

export const staffRoles=new Set(['owner','principal','teacher','examiner','accountant','clerk','canteen_seller','inventory_manager','it_admin']);
const statusNames=new Set(['pending','approved','rejected']);
const dayMs=86400000;
export const schoolDate=(now=Date.now())=>new Date(now+5*3600000).toISOString().slice(0,10);
function dateValue(value){
  if(typeof value!=='string'||!/^\d{4}-\d{2}-\d{2}$/.test(value))return NaN;
  const n=Date.parse(value+'T00:00:00Z');
  return Number.isFinite(n)&&new Date(n).toISOString().slice(0,10)===value?n:NaN;
}
export function activeAccount(uid,u){
  return !!u&&u.active===true&&u.removed!==true&&(u.role==='owner')===(uid===OWNER);
}
export function parentAllowed(uid,u,studentId){
  return activeAccount(uid,u)&&u.role==='parent'&&u.permissions?.parent_attendance!==false&&
    safeId(studentId)&&Array.isArray(u.linkedStudentIds)&&u.linkedStudentIds.includes(studentId);
}
export function reviewAllowed(uid,u){
  return activeAccount(uid,u)&&(uid===OWNER||u.role==='principal');
}
export function leaveInput(b,now=Date.now()){
  const today=dateValue(schoolDate(now)),from=dateValue(b.fromDate),to=dateValue(b.toDate);
  if(!safeId(b.studentId)||typeof b.requestId!=='string'||!/^[a-f0-9]{32}$/.test(b.requestId))fail(400,'Invalid student or request reference.');
  if(!Number.isFinite(from)||!Number.isFinite(to)||from<today||from>today+90*dayMs||to<from||to-from>=30*dayMs)
    fail(400,'Choose a valid leave period: today or within 90 days, up to 30 calendar days.');
  if(typeof b.reason!=='string'||b.reason.trim().length<3||b.reason.trim().length>500)fail(400,'Enter a reason of 3–500 characters.');
  return {studentId:b.studentId,fromDate:b.fromDate,toDate:b.toDate,reason:b.reason.trim()};
}
const pathOf=id=>'school_leave_requests/'+id;
const eventPath=(id,kind)=>'school_leave_events/'+id+'_'+kind;
const newEvent=(id,d,kind)=>({requestId:id,kind,parentUid:d.parentUid,studentId:d.studentId,fromDate:d.fromDate,toDate:d.toDate,
  decision:kind==='decision'?d.status:'',status:'pending',cursor:'',leaseUntil:'',attempts:0,notified:0,pushFailures:0,
  createdAt:new Date().toISOString()});
function visible(row){
  const d=row.data;
  return {id:row.path.split('/').pop(),studentId:d.studentId,studentName:d.studentName,className:d.className,
    fromDate:d.fromDate,toDate:d.toDate,reason:d.reason,status:d.status,createdAt:d.createdAt,
    reviewedAt:d.reviewedAt??'',reviewNote:d.reviewNote??''};
}
async function account(db,uid,tx){return (await db.get('users/'+uid,tx))?.data;}
async function itAllowed(db,uid,u){
  if(!activeAccount(uid,u)||u.role!=='it_admin')return false;
  const mode=(await db.get('school_admin_control/mode'))?.data?.mode;
  return ['development','production'].includes(mode);
}
export async function leaveAction(db,uid,b){
  if(b.action==='leaveSubmit'){
    const input=leaveInput(b),id=uid+'_'+b.requestId,p=pathOf(id);
    return db.transaction(async tx=>{
      const u=await account(db,uid,tx);
      if(!parentAllowed(uid,u,input.studentId))fail(403,'Only a linked child with attendance access may request leave.');
      const old=await db.get(p,tx);
      if(old){
        if(old.data.parentUid!==uid||Object.entries(input).some(([k,v])=>old.data[k]!==v))fail(409,'Request reference already used.');
        return {writes:[],result:{request:visible(old),existing:true}};
      }
      const student=(await db.get('students/'+input.studentId,tx))?.data;
      if(!student||student.active===false||(student.status??'admitted')!=='admitted'||!safeId(student.classId))
        fail(409,'The linked child is not currently admitted.');
      const klass=(await db.get('classes/'+student.classId,tx))?.data;
      if(klass?.active!==true)fail(409,'The linked child does not have an active class.');
      const prior=await db.queryAll('school_leave_requests','studentId',input.studentId,tx,2000);
      if(prior.some(x=>['pending','approved'].includes(x.data.status)&&x.data.fromDate<=input.toDate&&x.data.toDate>=input.fromDate))
        fail(409,'A pending or approved leave request already overlaps these dates.');
      const d={...input,parentUid:uid,studentName:String(student.fullName||'Student').slice(0,200),
        classId:student.classId,className:[klass.name,klass.section].filter(x=>typeof x==='string'&&x).join(' – ').slice(0,200),
        status:'pending',createdAt:new Date().toISOString()};
      // Request and notification job commit atomically.
      return {writes:[db.write(p,d),db.write(eventPath(id,'submitted'),newEvent(id,d,'submitted'))],
        result:{request:visible({path:p,data:d}),existing:false}};
    });
  }
  if(b.action==='leaveReview'){
    if(!safeId(b.id)||!['approved','rejected'].includes(b.decision))fail(400,'Invalid leave decision.');
    const note=b.note??'';
    if(typeof note!=='string'||note.trim().length>500)fail(400,'Review note must be at most 500 characters.');
    return db.transaction(async tx=>{
      const u=await account(db,uid,tx);
      if(!reviewAllowed(uid,u))fail(403,'Only the school owner or principal may review leave.');
      const old=await db.get(pathOf(b.id),tx);
      if(!old)fail(404,'Leave request not found.');
      if(old.data.status!=='pending'){
        if(old.data.status===b.decision&&old.data.reviewNote===note.trim())return {writes:[],result:{request:visible(old),existing:true}};
        fail(409,'This request has already been reviewed.');
      }
      const d={...old.data,status:b.decision,reviewNote:note.trim(),reviewedBy:uid,reviewedAt:new Date().toISOString()};
      return {writes:[db.write(old.path,d,old.version),db.write(eventPath(b.id,'decision'),newEvent(b.id,d,'decision'))],
        result:{request:visible({path:old.path,data:d}),existing:false}};
    });
  }
  const u=await account(db,uid);
  if(b.action==='leaveList'){
    const cursor=b.cursor??'',filter=b.status??'all';
    if(cursor&&!safeId(cursor)||filter!=='all'&&!statusNames.has(filter))fail(400,'Invalid leave filter.');
    if(reviewAllowed(uid,u)){
      const page=await db.leavePage({field:filter==='all'?undefined:'status',value:filter,cursor});
      return {rows:page.rows.map(visible),cursor:page.cursor,reviewer:true};
    }
    if(!parentAllowed(uid,u,b.studentId))fail(403,'Linked child attendance access required.');
    const page=await db.leavePage({field:'parentUid',value:uid,cursor});
    return {rows:page.rows.filter(x=>x.data.parentUid===uid&&x.data.studentId===b.studentId&&
      (filter==='all'||x.data.status===filter)).map(visible),cursor:page.cursor,reviewer:false};
  }
  // Existing rules intentionally restrict IT-production direct inbox reads.
  // Provide only the current active IT account's own school-notice inbox.
  if(b.action==='leaveNoticeList'||b.action==='leaveNoticeRead'){
    if(!await itAllowed(db,uid,u))fail(403,'Active IT account required.');
    if(b.action==='leaveNoticeList'){
      const page=await db.list('automation_inboxes/'+uid+'/notices',{size:100,cursor:typeof b.cursor==='string'?b.cursor.slice(0,5000):''});
      return {rows:page.rows.map(x=>({id:x.path.split('/').pop(),...x.data})),cursor:page.cursor};
    }
    if(!Array.isArray(b.ids)||b.ids.length<1||b.ids.length>10||!b.ids.every(safeId))fail(400,'Invalid notice references.');
    return db.transaction(async tx=>{
      if(!await itAllowed(db,uid,await account(db,uid,tx)))fail(403,'Active IT account required.');
      const rows=await db.batchGet([...new Set(b.ids)].map(id=>'automation_inboxes/'+uid+'/notices/'+id),tx);
      return {writes:[...rows.values()].map(row=>db.write(row.path,{read:true},row.version,['read'],['readAt'])),result:{updated:rows.size}};
    });
  }
  fail(404,'Unknown leave action.');
}
