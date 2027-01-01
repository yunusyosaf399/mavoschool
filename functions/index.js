'use strict';

const {onSchedule} = require('firebase-functions/v2/scheduler');
const {logger} = require('firebase-functions');
const {initializeApp} = require('firebase-admin/app');
const {getFirestore, FieldValue} = require('firebase-admin/firestore');
const {runMonthlyScheduler} = require('./scheduler');
const {runTenantFinanceScheduler}=require('./tenant_finance_scheduler');

initializeApp();

// Runs once each morning at 06:10 Pakistan time. One Cloud Scheduler job
// serves all four types, with per-category / per-plan generation days.
exports.generateMonthlyFinance = onSchedule({
  schedule: '10 6 * * *',
  timeZone: 'Asia/Karachi',
  region: 'asia-south1',
  timeoutSeconds: 540,
  memory: '512MiB',
  maxInstances: 1,
  retryCount: 0,
}, async () => {
  const result = await runMonthlyScheduler(getFirestore(), new Date(), {
    serverTimestamp: () => FieldValue.serverTimestamp(),
    logger,
  });
  logger.info('Monthly finance scheduler completed', result);
});

// Separate gated multi-school worker; no legacy root finance writes.
exports.generateTenantMonthlyFinance=onSchedule({schedule:'every 10 minutes',region:'asia-south1',timeoutSeconds:540,memory:'512MiB',maxInstances:1,concurrency:1,retryCount:0},async()=>{
 const result=await runTenantFinanceScheduler(getFirestore(),new Date(),{logger});
 logger.info('Tenant monthly finance check',result);
});

const {onRequest}=require('firebase-functions/v2/https');
const {getAuth}=require('firebase-admin/auth');
const {PortalError,activeAccount,portalAction}=require('./portal');

// Native Flutter Windows and Android use HTTPS with a Firebase ID token.
// Only allowlisted fields leave this service; the Admin SDK never returns
// entire private student, staff, finance or examination records.
exports.schoolPortal=onRequest({region:'asia-south1',timeoutSeconds:120,memory:'512MiB',maxInstances:5},async(req,res)=>{
  res.set('Cache-Control','private, no-store');
  if(req.method!=='POST') {res.status(405).json({error:'POST required.'});return;}
  const match=/^Bearer ([^\s]+)$/.exec(req.get('Authorization')||'');
  if(!match) {res.status(401).json({error:'Sign in first.'});return;}
  try {
    let token;
    try {token=await getAuth().verifyIdToken(match[1],true);}
    catch(_) {res.status(401).json({error:'Sign-in expired or revoked.'});return;}
    const db=getFirestore();
    const account=activeAccount(token.uid,(await db.collection('users').doc(token.uid).get()).data());
    const body=req.body;
    if(!body || typeof body!=='object' || Array.isArray(body)) {res.status(400).json({error:'Invalid request.'});return;}
    const stamp=()=>FieldValue.serverTimestamp();
    if(['developmentResetPreview','developmentResetCommit'].includes(body.action)||account.role==='it_admin') {
      res.status(403).json({error:'This operation is unavailable.'});return;
    }
    const data=await portalAction(db,getAuth(),account,body,stamp);
    res.json(data);
  } catch(error) {
    if(error instanceof PortalError) {res.status(error.status).json({error:error.message});return;}
    logger.error('School portal operation failed',{code:String(error.code||'unknown')});
    res.status(503).json({error:'School portal data is unavailable. Contact the administrator.'});
  }
});

 // Scheduled chat delivery uses a deterministic message ID and one transaction.
