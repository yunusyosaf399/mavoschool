'use strict';
const {TenantAccessError}=require('./tenant_authorization');
const {staffAction}=require('./tenant_staff');
const {saveAdmission,version}=require('./tenant_admission');
const {Timestamp}=require('firebase-admin/firestore');
async function directoryAction(scope,body,stamp){
 if(['directoryCreateStaff','directoryUpdateStaff','directorySetStaffActive','directoryAssignTeacherSubjects','directorySetAssignmentActive'].includes(body.action))return staffAction(scope,body,stamp);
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
