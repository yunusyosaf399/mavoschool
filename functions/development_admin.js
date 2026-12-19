'use strict';
const {OWNER_UID,PortalError}=require('./portal');

const groups=Object.freeze({
  finance:['payroll_records','finance_tuition_rates','finance_transport_rates','finance_salary_rates','finance_recurring_plans','finance_generation_settings','finance_scheduler_runtime','finance_scheduler_runs','finance_fee_bills','finance_salary_bills','finance_recurring_bills','finance_ledger'],
  inventory:['inventory_items','inventory_sales','inventory_payments','inventory_costs','inventory_purchases','inventory_adjustments'],
  academic:['attendance_class_assignments','attendance_teacher_links','attendance_days','teacher_assignments','teacher_class_links','classwork','exam_term_control','exam_term_cycles','examinations','exam_term_drafts','assessment_legacy_keys','academic_years','academic_year_control','syllabus_classes','parent_attendance','parent_classwork_history','parent_class_schedules','parent_term_summaries','parent_syllabus_history','syllabus_parent_grants'],
  communications:['portal_threads','message_alerts','message_alert_reads','academic_inboxes','automation_inboxes','office_calls','office_calls_v2'],
  core:['student_enrollment_history','student_photo_directory','inventory_student_directory','parent_children','parent_profiles','parent_documents','parent_class_grants','class_rosters','exam_teacher_directory','staff_contracts','students','staff','classes','system_migrations'],
});
const batchLimit=100;
const confirmation='DELETE DEVELOPMENT DATA';
const fail=(status,message)=>{throw new PortalError(status,message);};

function selectedGroups(input){
  if(!Array.isArray(input)||input.length===0||input.length>Object.keys(groups).length||
      input.some(k=>typeof k!=='string'||!Object.hasOwn(groups,k))||new Set(input).size!==input.length)
    fail(400,'Choose valid data categories.');
  if(input.includes('core')&&input.length!==Object.keys(groups).length)
    fail(400,'Student, staff and class reset requires all categories to avoid leaving dependent records.');
  return Object.keys(groups).filter(k=>input.includes(k));
}

function checkDevelopment(uid,user,mode,reset){
  if(!user||user.active!==true||user.removed===true||
    !(uid===OWNER_UID&&user.role==='owner'||user.role==='it_admin'&&uid!==OWNER_UID))
    fail(403,'Active owner or IT administrator required.');
  if(mode?.mode!=='development')fail(403,'Development mode is not enabled. Production is locked.');
  if(reset&&uid!==OWNER_UID&&user.permissions?.it_reset!==true)
    fail(403,'The owner has not granted data-reset permission.');
}

async function requireDevelopmentAccess(db,uid,reset=true,tx=null){
  const u=db.collection('users').doc(uid), m=db.doc('school_admin_control/mode');
  const get=ref=>tx?tx.get(ref):ref.get();
  const [user,mode]=await Promise.all([get(u),get(m)]);
  checkDevelopment(uid,user.data(),mode.data(),reset);
}

function version(snapshot){
  return String(snapshot.updateTime.seconds)+':'+String(snapshot.updateTime.nanoseconds);
}

// listDocuments includes missing ancestor documents with surviving subcollections.
// Visit children before parents. Only explicit roots are reachable.
async function collectBatch(db,selection){
  const rows=[];
  let scanned=0;
  async function visit(ref,group){
    if(rows.length>batchLimit)return;
    if(++scanned>1500)fail(409,'Too many nested paths for a safe preview. Ask the owner to inspect this database.');
    for(const child of await ref.listCollections()){
      for(const doc of await child.listDocuments()){
        await visit(doc,group);
        if(rows.length>batchLimit)return;
      }
    }
    const snap=await ref.get();
    if(snap.exists)rows.push({path:ref.path,version:version(snap),group});
  }
  for(const group of selection){
    for(const root of groups[group]){
      for(const doc of await db.collection(root).listDocuments()){
        await visit(doc,group);
        if(rows.length>batchLimit)return {rows:rows.slice(0,batchLimit),more:true};
      }
    }
  }
  return {rows,more:false};
}

async function developmentResetAction(db,account,body,stamp){
  const uid=account.uid;
  // Initial access check before any scan, followed by a transactional recheck.
  await requireDevelopmentAccess(db,uid);
  if(body.action==='developmentResetPreview'){
    const selection=selectedGroups(body.groups);
    const {rows,more}=await collectBatch(db,selection);
    if(!rows.length)return {count:0,more:false,counts:{}};
    const counts={};
    for(const row of rows)counts[row.group]=(counts[row.group]||0)+1;
    const plan=db.collection('development_reset_operations').doc();
    await db.runTransaction(async tx=>{
      await requireDevelopmentAccess(db,uid,true,tx);
      tx.create(plan,{uid,selection,rows,count:rows.length,more,status:'preview',
        createdAt:stamp(),expiresAtMs:Date.now()+10*60*1000});
    });
    return {operationId:plan.id,count:rows.length,counts,more};
  }
  if(body.action!=='developmentResetCommit'||typeof body.operationId!=='string'||
    !/^[A-Za-z0-9]{20}$/.test(body.operationId)||body.confirmation!==confirmation||body.backupConfirmed!==true)
    fail(400,'A preview, backup confirmation and exact deletion phrase are required.');
  const ref=db.collection('development_reset_operations').doc(body.operationId);
  return db.runTransaction(async tx=>{
    await requireDevelopmentAccess(db,uid,true,tx);
    const plan=(await tx.get(ref)).data();
    if(!plan||plan.uid!==uid||plan.status!=='preview'||plan.expiresAtMs<=Date.now())
      fail(409,'Preview expired, already used or belongs to another account. Preview again.');
    const selection=selectedGroups(plan.selection);
    if(!Array.isArray(plan.rows)||plan.rows.length<1||plan.rows.length>batchLimit)
      fail(409,'Invalid reset plan.');
    const allowed=new Set(selection.flatMap(k=>groups[k]));
    const targets=plan.rows.map(row=>{
      if(typeof row.path!=='string'||!allowed.has(row.path.split('/')[0]))
        fail(409,'Invalid reset target.');
      return db.doc(row.path);
    });
    const snapshots=await tx.getAll(...targets);
    if(snapshots.some((s,i)=>!s.exists||version(s)!==plan.rows[i].version))
      fail(409,'Records changed after the preview. No records were deleted; preview again.');
    // A core reset bypasses individual directory mutations. Disable every
    // affected feed in the same transaction as the destructive operation.
    // Keep this before any writes so Firestore can retry safely.
    const affected=[...new Set(plan.rows.map(row=>row.path.split('/'))
      .filter(parts=>parts.length===2&&['students','staff','classes'].includes(parts[0]))
      .map(parts=>parts[0]))];
    const feeds=affected.map(name=>db.doc('school_sync_feeds/'+name));
    const feedSnapshots=feeds.length?await tx.getAll(...feeds):[];
    for(let i=0;i<feeds.length;i++){
      if(feedSnapshots[i].exists)tx.update(feeds[i],{
        enabled:false,dirty:true,mode:'staging_snapshot',
      });
    }
    for(const target of targets)tx.delete(target);
    tx.update(ref,{status:'completed',completedAt:stamp(),deletedCount:targets.length});
    return {deletedCount:targets.length,more:plan.more===true};
  });
}
module.exports={groups,selectedGroups,checkDevelopment,requireDevelopmentAccess,developmentResetAction,collectBatch,confirmation};