exports.deliverScheduledMessages = onSchedule({
  schedule:'every 5 minutes',region:'asia-south1',timeoutSeconds:120,maxInstances:1,
},async()=>{
  const db=getFirestore();
  const now=new Date();
  const pending=await db.collectionGroup('scheduled').where('sendAt','<=',now).limit(100).get();
  for(const item of pending.docs){
    if(item.ref.parent.parent?.parent.id!=='portal_threads') continue;
    await db.runTransaction(async tx=>{
      const fresh=await tx.get(item.ref);
      if(!fresh.exists)return;
      const d=fresh.data(),thread=item.ref.parent.parent,target=thread.id;
      if(!d.sendAt||d.sendAt.toMillis()>now.getTime())return;
      const sender=(await tx.get(db.collection('users').doc(d.senderUid))).data()||{};
      const receiver=(await tx.get(db.collection('users').doc(target))).data()||{};
      const active=u=>u.active===true&&u.removed!==true&&u.permissions?.messages!==false;
      const admin=d.senderUid==='tQt6vca2zuagZipvknBwcmSRcrc2'||(active(sender)&&sender.role==='principal');
      const valid=active(receiver)&&['parent','teacher','examiner','accountant','clerk','canteen_seller','inventory_manager','it_admin'].includes(receiver.role)
        &&(admin||(d.senderUid===target&&active(sender)))&&d.fromSchool===admin
        &&typeof d.text==='string'&&d.text.length>0&&d.text.length<=2000&&['text','sticker'].includes(d.kind);
      if(valid){
        tx.set(thread,{uid:target,name:receiver.displayName||'',role:receiver.role,updatedAt:FieldValue.serverTimestamp()},{merge:true});
        tx.create(db.collection('message_alerts').doc('scheduled_'+item.id),{
          threadUid:target,senderUid:d.senderUid,fromSchool:admin,createdAt:FieldValue.serverTimestamp(),pushPending:true
        });
        tx.create(thread.collection('messages').doc('scheduled_'+item.id),{
          text:d.text,kind:d.kind,senderUid:d.senderUid,fromSchool:admin,createdAt:FieldValue.serverTimestamp()
        });
      }
      tx.delete(item.ref);
    });
  }
});

const {runAcademicNotices}=require('./academic_notices');
exports.deliverAcademicNotices=onSchedule({schedule:'30 6 * * *',timeZone:'Asia/Karachi',region:'asia-south1',timeoutSeconds:540,memory:'512MiB',maxInstances:1,retryCount:0},async()=>{
  const result=await runAcademicNotices(getFirestore(),new Date(),()=>FieldValue.serverTimestamp(),'tQt6vca2zuagZipvknBwcmSRcrc2');
  logger.info('Academic notices completed',result);
});

