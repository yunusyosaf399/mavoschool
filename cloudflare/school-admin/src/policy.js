export const groups=Object.freeze({
  finance:['payroll_records','finance_tuition_rates','finance_transport_rates','finance_salary_rates','finance_recurring_plans','finance_generation_settings','finance_scheduler_runtime','finance_scheduler_runs','finance_quick_payments','finance_student_advances','finance_fee_bills','finance_salary_bills','finance_recurring_bills','finance_ledger','school_salary_events','finance_corrections','finance_reversal_links','finance_quick_reversal_links','finance_reconciliation_accounts'],
  inventory:['inventory_items','inventory_sales','inventory_payments','inventory_costs','inventory_purchases','inventory_adjustments'],
  academic:['attendance_class_assignments','attendance_teacher_links','attendance_days','teacher_assignments','teacher_class_links','classwork','exam_term_control','exam_term_cycles','examinations','exam_term_drafts','assessment_legacy_keys','academic_years','academic_year_control','grade_policies','grade_class_policies','dmc_component_scores','dmc_cards','syllabus_classes','parent_attendance','parent_classwork_history','parent_class_schedules','parent_term_summaries','parent_syllabus_history','syllabus_parent_grants'],
  communications:['portal_threads','message_alerts','message_alert_reads','academic_inboxes','automation_inboxes','office_calls','office_calls_v2'],
  core:['student_enrollment_history','student_photo_directory','inventory_student_directory','parent_children','parent_profiles','parent_documents','parent_class_grants','class_rosters','exam_teacher_directory','staff_contracts','students','staff','classes','system_migrations'],
});

export const roots=new Set(Object.values(groups).flat());
export const OWNER='tQt6vca2zuagZipvknBwcmSRcrc2';
export class Denied extends Error{constructor(status,message){super(message);this.status=status;}}
export const fail=(status,message)=>{throw new Denied(status,message);};
export const safeId=id=>typeof id==='string'&&/^[A-Za-z0-9_.-]{1,250}$/.test(id)&&id!=='.'&&id!=='..';
export function validPath(path,document=true){
  if(typeof path!=='string'||path.length>1000)fail(400,'Invalid record path.');
  const parts=path.split('/');
  if(parts.length%2!==(document?0:1)||parts.length>12||!parts.every((id,i)=>parts[0]==='classwork'&&i===1?typeof id==='string'&&id.length>0&&id.length<=250&&id!=='.'&&id!=='..'&&!/[\x00-\x1f]/.test(id):safeId(id))||!roots.has(parts[0]))fail(403,'Path is protected or unsupported.');
  return parts;
}
export function active(uid,user){
  if(!user||user.active!==true||user.removed===true||
    !['owner','principal','teacher','it_admin'].includes(user.role)||
    (user.role==='owner')!==(uid===OWNER))fail(403,'Active authorized school account required.');
  return user;
}
export function resetAllowed(uid,user,mode){
  active(uid,user);
  if(mode!=='development'||!(uid===OWNER||user.role==='it_admin'&&user.permissions?.it_reset===true))fail(403,'Development reset is disabled.');
}
export function reviewer(uid,user,request){
  active(uid,user);
  if(uid===request.requester)fail(403,'You cannot approve your own request.');
  if(uid===OWNER)return;
  if(user.role!=='principal'||request.requesterRole!=='teacher')fail(403,'Only the owner may review IT requests.');
  if(request.path.startsWith('examinations/')||request.path.startsWith('classwork/')){
    if(user.permissions?.principal_exams===false)fail(403,'Examination permission required.');
  }else if(!request.path.startsWith('attendance_days/'))fail(403,'Unsupported review scope.');
}
// Deliberately do not expose role/ID/financial totals, relational keys,
// lifecycle locks, authentication, vault data, or arbitrary object edits.
const personal={
  students:['fullName','guardianName','guardianPhone','phone','address','presentAddress','permanentAddress'],
  staff:['phone','whatsapp','address','presentAddress','permanentAddress','educationDetails','subjectSpecialization'],
};
export function correction(path,field,operation,value){
  const p=validPath(path);
  if(!['update','delete'].includes(operation))fail(400,'Choose update or delete.');
  const kind=p.length===4&&p[2]==='marks'&&p[0]==='examinations'?'mark':
    p.length===4&&p[2]==='marks'&&p[0]==='attendance_days'?'attendance':
    p.length===4&&p[0]==='classwork'&&p[2]==='grade_scores'?'activityMark':
    p.length===2&&p[0]==='classwork'?'work':
    p.length===2&&Object.hasOwn(personal,p[0])?'personal':'unsupported';
  if(kind==='unsupported')fail(403,'This record needs a domain-specific correction, not a raw edit.');
  if(kind==='personal'){
    if(!personal[p[0]].includes(field))fail(403,'Field is protected.');
    if(operation==='delete'&&['fullName','guardianName','guardianPhone','phone'].includes(field))fail(400,'Required identity fields cannot be deleted.');
    if(operation==='update'&&(typeof value!=='string'||value.length>2000||(!value.trim()&&field==='fullName')))fail(400,'Enter valid text.');
  }else if(kind==='activityMark'){
    if(field!=='score'||operation!=='update'||typeof value!=='number'||!Number.isFinite(value)||value<0)fail(400,'Only numeric activity score corrections are permitted.');
  }else if(kind==='mark'){
    if(field!=='score'||(operation==='update'&&(typeof value!=='number'||!Number.isFinite(value)||value<0)))fail(400,'Choose a numeric mark or request removal of a draft mark.');
  }else if(kind==='attendance'){
    if(field!=='status'||(operation==='update'&&!['present','absent','late','leave','unmarked'].includes(value)))fail(400,'Choose a valid attendance status.');
  }else if(kind==='work'){
    if(operation==='delete'&&field!=='active')fail(400,'Classwork deletion is an archive request.');
    if(operation==='update'&&(!['instructions','syllabusCoverage'].includes(field)||typeof value!=='string'||value.length>20000))fail(400,'Classwork supports instruction corrections or archive requests.');
  }
  return kind;
}
