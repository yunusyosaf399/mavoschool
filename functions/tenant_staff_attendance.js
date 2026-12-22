'use strict';
// Original staff attendance and leave logic, executed only in a verified school.
const {safeId,fail}=require('./tenant_student_store');
const {Timestamp,FieldPath}=require('firebase-admin/firestore');
const {createHash}=require('node:crypto');
const schoolDate=(now=Date.now())=>new Date(now+5*3600000).toISOString().slice(0,10);
const staffIdOK=id=>typeof id==='string'&&/^EMP-\d{4}-\d{4}$/.test(id);
const ownerActions=['staffAttendanceLoad','staffAttendanceSave','staffAttendanceAnalytics','staffLeaveReview','staffLeaveList'];
const selfActions=['staffLeaveSubmit','staffLeaveList'];
function makeStaffStore(scope,tx,school,account){
 const allowed=new Set(['staff','teacher_leave_days','staff_leave_pending','school_leave_events','staff_attendance_days']);
 function ref(path,document){
  const parts=path.split('/');
  if(!allowed.has(parts[0])||parts.length%2!==(document?0:1)||parts.length>4||!parts.every(safeId))fail(403,'Invalid staff record path');
  let r=school;for(const [i,p] of parts.entries())r=i%2===0?r.collection(p):r.doc(p);return r;
 }
 const row=(path,s)=>s.data()==null?null:{path,data:s.data(),version:true};
 const rows=(path,s)=>s.docs.map(d=>row(path+'/'+d.id,d));
 const store={account,
  async get(path){return row(path,await tx.get(ref(path,true)));},
  async batchGet(paths){return new Map(await Promise.all([...new Set(paths)].map(async p=>[p,await store.get(p)])));},
  async queryAll(path,key,value,_tx,limit=1000){
   if(!Number.isInteger(limit)||limit<1||limit>1000)fail(400,'Invalid record limit');
   const s=await tx.get(ref(path,false).where(key,'==',value).limit(limit+1));
   if(s.docs.length>limit)fail(409,'Too many records; narrow the request.');
   return rows(path,s);
  },
  async list(path,{size}){
   if(size!==201)fail(400,'Invalid list size');
   const s=await tx.get(ref(path,false).orderBy(FieldPath.documentId()).limit(size+1));
   return {rows:rows(path,s).slice(0,size),cursor:s.docs.length>size?s.docs[size-1].id:''};
  },
  async staffAttendancePage(from,to,cursor){
   let q=ref('staff_attendance_days',false).orderBy(FieldPath.documentId()).endAt(to);
   q=cursor?q.startAfter(cursor):q.startAt(from);
   const s=await tx.get(q.limit(32)),page=rows('staff_attendance_days',s).slice(0,31);
   return {rows:page,cursor:s.docs.length>31?s.docs[30].id:''};
  },
  write(path,data,version,mask,_unused,stamps=[]){ref(path,true);return {path,data,version,mask,stamps};},
  remove(path,version){return {path,version,remove:true};},
  async transaction(operation){
   const {writes,result}=await operation(tx);
   if(!Array.isArray(writes)||writes.length>490)fail(409,'Too many writes');
   for(const w of writes){
    const target=ref(w.path,true);
    if(w.remove){if(w.version!==true)fail(409,'Record changed');tx.delete(target);continue;}
    const data={...w.data};
    for(const key of w.stamps??[])data[key]=Timestamp.now();
    if(Array.isArray(w.mask)){if(w.version!==true)fail(409,'Record changed');tx.update(target,data);}
    else if(w.version===true)tx.set(target,data);
    else tx.create(target,data);
   }
   return result;
  }
 };return store;
}
async function tenantStaffAttendance(scope,b,self=false){
 if(!(self?selfActions:ownerActions).includes(b.action)||self&&(b.reviewer===true||b.pending===true)||!self&&b.action==='staffLeaveList'&&b.reviewer!==true)fail(403,'Staff attendance action not authorized');
 return scope.runTransaction(async(tx,school,verified)=>{
  const account=self?verified:{uid:scope.uid,role:'owner',active:true};
  if(!account||account.uid!==scope.uid)fail(403,'Verified account required');
  return staffAction(makeStaffStore(scope,tx,school,account),scope.uid,b);
 });
}

