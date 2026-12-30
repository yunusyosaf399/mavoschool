'use strict';
const {TenantAccessError}=require('./tenant_authorization');
const {staffAction}=require('./tenant_staff');
const {staffContractActions,staffContractAction}=require('./tenant_staff_contract');
const {saveAdmission,version}=require('./tenant_admission');
const {promoteStudent}=require('./tenant_promotion');
const {yearClosingAction}=require('./tenant_year_closing');
const {studentActions,studentAction}=require('./tenant_student_actions');
const {certificateActions,certificateAction}=require('./tenant_leaving_certificate');
const {Timestamp}=require('firebase-admin/firestore');
const {changeAttachment}=require('./tenant_files');
const {attendanceActions,attendanceAction}=require('./tenant_attendance');
const {tenantStaffAttendance,staffAttendanceActions}=require('./tenant_staff_attendance');
const {academicActions,academicAction}=require('./tenant_academic');
const {timetableActions,timetableAction}=require('./tenant_timetable');
const {classworkAction,classworkOwnerActions}=require('./tenant_classwork');
const {examActions,examAction}=require('./tenant_exams');
const {gradeActions,gradeAction}=require('./tenant_dmc');
const {authorActions,authorAction}=require('./tenant_exam_authoring');
const {financeActions,financeAction}=require('./tenant_finance');
const {adjustmentActions,tenantAdjustmentAction}=require('./tenant_fee_adjustments');
const {tenantQuickPay}=require('./tenant_quick_pay');
const {salaryActions,salaryAction}=require('./tenant_salary');
const {expenseActions,expenseAction}=require('./tenant_expenses');
const {cashbookRecorders}=require('./tenant_cashbook');
const {correctionActions,tenantCorrection}=require('./tenant_finance_corrections');
const {reconciliationActions,tenantReconciliation}=require('./tenant_finance_reconciliation');
const {saveSchedules}=require('./tenant_finance_scheduler');
const {inventoryActions,inventoryAction}=require('./tenant_inventory');
const {checkoutActions,checkoutAction}=require('./tenant_inventory_checkout');
const {inventoryReport}=require('./tenant_inventory_reports');
const {inventoryRead,readActions}=require('./tenant_inventory_member');
async function directoryAction(scope,body,stamp){
 if(staffContractActions.includes(body.action))return staffContractAction(scope,body,stamp);
 if([...readActions,'inventoryListCosts','inventoryListPurchases'].includes(body.action)){
  if(process.env.TENANT_INVENTORY_ENABLED!=='true')throw new TenantAccessError('Tenant inventory is not enabled yet',403);
  return inventoryRead(scope,body);
 }
 if(body.action==='inventoryReport'){
  if(process.env.TENANT_INVENTORY_ENABLED!=='true')throw new TenantAccessError('Tenant inventory is not enabled yet',403);
  return inventoryReport(scope,body);
 }
 if(checkoutActions.includes(body.action)){
  if(process.env.TENANT_INVENTORY_ENABLED!=='true')throw new TenantAccessError('Tenant inventory is not enabled yet',403);
  return checkoutAction(scope,body,stamp);
 }
 if(inventoryActions.includes(body.action)){
  if(process.env.TENANT_INVENTORY_ENABLED!=='true')throw new TenantAccessError('Tenant inventory is not enabled yet',403);
  return inventoryAction(scope,body,stamp);
 }
 if(body.action==='financeSaveSchedules')return saveSchedules(scope,body);
 if(correctionActions.includes(body.action)||reconciliationActions.includes(body.action)){
  if(process.env.TENANT_FINANCE_ENABLED!=='true'||process.env.TENANT_FINANCE_AUDIT_ENABLED!=='true')throw new TenantAccessError('Finance audit is not enabled yet',403);
  return correctionActions.includes(body.action)?tenantCorrection(scope,body):tenantReconciliation(scope,body);
 }
 if(body.action==='cashbookRecorders'){
  if(process.env.TENANT_FINANCE_ENABLED!=='true')throw new TenantAccessError('Finance is not enabled yet',403);
  return cashbookRecorders(scope,body);
 }
 if(expenseActions.includes(body.action)){
  if(process.env.TENANT_FINANCE_ENABLED!=='true'||process.env.TENANT_EXPENSES_ENABLED!=='true')throw new TenantAccessError('Expense management is not enabled yet',403);
  return expenseAction(scope,body);
 }
 if(salaryActions.includes(body.action)){
  if(process.env.TENANT_FINANCE_ENABLED!=='true'||process.env.TENANT_SALARY_ENABLED!=='true')throw new TenantAccessError('Salary management is not enabled yet',403);
  return salaryAction(scope,body);
 }
 if(body.action==='quickPay'){
  if(process.env.TENANT_FINANCE_ENABLED!=='true'||process.env.TENANT_QUICK_PAY_ENABLED!=='true')throw new TenantAccessError('Quick Pay is not enabled yet',403);
  return tenantQuickPay(scope,body);
 }
 if(adjustmentActions.includes(body.action)){
  if(process.env.TENANT_FINANCE_ENABLED!=='true'||process.env.TENANT_FEE_ADJUSTMENTS_ENABLED!=='true')throw new TenantAccessError('Fee adjustments are not enabled yet',403);
  return tenantAdjustmentAction(scope,body);
 }
 if(financeActions.includes(body.action)){
  if(process.env.TENANT_FINANCE_ENABLED!=='true')throw new TenantAccessError('Tenant finance is not enabled yet',403);
  return financeAction(scope,body);
 }
 if(authorActions.includes(body.action)){
  if(process.env.TENANT_EXAMS_ENABLED!=='true'||process.env.TENANT_EXAM_AUTHORING_ENABLED!=='true')throw new TenantAccessError('Question paper authoring is not enabled yet',403);
  return authorAction(scope,body);
 }
 if(gradeActions.includes(body.action)){
  if(process.env.TENANT_EXAMS_ENABLED!=='true'||process.env.TENANT_DMC_ENABLED!=='true')throw new TenantAccessError('Tenant grade policies and DMCs are not enabled yet',403);
  return gradeAction(scope,body);
 }
 if(examActions.includes(body.action)){
  if(process.env.TENANT_EXAMS_ENABLED!=='true')throw new TenantAccessError('Tenant examinations are not enabled yet',403);
  return examAction(scope,body);
 }
 if(classworkOwnerActions.includes(body.action)){
  if(process.env.TENANT_CLASSWORK_ENABLED!=='true')throw new TenantAccessError('Tenant classwork is not enabled yet',403);
  return classworkAction(scope,body);
 }
 if(timetableActions.includes(body.action)){
  if(process.env.TENANT_ACADEMIC_ENABLED!=='true'||process.env.TENANT_TIMETABLE_ENABLED!=='true')throw new TenantAccessError('Tenant timetable is not enabled yet',403);
  return timetableAction(scope,body);
 }
 if(academicActions.includes(body.action)){
  if(process.env.TENANT_ACADEMIC_ENABLED!=='true')throw new TenantAccessError('Tenant academic planning is not enabled yet',403);
  return academicAction(scope,body);
 }
 if(staffAttendanceActions.includes(body.action)){
  if(process.env.TENANT_STAFF_ATTENDANCE_ENABLED!=='true')throw new TenantAccessError('Tenant staff attendance is not enabled yet',403);
  return tenantStaffAttendance(scope,body);
 }
 if(attendanceActions.includes(body.action)){
  if(process.env.TENANT_ATTENDANCE_ENABLED!=='true')throw new TenantAccessError('Tenant attendance is not enabled yet',403);
  return attendanceAction(scope,body);
 }
 if(body.action==='directoryChangeAttachment')return changeAttachment(scope,body);
 if(certificateActions.includes(body.action)){
  if(process.env.TENANT_STUDENT_EXIT_ENABLED!=='true'||process.env.TENANT_CERTIFICATE_ENABLED!=='true')throw new TenantAccessError('Tenant certificates are not enabled yet',403);
  return certificateAction(scope,body);
 }
 if(studentActions.includes(body.action)){
  if(process.env.TENANT_STUDENT_EXIT_ENABLED!=='true')throw new TenantAccessError('Tenant exit and discipline are not enabled yet',403);
  if(body.action==='studentExitCreate'&&body.yearClosingSourceId!==undefined&&process.env.TENANT_YEAR_CLOSING_ENABLED!=='true')throw new TenantAccessError('Tenant academic-year closing is not enabled yet',403);
  return studentAction(scope,body);
 }
 if(['directoryCreateStaff','directoryUpdateStaff','directorySetStaffActive','directoryAssignTeacherSubjects','directorySetAssignmentActive'].includes(body.action))return staffAction(scope,body,stamp);
 if(['academicYearClosingPreview','academicYearClosingFinalize'].includes(body.action)){
  if(process.env.TENANT_YEAR_CLOSING_ENABLED!=='true')throw new TenantAccessError('Tenant academic-year closing is not enabled yet',403);
  return yearClosingAction(scope,body);
 }
 if(body.action==='directoryPromoteStudent'){
  if(process.env.TENANT_PROMOTION_ENABLED!=='true')throw new TenantAccessError('Tenant promotion is not enabled yet',403);
  if((body.sourceYearId!==undefined||body.targetYearId!==undefined)&&process.env.TENANT_YEAR_CLOSING_ENABLED!=='true')throw new TenantAccessError('Tenant academic-year closing is not enabled yet',403);
  return promoteStudent(scope,body);
 }
 if(body.action==='directorySaveAdmission')return saveAdmission(scope,body);
 if(body.action==='directoryStartAdmission'){
  const year=body.year,date=body.date;
  if(!Number.isInteger(year)||year<2000||year>9999||typeof date!=='string'||!/^\d{4}-\d{2}-\d{2}$/.test(date)||!date.startsWith(String(year)+'-'))throw new TenantAccessError('Invalid admission date',400);
  const result=await scope.runTransaction(async(tx,school)=>{
   const reg=school.collection('counters').doc('student_registration_'+year);
   const roll=school.collection('counters').doc('student_roll_global');
   const [r,n]=await Promise.all([tx.get(reg),tx.get(roll)]);
   const seq=(r.data()?.last??0)+1,number=(n.data()?.last??9999)+1;
   if(!Number.isInteger(seq)||seq<1||seq>9999||!Number.isInteger(number)||number<10000||number>99999)throw new TenantAccessError('Admission counter exhausted or invalid',409);
   const id='ST-'+year+'-'+String(seq).padStart(4,'0');
   const ref=school.collection('students').doc(id);
   if((await tx.get(ref)).exists)throw new TenantAccessError('Registration number exists. Check the counters.',409);
   const record={admissionNo:id,rollNo:String(number),fullName:'Draft – '+id,searchName:'',guardianName:'',guardianPhone:'',classId:'',status:'draft',currentStep:0,active:false,parentUids:[],details:{student:{},contact:{},guardian:{},academic:{admissionDate:date,campus:'Main'},health:{}},attachments:{},photoPath:''};
   tx.set(reg,{last:seq,updatedAt:stamp()});
   tx.set(roll,{last:number,updatedAt:stamp()});
   const now=Timestamp.now();
   tx.create(ref,{...record,createdAt:now,updatedAt:now});
   return {id,record,updatedAt:version(now)};
  });
  return result;
 }
 if(['directorySaveSubject','directorySetSubjectActive'].includes(body.action)){
  const fail=(m,status=400)=>{throw new TenantAccessError(m,status);};
  const validId=v=>typeof v==='string'&&/^[a-z0-9]+(?:-[a-z0-9]+)*$/.test(v)&&v.length<=250;
  if(!validId(body.classId))fail('Invalid class');
  const saving=body.action==='directorySaveSubject';
  let id,fields;
  if(saving){
   if(['name','code','description'].some(k=>typeof body[k]!=='string'))fail('Invalid subject fields');
   const name=body.name.trim(),code=body.code.trim(),description=body.description.trim();
   id=body.existingId??name.toLowerCase().replace(/[^a-z0-9]+/g,'-').replace(/^-+|-+$/g,'');
   if(!validId(id)||name.length<2||name.length>60||code.length>16||description.length>500||!Number.isInteger(body.weeklyPeriods)||body.weeklyPeriods<0||body.weeklyPeriods>30)fail('Check subject name, code, description and weekly periods');
   fields={code:code.toUpperCase(),description,weeklyPeriods:body.weeklyPeriods,updatedAt:stamp()};
   if(body.existingId==null)fields={...fields,classId:body.classId,name,nameKey:name.toLowerCase(),active:true,createdAt:stamp()};
  }else{
   id=body.id;if(!validId(id)||typeof body.active!=='boolean')fail('Invalid subject');
   fields={active:body.active,updatedAt:stamp()};
  }
  return scope.runTransaction(async(tx,school)=>{
   const cls=school.collection('classes').doc(body.classId),ref=cls.collection('subjects').doc(id);
   const [c,old]=await Promise.all([tx.get(cls),tx.get(ref)]);
   if(c.data()?.active!==true)fail('Activate the class before managing subjects',409);
   if(saving&&body.existingId==null){if(old.exists)fail('Subject already exists. Edit or restore it.',409);tx.create(ref,fields);}
   else{if(!old.exists)fail('Subject not found',404);if(saving&&old.data()?.name!==body.name.trim())fail('Subject names cannot be changed after creation',409);tx.update(ref,fields);}
   return {id};
  });
 }
 if(body.action==='directoryCreateClass'){
  if(typeof body.name!=='string'||typeof body.section!=='string')throw new TenantAccessError('Invalid class',400);
  const name=body.name.trim(),section=body.section.trim().toUpperCase();
  const id=[name,section].filter(Boolean).join('-').toLowerCase().replace(/[^a-z0-9]+/g,'-').replace(/^-+|-+$/g,'');
  if(!name||!id||name.length>200||section.length>100)throw new TenantAccessError('Invalid class',400);
  return scope.runTransaction(async(tx,school)=>{
   const ref=school.collection('classes').doc(id);
   if((await tx.get(ref)).exists)throw new TenantAccessError('This class and section already exist.',409);
   tx.create(ref,{name,section,sortKey:[name,section].join(' ').toLowerCase(),active:true,createdAt:stamp(),updatedAt:stamp()});
   return {id};
  });
 }
 if(body.action==='directorySetClassActive'){
  if(typeof body.id!=='string'||!/^[a-z0-9]+(?:-[a-z0-9]+)*$/.test(body.id)||typeof body.active!=='boolean')throw new TenantAccessError('Invalid class',400);
  return scope.runTransaction(async(tx,school)=>{
   const ref=school.collection('classes').doc(body.id);
   if(!(await tx.get(ref)).exists)throw new TenantAccessError('Class not found',404);
   tx.update(ref,{active:body.active,updatedAt:stamp()});
   return {id:body.id};
  });
 }
 throw new TenantAccessError('Action not enabled for registered schools',403);
}
module.exports={directoryAction};