const {authorizeSchoolOwner,authorizeTeacherLeave,authorizeClassworkMember,authorizeFinanceMember,authorizeTeacherProfile,authorizeTeacherAnalytics,authorizeTeacherTimetable,TenantAccessError}=require('./tenant_authorization');
const {teacherTimetableAction}=require('./tenant_teacher_timetable');
const {teacherSyllabusAction}=require('./tenant_teacher_syllabus');
const {teacherProfileAction}=require('./tenant_teacher_profile');
const {teacherDocumentsAction}=require('./tenant_teacher_documents');
const {teacherAnalyticsAction}=require('./tenant_teacher_analytics');
const {tenantStaffAttendance}=require('./tenant_staff_attendance');
const {directoryAction}=require('./tenant_directory');
const {accountAction}=require('./tenant_accounts');
const {classworkAction,classworkTeacherActions,classworkParentActions}=require('./tenant_classwork');
const {examAction,examTeacherActions,examParentActions}=require('./tenant_exams');
const {financeMemberAction,financeMemberActions}=require('./tenant_finance_member');
const {authorizeInventoryMember,inventoryMemberAction}=require('./tenant_inventory_member');
const {attendanceAction,attendanceTeacherActions}=require('./tenant_attendance');
exports.tenantDirectory=onRequest({region:'asia-south1',timeoutSeconds:60,maxInstances:5},async(req,res)=>{
 res.set('Cache-Control','private, no-store');
 if(req.method!=='POST')return res.status(405).json({error:'POST required'});
 const match=/^Bearer ([^\s]+)$/.exec(req.get('Authorization')||'');
 if(!match)return res.status(401).json({error:'Sign in required'});
 const body=req.body;
 if(!body||typeof body!=='object'||Array.isArray(body))return res.status(400).json({error:'Invalid request'});
 try{
  if(body.action==='attendanceMember'){
   if(process.env.TENANT_ATTENDANCE_ENABLED!=='true'||process.env.TENANT_TEACHER_ATTENDANCE_ENABLED!=='true')throw new TenantAccessError('Teacher attendance is not enabled yet',403);
   const action=body.memberAction;
   if(!attendanceTeacherActions.includes(action))throw new TenantAccessError('Invalid teacher attendance action',403);
   const member=await authorizeClassworkMember({auth:getAuth(),db:getFirestore(),token:match[1],schoolId:body.schoolId,role:'teacher',attendance:true});
   return res.json(await attendanceAction(member,{...body,action},true));
  }
  if(body.action==='inventoryMember'){
   if(process.env.TENANT_INVENTORY_ENABLED!=='true')throw new TenantAccessError('Tenant inventory is not enabled yet',403);
   const action=body.memberAction,role=body.memberRole;
   const member=await authorizeInventoryMember({auth:getAuth(),db:getFirestore(),token:match[1],schoolId:body.schoolId,role,action});
   return res.json(await inventoryMemberAction(member,{...body,action},()=>FieldValue.serverTimestamp()));
  }
  if(body.action==='teacherSyllabusMember'){
   if(process.env.TENANT_ACADEMIC_ENABLED!=='true'||process.env.TENANT_TEACHER_SYLLABUS_ENABLED!=='true')throw new TenantAccessError('Teacher syllabus is not enabled yet',403);
   const member=await authorizeTeacherTimetable({auth:getAuth(),db:getFirestore(),token:match[1],schoolId:body.schoolId});
   return res.json(await teacherSyllabusAction(member,body));
  }
  if(body.action==='teacherTimetableMember'){
   if(process.env.TENANT_ACADEMIC_ENABLED!=='true'||process.env.TENANT_TIMETABLE_ENABLED!=='true'||process.env.TENANT_TEACHER_TIMETABLE_ENABLED!=='true')throw new TenantAccessError('Personal timetable is not enabled yet',403);
   const member=await authorizeTeacherTimetable({auth:getAuth(),db:getFirestore(),token:match[1],schoolId:body.schoolId});
   return res.json(await teacherTimetableAction(member,body));
  }
  if(body.action==='teacherAnalyticsMember'){
   if(process.env.TENANT_TEACHER_ANALYTICS_ENABLED!=='true'||process.env.TENANT_EXAMS_ENABLED!=='true'||process.env.TENANT_EXAM_MEMBER_ENABLED!=='true')throw new TenantAccessError('Teacher analytics is not enabled yet',403);
   const member=await authorizeTeacherAnalytics({auth:getAuth(),db:getFirestore(),token:match[1],schoolId:body.schoolId});
   return res.json(await teacherAnalyticsAction(member,body));
  }
  if(body.action==='teacherDocumentsMember'){
   if(process.env.TENANT_TEACHER_DOCUMENTS_ENABLED!=='true'||process.env.TENANT_TEACHER_PROFILE_ENABLED!=='true')throw new TenantAccessError('Teacher documents are not enabled yet',403);
   if(body.memberAction!=='teacherDocumentsRead')throw new TenantAccessError('Invalid teacher document action',403);
   const member=await authorizeTeacherProfile({auth:getAuth(),db:getFirestore(),token:match[1],schoolId:body.schoolId});
   return res.json(await teacherDocumentsAction(member,body));
  }
  if(body.action==='teacherProfileMember'){
   if(process.env.TENANT_TEACHER_PROFILE_ENABLED!=='true')throw new TenantAccessError('Teacher profile access is not enabled yet',403);
   if(body.memberAction!=='teacherProfileRead')throw new TenantAccessError('Invalid teacher profile action',403);
   const member=await authorizeTeacherProfile({auth:getAuth(),db:getFirestore(),token:match[1],schoolId:body.schoolId});
   return res.json(await teacherProfileAction(member,{...body,action:body.memberAction}));
  }
  if(body.action==='financeMember'){
   if(process.env.TENANT_FINANCE_ENABLED!=='true'||process.env.TENANT_FINANCE_MEMBER_ENABLED!=='true')throw new TenantAccessError('Member finance access is not enabled yet',403);
   const action=body.memberAction,role=body.memberRole;
   if(!financeMemberActions(role).includes(action))throw new TenantAccessError('Invalid member finance action',403);
   if(role==='teacher'&&process.env.TENANT_SALARY_ENABLED!=='true')throw new TenantAccessError('Salary access is not enabled yet',403);
   if(['financeParentConcessions','financeParentConcessionPrint'].includes(action)&&process.env.TENANT_FEE_ADJUSTMENTS_ENABLED!=='true')throw new TenantAccessError('Fee concessions are not enabled yet',403);
   const member=await authorizeFinanceMember({auth:getAuth(),db:getFirestore(),token:match[1],schoolId:body.schoolId,role});
   return res.json(await financeMemberAction(member,{...body,action},role));
  }
  if(body.action==='examMember'){
   if(process.env.TENANT_EXAMS_ENABLED!=='true'||process.env.TENANT_EXAM_MEMBER_ENABLED!=='true')throw new TenantAccessError('Member examination access is not enabled yet',403);
   const action=body.memberAction,role=body.memberRole;
   if(['examTeacherPolicies','examParentDmc'].includes(action)&&process.env.TENANT_DMC_ENABLED!=='true')throw new TenantAccessError('Grade policies and DMCs are not enabled yet',403);
   if(!(role==='teacher'?examTeacherActions:role==='parent'?examParentActions:[]).includes(action))throw new TenantAccessError('Invalid examination action',403);
   const member=await authorizeClassworkMember({auth:getAuth(),db:getFirestore(),token:match[1],schoolId:body.schoolId,role,examination:true});
   return res.json(await examAction(member,{...body,action},role));
  }
  if(body.action==='classworkMember'){
   if(process.env.TENANT_CLASSWORK_ENABLED!=='true'||process.env.TENANT_CLASSWORK_MEMBER_ENABLED!=='true')throw new TenantAccessError('Member classwork is not enabled yet',403);
   const action=body.memberAction,role=body.memberRole;
   if(!(role==='teacher'?classworkTeacherActions:role==='parent'?classworkParentActions:[]).includes(action))throw new TenantAccessError('Invalid classwork action',403);
   const member=await authorizeClassworkMember({auth:getAuth(),db:getFirestore(),token:match[1],schoolId:body.schoolId,role});
   return res.json(await classworkAction(member,{...body,action},role));
  }
  if(body.action==='staffLeaveSubmit'||(body.action==='staffLeaveList'&&body.reviewer!==true)){
   if(process.env.TENANT_STAFF_ATTENDANCE_ENABLED!=='true'||process.env.TENANT_TEACHER_LEAVE_ENABLED!=='true')throw new TenantAccessError('Teacher leave is not enabled yet',403);
   const teacher=await authorizeTeacherLeave({auth:getAuth(),db:getFirestore(),token:match[1],schoolId:body.schoolId});
   return res.json(await tenantStaffAttendance(teacher,body,true));
  }
  const scope=await authorizeSchoolOwner({auth:getAuth(),db:getFirestore(),token:match[1],schoolId:body.schoolId});
  const stamp=()=>FieldValue.serverTimestamp();
  if(['directoryCreateAccount','directoryLinkAccount','directorySetAccountActive','directorySaveAccountAccess','directoryRemoveAccount'].includes(body.action))return res.json(await accountAction(scope,body,getAuth(),getFirestore(),stamp));
  return res.json(await directoryAction(scope,body,stamp));
 }catch(error){
  if(error instanceof TenantAccessError)return res.status(error.status).json({error:error.message});
  logger.error('Tenant directory failed',{code:String(error.code||'unknown')});
  return res.status(503).json({error:'School service unavailable'});
 }
});