const statuses=['present','absent','late','leave','unmarked'];
const dateOK=d=>typeof d==='string'&&/^\d{4}-\d{2}-\d{2}$/.test(d)&&Number.isFinite(Date.parse(d+'T00:00:00Z'))&&new Date(d+'T00:00:00Z').toISOString().slice(0,10)===d;
const leaveDay=d=>'teacher_leave_days/'+d;
const leavePath=(d,s)=>leaveDay(d)+'/requests/'+s;
const attendancePath=d=>'staff_attendance_days/'+d;
const getAccount=async(db,uid,tx)=>db.account;
const text=(v,max)=>typeof v==='string'?v.trim().slice(0,max):'';
const ownStaff=(uid,u)=>u?.active===true&&u.uid===uid&&u.role==='teacher'&&staffIdOK(u.staffId);
async function linkedStaff(db,uid,u,tx){
  if(!ownStaff(uid,u))fail(403,'An active staff-linked school account is required.');
  const s=(await db.get('staff/'+u.staffId,tx))?.data;
  if(s?.active!==true||(u.role==='teacher'&&s.roleType!=='teacher'))fail(403,'Your linked staff profile is inactive.');
  return s;
}
async function eventId(date,staffId,kind){
  return 'staff_'+createHash('sha256').update(JSON.stringify([date,staffId,kind])).digest('hex');
}
async function eventWrite(db,date,staffId,requester,kind,decision=''){
  const id=await eventId(date,staffId,kind);
  return db.write('school_leave_events/'+id,{requestId:id,audience:'staff',staffId,requesterUid:requester,kind,
    fromDate:date,toDate:date,decision,status:'pending',cursor:'',leaseUntil:'',attempts:0,notified:0,pushFailures:0,createdAt:new Date().toISOString()});
}
function visible(row,name=''){
  return {id:row.path.split('/').pop(),staffId:row.data.staffId,date:row.data.date,reason:row.data.reason,status:row.data.status,
    reviewNote:row.data.reviewNote??'',staffName:name||row.data.staffName||row.data.staffId};
}
async function requireReviewer(db,uid,tx){
  const u=await getAccount(db,uid,tx);
  if(u?.uid!==uid||u.role!=='owner'||u.active!==true)fail(403,'Only the owner or principal may manage staff attendance and review leave.');
  return u;
}
async function staffAction(db,uid,b){
  if(b.action==='staffAttendanceAnalytics')return staffAnalytics(db,uid,b);
  const date=b.date;
  if(!dateOK(date)||date<'2000-01-01'||date>'2200-12-31')fail(400,'Choose a valid school date.');
  if(b.action==='staffLeaveList'){
    const u=await getAccount(db,uid);
    if(b.reviewer===true){
      await requireReviewer(db,uid);
      let rows;
      if(b.pending===true){
        const index=await db.queryAll('staff_leave_pending','status','pending',undefined,1000);
        const paths=index.filter(r=>dateOK(r.data.date)&&safeId(r.data.staffId)).map(r=>leavePath(r.data.date,r.data.staffId));
        rows=[...(await db.batchGet(paths)).values()].filter(r=>r?.data.status==='pending');
      }else{
        const page=await db.list(leaveDay(date)+'/requests',{size:201});
        if(page.cursor||page.rows.length>200)fail(409,'Too many leave requests for one day.');
        rows=page.rows;
      }
      const staff=await db.batchGet(rows.map(r=>'staff/'+r.data.staffId));
      return {rows:rows.map(r=>visible(r,staff.get('staff/'+r.data.staffId)?.data?.fullName)).sort((a,b)=>a.date.localeCompare(b.date)||a.staffName.localeCompare(b.staffName))};
    }
    await linkedStaff(db,uid,u);
    const row=await db.get(leavePath(date,u.staffId));
    return {rows:row?[visible(row)]:[]};
  }
  if(b.action==='staffLeaveSubmit'){
    const reason=typeof b.reason==='string'?b.reason.trim():'';
    if(date<schoolDate()||Date.parse(date)>Date.parse(schoolDate())+90*86400000||reason.length<5||reason.length>1000)fail(400,'Choose today or a date within 90 days and enter a reason of 5–1000 characters.');
    return db.transaction(async tx=>{
      const u=await getAccount(db,uid,tx),s=await linkedStaff(db,uid,u,tx),p=leavePath(date,u.staffId),old=await db.get(p,tx);
      if(old){
        if(old.data.requestedBy===uid&&old.data.reason===reason)return {writes:[],result:{request:visible(old),existing:true}};
        fail(409,'A leave request already exists for this day.');
      }
      const d={date,staffId:u.staffId,reason,status:'pending',requestedBy:uid,staffName:text(s.fullName,200),requestedAt:new Date().toISOString()};
      const pending='staff_leave_pending/'+await eventId(date,u.staffId,'submitted');
      return {writes:[db.write(p,d,undefined,undefined,[],['requestedAt']),db.write(pending,{date,staffId:u.staffId,status:'pending'}),await eventWrite(db,date,u.staffId,uid,'submitted')],result:{request:visible({path:p,data:d})}};
    });
  }
  if(b.action==='staffLeaveReview'){
    if(!staffIdOK(b.staffId)||!['approved','rejected'].includes(b.decision)||typeof b.note!=='string'||b.note.trim().length>500)fail(400,'Invalid leave decision.');
    return db.transaction(async tx=>{
      await requireReviewer(db,uid,tx);
      const p=leavePath(date,b.staffId),old=await db.get(p,tx),index=await db.get(leaveDay(date),tx);
      if(!old)fail(404,'Staff leave request not found.');
      if(old.data.requestedBy===uid)fail(403,'You cannot approve or reject your own request.');
      if(old.data.status!=='pending')fail(409,'Request already reviewed. Refresh.');
      if(!safeId(old.data.requestedBy))fail(409,'Requester account reference missing.');
      const pending=await db.get('staff_leave_pending/'+await eventId(date,b.staffId,'submitted'),tx);
      const reviewedAt=new Date().toISOString(),changes={status:b.decision,reviewNote:b.note.trim(),reviewedBy:uid,reviewedAt};
      const writes=[db.write(p,changes,old.version,Object.keys(changes),[],['reviewedAt']),await eventWrite(db,date,b.staffId,old.data.requestedBy,'decision',b.decision)];
      if(pending)writes.push(db.remove(pending.path,pending.version));
      if(b.decision==='approved'){
        const s=(await db.get('staff/'+b.staffId,tx))?.data;
        if(s?.active!==true)fail(409,'Staff profile is no longer active.');
        const ids=[...new Set([...(index?.data.approvedStaffIds??[]),b.staffId])].sort();
        if(ids.length>200)fail(409,'Daily leave limit reached.');
        writes.push(db.write(leaveDay(date),{date,approvedStaffIds:ids,revision:(index?.data.revision??0)+1,updatedBy:uid,lastStaffId:b.staffId,updatedAt:reviewedAt},index?.version,undefined,[],['updatedAt']));
      }
      return {writes,result:{request:visible({path:p,data:{...old.data,...changes}})}};
    });
  }
  if(b.action==='staffAttendanceLoad'){
    await requireReviewer(db,uid);
    const [active,day,leave]=await Promise.all([db.queryAll('staff','active',true,undefined,1000),db.get(attendancePath(date)),db.get(leaveDay(date))]);
    const marks=day?.data.marks??{},roster=Object.assign(Object.create(null),Object.fromEntries(active.map(r=>[r.path.split('/').pop(),{name:text(r.data.fullName,200),role:text(r.data.roleType,80),staffNo:text(r.data.staffNo,80),active:true}])));
    for(const [id,m] of Object.entries(marks))if(!roster[id])roster[id]={name:m.name??id,role:m.role??'',staffNo:m.staffNo??'',active:false};
    const approved=new Set(leave?.data.approvedStaffIds??[]);
    return {revision:day?.data.revision??0,rows:Object.entries(roster).map(([id,s])=>({id,...s,status:marks[id]?.status??'unmarked',approvedLeave:approved.has(id)}))};
  }
  if(b.action==='staffAttendanceSave'){
    if(date>schoolDate()||!Number.isInteger(b.revision)||b.revision<0||!Array.isArray(b.marks)||b.marks.length<1||b.marks.length>200||
      !b.marks.every(m=>m&&staffIdOK(m.id)&&statuses.includes(m.status))||new Set(b.marks.map(m=>m.id)).size!==b.marks.length)fail(400,'Invalid attendance update (up to 200 staff per save; no future dates).');
    return db.transaction(async tx=>{
      await requireReviewer(db,uid,tx);
      const p=attendancePath(date),old=await db.get(p,tx);
      if((old?.data.revision??0)!==b.revision)fail(409,'Another administrator changed this register. Refresh before saving.');
      const staff=await db.batchGet(b.marks.map(m=>'staff/'+m.id),tx),marks=Object.assign(Object.create(null),old?.data.marks??{});
      const now=new Date().toISOString();
      for(const m of b.marks){
        const s=staff.get('staff/'+m.id)?.data;
        if(s?.active!==true)fail(409,'An edited staff profile is no longer active. Refresh.');
        if(m.status==='unmarked'){delete marks[m.id];continue;}
        marks[m.id]={status:m.status,name:text(s.fullName,200),role:text(s.roleType,80),staffNo:text(s.staffNo,80),updatedBy:uid,updatedAt:now};
      }
      if(Object.keys(marks).length>1000||JSON.stringify(marks).length>500000)fail(409,'Daily staff register exceeds its safe size.');
      const revision=b.revision+1;
      return {writes:[db.write(p,{date,marks,revision,updatedBy:uid,updatedAt:now},old?.version,undefined,[],['updatedAt'])],result:{revision,saved:b.marks.length}};
    });
  }
  fail(404,'Unknown staff action.');
}

