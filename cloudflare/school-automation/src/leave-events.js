// Server-only durable outbox. Every event is created in the same transaction
// as its leave request/decision. No requester can supply recipient IDs.
const S=stringValue=>({stringValue}),B=booleanValue=>({booleanValue}),I=n=>({integerValue:String(n)});
const F=(fieldPath,op,value)=>({fieldFilter:{field:{fieldPath},op,value}});
const safeId=id=>typeof id==='string'&&/^[A-Za-z0-9_.-]{1,250}$/.test(id)&&id!=='.'&&id!=='..';
const owner='tQt6vca2zuagZipvknBwcmSRcrc2';
export const eligibleStaff=(uid,u,attendanceStaffId)=>u?.active===true&&u.removed!==true&&
  (uid===owner?u.role==='owner':u.role==='principal'||
   (u.role==='teacher'&&safeId(attendanceStaffId)&&u.staffId===attendanceStaffId&&u.permissions?.teacher_attendance!==false));
async function attendanceContext(db,event){
  // Resolve the current admitted student and both sides of the attendance
  // assignment. A subject teacher or former class teacher is not a recipient.
  const student=(await db.get('students/'+event.studentId))?.data;
  if(!student||student.active===false||(student.status??'admitted')!=='admitted'||!safeId(student.classId))return {staffId:null,label:''};
  const klass=(await db.get('classes/'+student.classId))?.data;
  if(klass?.active!==true)return {staffId:null,label:''};
  const clean=v=>typeof v==='string'?Array.from(v.replace(/[\u0000-\u001f\u007f]/g,' ').trim()).slice(0,75).join(''):'';
  const label=[clean(student.fullName),[clean(klass.name),clean(klass.section)].filter(Boolean).join(' – ')].filter(Boolean).join(' · ');
  const assignment=(await db.get('attendance_class_assignments/'+student.classId))?.data;
  if(assignment?.active!==true||assignment.classId!==student.classId||!safeId(assignment.staffId))return {staffId:null,label};
  const staffId=assignment.staffId;
  const link=(await db.get('attendance_teacher_links/'+staffId))?.data;
  const staff=(await db.get('staff/'+staffId))?.data;
  return {staffId:link?.active===true&&link.staffId===staffId&&link.classId===student.classId&&staff?.active===true&&staff.roleType==='teacher'?staffId:null,label};
}
export async function assignedAttendanceStaff(db,event){return (await attendanceContext(db,event)).staffId;}
export const eligibleParent=(u,studentId)=>u?.active===true&&u.removed!==true&&u.role==='parent'&&u.permissions?.parent_attendance!==false&&Array.isArray(u.linkedStudentIds)&&u.linkedStudentIds.includes(studentId);
export function leaveContent(event,teacher=false,trustedLabel=''){
  const period=event.fromDate===event.toDate?event.fromDate:event.fromDate+' to '+event.toDate;
  if(event.audience==='staff')return event.kind==='submitted'?
    {category:'leaveStaffRequest',title:'New staff leave request',detail:'A staff member requested leave for '+period+'. Open Leave requests > Staff to review.',priority:'high'}:
    {category:'leaveStaffDecision',title:event.decision==='approved'?'Staff leave approved':'Staff leave rejected',detail:'Your leave request for '+period+' was '+event.decision+'. Open My leave requests.',priority:'high'};
  return event.kind==='submitted'?
    {category:'leaveRequest',title:'New student leave request',detail:(trustedLabel?trustedLabel+' · ':'')+'Leave requested for '+period+'. '+(teacher?'Check your class attendance and contact the office for the decision.':'Open Leave requests to review.'),priority:'high'}:
    {category:'leaveDecision',title:event.decision==='approved'?'Leave request approved':'Leave request rejected',detail:'Your linked child’s leave request for '+period+' was '+event.decision+'. View the decision in Leave requests.',priority:'high'};
}
async function noticeId(eventId,uid){
  const bytes=await crypto.subtle.digest('SHA-256',new TextEncoder().encode(JSON.stringify(['leave',eventId,uid])));
  return Array.from(new Uint8Array(bytes),b=>b.toString(16).padStart(2,'0')).join('');
}
const encode=v=>typeof v==='boolean'?B(v):typeof v==='number'?I(v):S(String(v??''));
const fields=d=>Object.fromEntries(Object.entries(d).map(([k,v])=>[k,encode(v)]));
export async function processLeaveEvent(db,budget,now=Date.now()){
  // Inspect a bounded page so a leased or temporarily failing event does
  // not block unrelated leave requests. New events precede retries.
  const jobs=await db.query('school_leave_events',{filters:[F('status','EQUAL',S('pending'))],pageSize:30});
  const ready=jobs.filter(j=>!(Date.parse(j.data.leaseUntil)>now)&&!(Date.parse(j.data.nextAttemptAt)>now))
    .sort((a,b)=>(Number(a.data.deliveryAttempts||0)+Number(a.data.attempts||0))-(Number(b.data.deliveryAttempts||0)+Number(b.data.attempts||0))||
      String(a.data.createdAt||'').localeCompare(String(b.data.createdAt||''))||a.id.localeCompare(b.id));
  if(!ready.length)return false;
  const job=ready[0],d=job.data;
  const staffEvent=d.audience==='staff';
  const valid=safeId(job.id)&&safeId(d.requestId)&&(staffEvent?safeId(d.staffId)&&safeId(d.requesterUid):safeId(d.parentUid)&&safeId(d.studentId))&&
    ['submitted','decision'].includes(d.kind)&&/^\d{4}-\d{2}-\d{2}$/.test(d.fromDate)&&/^\d{4}-\d{2}-\d{2}$/.test(d.toDate)&&
    (d.kind==='submitted'||['approved','rejected'].includes(d.decision));
  let state={...d,nextAttemptAt:'',leaseUntil:new Date(now+120000).toISOString()};
  if(!valid){await db.patch(job.path,fields({...state,status:'failed',leaseUntil:'',error:'Invalid event'}),job);return true;}
  let locked;
  try{locked=await db.patch(job.path,fields(state),job);}catch(e){if(/status (400|409|412)$/.test(e.message))return true;throw e;}
  const send=async(uid,teacher=false,label='')=>{
    const notice={id:await noticeId(job.id,uid),...leaveContent(d,teacher,label)};
    const created=await db.createNotices(uid,[notice]);
    if(created.length)state.notified=Number(state.notified||0)+1;
    // The inbox and transport are separate: an existing inbox document
    // must not suppress a retry after FCM failure or a Worker interruption.
    if(state.retryUid!==uid){
      state.retryUid=uid;state.deliveryAttempts=0;state.acceptedDevices='';
    }
    const previous=String(state.acceptedDevices||'').split(',').filter(x=>/^[a-f0-9]{64}$/.test(x));
    let outcome;
    try{outcome=await db.pushLeave(uid,notice,previous);}
    catch(_){outcome={accepted:previous,retry:true,noDevices:false,failed:1};}
    state.acceptedDevices=outcome.accepted.join(',');
    if(outcome.retry){
      state.deliveryAttempts=Number(state.deliveryAttempts||0)+1;
      if(state.deliveryAttempts<5){state.nextAttemptAt=new Date(now+60000*state.deliveryAttempts).toISOString();return false;}
      state.pushFailures=Number(state.pushFailures||0)+Math.max(1,outcome.failed);
      if(outcome.noDevices)state.noDeviceRecipients=Number(state.noDeviceRecipients||0)+1;
    }else if(outcome.failed){
      state.pushFailures=Number(state.pushFailures||0)+outcome.failed;
    }
    state.pushAccepted=Number(state.pushAccepted||0)+outcome.accepted.length;
    state.retryUid='';state.deliveryAttempts=0;state.acceptedDevices='';
    return true;
  };
  const finishStatus=()=>Number(state.pushFailures||0)>0?'delivery_failed':'done';
  try{
    if(d.kind==='decision'){
      const recipient=staffEvent?d.requesterUid:d.parentUid;
      const u=(await db.get('users/'+recipient))?.data;
      const eligible=staffEvent?u?.active===true&&u.removed!==true&&u.role!=='parent'&&u.staffId===d.staffId:eligibleParent(u,d.studentId);
      if(!eligible||await send(recipient))state.status=finishStatus();
    }else{
      const {staffId:attendanceStaffId,label}=staffEvent?{staffId:null,label:''}:await attendanceContext(db,d);
      const fields=['role','active','removed','staffId','permissions'];
      // Query only the relevant roles/staff mapping instead of walking all
      // school accounts. Retain the cursor for bounded retries.
      const ownerRow=await db.get('users/'+owner);
      const principals=await db.query('users',{filters:[F('role','EQUAL',S('principal'))],fields,limit:100});
      const teachers=attendanceStaffId?await db.query('users',{filters:[F('staffId','EQUAL',S(attendanceStaffId))],fields,limit:100}):[];
      const candidates=[...(ownerRow?[{id:owner,path:'users/'+owner,data:ownerRow.data}]:[]),...principals,...teachers];
      const users=[...new Map(candidates.map(row=>[row.path,row])).values()]
        .filter(row=>row.path>(state.cursor||'')&&eligibleStaff(row.id,row.data,attendanceStaffId)&&(!staffEvent||row.id!==d.requesterUid))
        .sort((a,b)=>a.path<b.path?-1:a.path>b.path?1:0).slice(0,8);
      let processed=0;
      for(const row of users){
        // Leave capacity for persistence and the next recipient's reads.
        if(budget.count>28)break;
        if(eligibleStaff(row.id,row.data,attendanceStaffId)&&!await send(row.id,row.data.role==='teacher',label))break;
        state.cursor=row.path;processed++;
      }
      if(users.length<8&&processed===users.length)state.status=finishStatus();
    }
    state.attempts=0;state.error='';
  }catch(e){
    state.attempts=Number(state.attempts||0)+1;
    state.error='Leave notification batch failed';
    if(state.attempts>=5)state.status='failed';
    else state.nextAttemptAt=new Date(now+60000*state.attempts).toISOString();
  }finally{
    state.leaseUntil='';
    state.updatedAt=new Date(now).toISOString();
    await db.patch(job.path,fields(state),locked);
  }
  return true;
}