const {defineSecret}=require('firebase-functions/params');
const tenantFileSecret=defineSecret('TENANT_FILE_WORKER_SECRET');
const {fileAction}=require('./tenant_files');
exports.tenantFileAuthorization=onRequest({region:'asia-south1',timeoutSeconds:30,maxInstances:5,secrets:[tenantFileSecret]},async(req,res)=>{
 res.set('Cache-Control','private, no-store');
 if(req.method!=='POST')return res.status(405).json({error:'POST required'});
 const match=/^Bearer ([^\s]+)$/.exec(req.get('Authorization')||'');
 if(!match)return res.status(401).json({error:'Sign in required'});
 const body=req.body;
 if(!body||typeof body!=='object'||Array.isArray(body))return res.status(400).json({error:'Invalid request'});
 try{
  if(['teacherOwnContract','teacherLetterLogo'].includes(body.action)){
   if(process.env.TENANT_TEACHER_DOCUMENTS_ENABLED!=='true'||process.env.TENANT_TEACHER_PROFILE_ENABLED!=='true')throw new TenantAccessError('Teacher documents are not enabled yet',403);
   const member=await authorizeTeacherProfile({auth:getAuth(),db:getFirestore(),token:match[1],schoolId:body.schoolId});
   return res.json(await teacherDocumentsAction(member,body,body.action==='teacherOwnContract'?'contract':'logo'));
  }
  if(body.action==='financeConcessionLogo'){
   if(process.env.TENANT_FINANCE_ENABLED!=='true'||process.env.TENANT_FINANCE_MEMBER_ENABLED!=='true'||process.env.TENANT_FEE_ADJUSTMENTS_ENABLED!=='true')throw new TenantAccessError('Member concession documents are not enabled yet',403);
   const member=await authorizeFinanceMember({auth:getAuth(),db:getFirestore(),token:match[1],schoolId:body.schoolId,role:'parent'});
   return res.json(await financeMemberAction(member,{...body,action:'financeParentConcessionPrint'},'parent',{logoOnly:true}));
  }
  const scope=await authorizeSchoolOwner({auth:getAuth(),db:getFirestore(),token:match[1],schoolId:body.schoolId});
  return res.json(await fileAction(scope,body,tenantFileSecret.value(),req.get('X-Worker-Secret')));
 }catch(error){
  if(error instanceof TenantAccessError)return res.status(error.status).json({error:error.message});
  return res.status(503).json({error:'File service unavailable'});
 }
});