const reportStatuses=['present','absent','late','leave'];
const zero=()=>({present:0,absent:0,late:0,leave:0});
function summarizeStaffAttendance(rows,role='all'){
  const people=new Map(),days=[];
  const total=zero();
  for(const row of rows){
    const date=row.path.split('/').pop(),counts=zero();
    if(!dateOK(date)||row.data.date!==date)fail(409,'Invalid saved attendance date. Contact the school administrator.');
    for(const [id,m] of Object.entries(row.data.marks??{})){
      if(!staffIdOK(id)||!m||!reportStatuses.includes(m.status)||(role!=='all'&&m.role!==role))continue;
      if(!people.has(id))people.set(id,{id,name:id,staffNo:'',role:'',...zero()});
      const p=people.get(id);
      // Ascending day order: show the latest recorded display identity,
      // not a current staff lookup that could erase historical staff.
      p.name=text(m.name,200)||p.name;p.staffNo=text(m.staffNo,80)||p.staffNo;p.role=text(m.role,80)||p.role;
      p[m.status]++;counts[m.status]++;total[m.status]++;
    }
    if(Object.values(counts).some(n=>n>0))days.push({date,...counts});
  }
  return {total,days,staff:[...people.values()]};
}
async function staffAnalytics(db,uid,b){
  await requireReviewer(db,uid);
  const from=b.from??'2000-01-01',to=b.to??schoolDate(),cursor=b.cursor??'',role=b.role??'all';
  if(!dateOK(from)||!dateOK(to)||from<'2000-01-01'||to>'2200-12-31'||from>to||
    (cursor!==''&&(!dateOK(cursor)||cursor<from||cursor>to))||
    !['all','teacher','administration','office','support'].includes(role))fail(400,'Invalid staff attendance report filter.');
  const end=to>schoolDate()?schoolDate():to;
  if(from>end||cursor&&cursor>=end)return {...summarizeStaffAttendance([],role),cursor:''};
  const page=await db.staffAttendancePage(from,end,cursor);
  if(page.rows.length>31||page.rows.some(r=>{const d=r.path.split('/').pop();return !dateOK(d)||d<from||d>end||cursor&&d<=cursor;})||
    (page.cursor&&(!dateOK(page.cursor)||page.cursor<=cursor||page.cursor<from||page.cursor>end)))fail(503,'Invalid report page. Refresh.');
  return {...summarizeStaffAttendance(page.rows,role),cursor:page.cursor};
}

module.exports={tenantStaffAttendance,staffAttendanceActions:ownerActions,summarizeStaffAttendance};
