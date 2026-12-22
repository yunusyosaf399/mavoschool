'use strict';
const {TenantAccessError}=require('./tenant_authorization');
const {registryId,validPath,kinds}=require('./tenant_files');
const {Timestamp,FieldValue}=require('firebase-admin/firestore');
const fail=(message,status=400)=>{throw new TenantAccessError(message,status);};
const version=t=>typeof t==='string'?t:t&&Number.isInteger(t.seconds)?new Date(t.seconds*1000).toISOString().split('.')[0]+'.'+String(t.nanoseconds).padStart(9,'0')+'Z':null;
const map=v=>v&&typeof v==='object'&&!Array.isArray(v);
async function saveAdmission(scope,b){
 if(typeof b.id!=='string'||!/^ST-\d{4}-\d{4}$/.test(b.id)||typeof b.complete!=='boolean'||!Number.isInteger(b.currentStep)||!map(b.details))fail('Invalid admission');
 const details={};
 for(const section of ['student','contact','guardian','academic','health']){
  const d=b.details[section]??{};
  if(!map(d)||Object.keys(d).length>100||Object.values(d).some(v=>typeof v!=='string'||v.length>10000))fail('Invalid admission details');
  details[section]=d;
 }
 if(Object.keys(b.details).some(k=>!(k in details)))fail('Unknown admission section');
 const val=(s,k)=>(details[s][k]??'').trim();
 const name=s=>['firstName','middleName','lastName'].map(k=>val(s,k)).filter(Boolean).join(' ');
 const classId=val('academic','classId');
 if(classId.includes('/'))fail('Invalid class');
 if(b.complete){
  for(const [s,k] of [['student','firstName'],['student','lastName'],['student','dateOfBirth'],['academic','classId'],['academic','campus'],['guardian','firstName'],['guardian','lastName'],['guardian','relationship'],['guardian','phone']])if(!val(s,k))fail('Required admission field: '+k);
  for(const email of [val('contact','email'),val('guardian','email')])if(email&&!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email))fail('Enter a valid email address.');
 }
 return scope.runTransaction(async(tx,school)=>{
  const ref=school.collection('students').doc(b.id),snap=await tx.get(ref),old=snap.data();
  if(!old)fail('Admission not found',404);
  if(!['draft','admitted'].includes(old.status)||old.status!==b.expectedStatus||old.active!==b.expectedActive||(old.details?.academic?.classId??'').trim()!==b.expectedClass||version(old.updatedAt)!==b.expectedUpdatedAt)fail('Admission changed. Reload before saving.',409);
  if(old.status==='admitted'&&classId!==b.expectedClass)fail('Use Students → Promotion to change class.',409);
  const photoPath=b.photoPath===undefined?(old.photoPath??''):b.photoPath;
  const attachments=b.attachments===undefined?(old.attachments??{}):b.attachments;
  if(typeof photoPath!=='string'||!map(attachments)||Object.keys(attachments).length>50)fail('Invalid file details');
  async function verifyFile(path,kind){
   if(!validPath(scope.schoolId,b.id,path,kind))fail('Unauthorized file path',403);
   const item=(await tx.get(school.collection('file_registry').doc(registryId(path)))).data();
   if(!item||item.studentId!==b.id||item.kind!==kind||item.path!==path)fail('File not registered',403);
   return item;
  }
  if(photoPath)await verifyFile(photoPath,'photo');
  const verifiedAttachments={};
  for(const [key,file] of Object.entries(attachments)){
   if(!map(file)||!kinds.has(file.kind)||!(key===file.kind||(file.kind==='other'&&/^other_\d+$/.test(key))))fail('Invalid attachment');
   const item=await verifyFile(file.path,file.kind);
   if(typeof file.name!=='string'||file.name.length>250)fail('Invalid filename');
   verifiedAttachments[key]={path:item.path,kind:item.kind,contentType:item.contentType,bytes:item.bytes,name:file.name.replace(/[\r\n]/g,' ')};
  }
  let cls;
  if(classId){cls=(await tx.get(school.collection('classes').doc(classId))).data();if(!cls)fail('Class not found',400);if(b.complete&&old.status==='draft'&&cls.active!==true)fail('Choose an active class before completing admission.',409);}
  const now=Timestamp.now(),status=b.complete?'admitted':old.status,active=old.status==='admitted'?old.active:b.complete;
  const fullName=name('student')||'Draft – '+old.admissionNo,guardianName=name('guardian');
  const data={details,currentStep:Math.max(0,Math.min(6,b.currentStep)),fullName,searchName:name('student').toLowerCase(),guardianName,guardianPhone:val('guardian','phone'),classId,gender:val('student','gender'),status,active,photoPath,attachments:verifiedAttachments,updatedAt:now};
  if(b.complete&&old.status!=='admitted'){data.admittedAt=now;data.enrollmentStartedAt=now;}
  tx.update(ref,data);
  if(b.complete){
   const roster={studentId:b.id,fullName,guardianName,rollNo:old.rollNo,classId,active,updatedAt:now};
   if(b.expectedClass&&b.expectedClass!==classId)tx.set(school.collection('class_rosters').doc(b.expectedClass).collection('students').doc(b.id),{...roster,classId:b.expectedClass,active:false},{merge:true});
   tx.set(school.collection('class_rosters').doc(classId).collection('students').doc(b.id),roster,{merge:true});
   tx.set(school.collection('inventory_student_directory').doc(b.id),roster);
   const child={fullName,guardianName,classId,className:[cls.name,cls.section].filter(Boolean).join(' – ')||classId,academicYear:details.academic.academicYear??'',...(b.expectedClass?{historyClassIds:FieldValue.arrayUnion(b.expectedClass)}:{})};
   tx.set(school.collection('parent_children').doc(b.id),child,{merge:true});
   const profile={fullName,admissionNo:old.admissionNo,rollNo:old.rollNo,gender:data.gender,status,active,classId};
   for(const k of ['dateOfBirth','gender','nationality'])if(details.student[k]!==undefined)profile[k]=details.student[k];
   if(details.academic.admissionDate!==undefined)profile.admissionDate=details.academic.admissionDate;
   tx.set(school.collection('parent_profiles').doc(b.id),profile);
   tx.set(school.collection('parent_documents').doc(b.id),{photoPath,attachments:verifiedAttachments});
  }
  tx.set(school.collection('student_photo_directory').doc(b.id),{photoPath});
  return {status,active,updatedAt:version(now)};
 });
}
module.exports={saveAdmission,version};
