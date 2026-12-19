'use strict';
const fs=require('node:fs');
const {initializeApp,deleteApp}=require('firebase-admin/app');
const {getFirestore,Timestamp,GeoPoint}=require('firebase-admin/firestore');

const roots=new Set(["users","account_pictures","chat_preferences","classes","counters","students","student_enrollment_history","student_photo_directory","staff","staff_contracts","exam_teacher_directory","attendance_class_assignments","attendance_teacher_links","attendance_days","teacher_assignments","system_migrations","teacher_class_links","class_rosters","classwork","exam_term_control","exam_term_cycles","examinations","payroll_records","finance_tuition_rates","finance_transport_rates","finance_salary_rates","finance_recurring_plans","finance_generation_settings","finance_scheduler_runtime","finance_scheduler_runs","finance_fee_bills","finance_salary_bills","finance_recurring_bills","finance_ledger","finance_dashboard_preferences","inventory_student_directory","inventory_items","inventory_sales","inventory_payments","inventory_costs","inventory_purchases","inventory_adjustments","portal_threads","parent_children","parent_profiles","parent_documents","parent_attendance","parent_class_grants","parent_classwork_history","parent_class_schedules","parent_term_summaries","academic_years","academic_year_control","exam_term_drafts","assessment_legacy_keys","syllabus_classes","parent_syllabus_history","syllabus_parent_grants","academic_inboxes","grade_policies","grade_class_policies","dmc_component_scores","dmc_cards"]);
const groups=new Set(["subjects","marks","students","messages","days","items","papers","classes","scheduled","enrollment_work","term_dates","closures","timetable","timetable_control","plans","progress","progress_history","lessons","revisions","assessments","resources","resource_files","topic_results","academic_notices","grade_settings","grade_scores"]);
function validPath(path){
  if(typeof path!=='string'||path.length>6000)return false;
  const parts=path.split('/');
  return parts.length>=2&&parts.length%2===0&&parts.every(p=>p&&p!=='.'&&p!=='..'&&!p.includes('\0')&&Buffer.byteLength(p)<=1500)&&roots.has(parts[0])&&(parts.length===2||groups.has(parts.at(-2)));
}
function decodeMap(value,db){
  if(!value||typeof value!=='object'||Array.isArray(value))throw Error('Invalid map.');
  return Object.fromEntries(Object.entries(value).map(([k,v])=>[k,decodeValue(v,db)]));
}
function decodeValue(value,db){
  if(!value||typeof value!=='object'||Array.isArray(value)||Object.keys(value).length!==1)throw Error('Invalid typed Firestore value.');
  const [type]=Object.keys(value),v=value[type];
  switch(type){
    case 'nullValue':if(v!==null)throw Error('Invalid null.');return null;
    case 'booleanValue':if(typeof v!=='boolean')throw Error('Invalid boolean.');return v;
    case 'stringValue':if(typeof v!=='string')throw Error('Invalid string.');return v;
    case 'integerValue':{
      if(typeof v!=='string'||! /^-?\d+$/.test(v))throw Error('Invalid integer.');
      const n=Number(v);if(!Number.isSafeInteger(n))throw Error('Integer exceeds safe JS range; use a lossless recovery tool.');return n;
    }
    case 'doubleValue':{
      if(typeof v==='number')return v;
      if(v==='NaN')return NaN;if(v==='Infinity')return Infinity;if(v==='-Infinity')return -Infinity;
      throw Error('Invalid double.');
    }
    case 'timestampValue':return new Timestamp(v.seconds,v.nanoseconds);
    case 'geoPointValue':return new GeoPoint(v.latitude,v.longitude);
    case 'referenceValue':if(!validPath(v))throw Error('Unknown document reference path.');return db.doc(v);
    case 'bytesValue':{
      if(typeof v!=='string'||! /^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?$/.test(v))throw Error('Invalid base64.');
      return Buffer.from(v,'base64');
    }
    case 'arrayValue':if(!Array.isArray(v))throw Error('Invalid array.');return v.map(x=>decodeValue(x,db));
    case 'mapValue':return decodeMap(v,db);
    default:throw Error('Unsupported typed value: '+type);
  }
}
function prepareBackup(raw,db){
  if(raw?.schemaVersion!==1||!Array.isArray(raw.documents)||raw.documentCount!==raw.documents.length)throw Error('Invalid school JSON export.');
  const seen=new Set();
  return raw.documents.map(d=>{
    if(!validPath(d.path)||seen.has(d.path))throw Error('Unknown or duplicate document path: '+d.path);
    seen.add(d.path);
    return {path:d.path,data:decodeMap(d.fields,db)};
  });
}
// Create-only recovery: each source insert and any affected feed invalidation
// commit together. Existing records are never overwritten, including on retry.
// Do not restore derived feed heads, shards or journals from a backup.
const directoryRoots=new Set(['students','staff','classes']);
async function restoreRows(db,rows){
  if(!Array.isArray(rows)||rows.some(row=>!validPath(row?.path)))throw Error('Unsupported restore path.');
  let restored=0,skipped=0;
  const invalidated=new Set();
  // Small transactions bound the aggregate document payload; large indexed
  // records can still hit Firestore limits and must fail without partial writes.
  for(let i=0;i<rows.length;i+=5){
    const chunk=rows.slice(i,i+5);
    const result=await db.runTransaction(async tx=>{
      const refs=chunk.map(row=>db.doc(row.path));
      const snapshots=await tx.getAll(...refs);
      const missing=chunk.filter((_,index)=>!snapshots[index].exists);
      const affected=[...new Set(missing.map(row=>row.path.split('/')).filter(parts=>parts.length===2&&directoryRoots.has(parts[0])).map(parts=>parts[0]))];
      const heads=affected.map(root=>db.doc('school_sync_feeds/'+root));
      const headSnapshots=heads.length?await tx.getAll(...heads):[];
      const changed=[];
      for(let j=0;j<heads.length;j++){
        if(!headSnapshots[j].exists)continue;
        // Keep generation and revision until a complete verified re-publication
        // rewrites all shards. The marker forces generation rotation even when
        // the restored projections happen to equal the old snapshot.
        const h=headSnapshots[j].data();
        if(h.enabled!==false||h.dirty!==true||h.mode!=='staging_snapshot'||h.rebuildRequired!==true){
          tx.set(heads[j],{enabled:false,dirty:true,mode:'staging_snapshot',rebuildRequired:true},{merge:true});
        }
        changed.push(affected[j]);
      }
      for(const row of missing)tx.create(db.doc(row.path),row.data);
      return {restored:missing.length,skipped:chunk.length-missing.length,invalidated:changed};
    },{maxAttempts:3});
    restored+=result.restored;skipped+=result.skipped;
    for(const root of result.invalidated)invalidated.add(root);
  }
  return {restored,skipped,invalidated:[...invalidated].sort()};
}
async function main(){
  const [file,project,flag]=process.argv.slice(2);
  if(!file||!project||! /^demo-[a-z0-9-]+$/.test(project)||flag&&flag!=='--apply')throw Error('Usage: node restore_school_backup.js <backup.json> <demo-project> [--apply]');
  const host=process.env.FIRESTORE_EMULATOR_HOST;
  if(!host||! /^(127\.0\.0\.1|localhost):\d+$/.test(host))throw Error('Set FIRESTORE_EMULATOR_HOST to a loopback emulator. Live projects are intentionally refused.');
  if(fs.statSync(file).size>512*1024*1024)throw Error('Export exceeds recovery size limit.');
  const app=initializeApp({projectId:project});
  try{
    const db=getFirestore(app);
    const rows=prepareBackup(JSON.parse(fs.readFileSync(file,'utf8')),db);
    let missing=0,existing=0;
    for(let i=0;i<rows.length;i+=100){
      const chunk=rows.slice(i,i+100);
      const snapshots=await db.getAll(...chunk.map(d=>db.doc(d.path)));
      for(const s of snapshots){if(s.exists)existing++;else missing++;}
    }
    console.log(JSON.stringify({project,mode:flag==='--apply'?'create-only':'dry-run',documents:rows.length,missing,existing},null,2));
    if(flag!=='--apply')return;
    console.log(JSON.stringify(await restoreRows(db,rows)));
  }finally{await deleteApp(app);}
}
module.exports={validPath,decodeValue,prepareBackup,restoreRows};
if(require.main===module)main().catch(e=>{console.error('Recovery stopped: '+e.message);process.exitCode=1;});
