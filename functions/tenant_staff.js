'use strict';
const {TenantAccessError}=require('./tenant_authorization');
const fail=(m,s=400)=>{throw new TenantAccessError(m,s);};
const validId=v=>typeof v==='string'&&v.length>0&&v.length<=250&&!v.includes('/')&&v!=='.'&&v!=='..';
const staffId=v=>typeof v==='string'&&/^EMP-\d{4}-\d{4}$/.test(v);
const slug=v=>v.trim().toLowerCase().replace(/[^a-z0-9]+/g,'-').replace(/^-+|-+$/g,'');
const fields='firstName middleName lastName fullName searchName roleType designation phone email alternateEmail whatsapp joinDate qualification highestQualification address guardianName dateOfBirth gender nationality emergencyContactName emergencyContactPhone presentAddress permanentAddress city postalCode country educationDetails subjectSpecialization experienceYears previousEmployer'.split(' ');
function staffFields(input){
 if(!input||typeof input!=='object'||Array.isArray(input)||Object.keys(input).some(k=>!fields.includes(k)))fail('Invalid staff fields');
 const d={};for(const k of fields){const v=input[k]??'';if(typeof v!=='string'||v.length>10000)fail('Invalid staff field: '+k);d[k]=v.trim();}
 if(!d.firstName||!d.lastName||!d.designation||!d.phone||!['teacher','administration','office','support'].includes(d.roleType))fail('Complete the required staff information');
 for(const k of ['email','alternateEmail']){d[k]=d[k].toLowerCase();if(d[k]&&!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(d[k]))fail('Invalid email');}
 const date=new Date(d.joinDate);if(!Number.isFinite(date.getTime())||date.getUTCFullYear()<1950||date.getTime()>Date.now()+86400000)fail('Choose a valid date of joining');
 d.fullName=[d.firstName,d.middleName,d.lastName].filter(Boolean).join(' ');d.searchName=d.fullName.toLowerCase();
 d.qualification=d.highestQualification=d.highestQualification||d.qualification;
 d.address=d.presentAddress=d.presentAddress||d.address;return d;
}
const label=d=>[d.name,d.section].filter(Boolean).join(' – ');
async function staffAction(scope,b,stamp){
 if(b.action==='directoryCreateStaff'){
  if(!Number.isInteger(b.year)||b.year<2000||b.year>2200)fail('Invalid staff registration year');
  const data=staffFields(b.fields);
  return scope.runTransaction(async(tx,school)=>{
   const counter=school.collection('counters').doc('staff_registration_'+b.year);
   const next=((await tx.get(counter)).data()?.last??0)+1;
   if(!Number.isInteger(next)||next<1||next>9999)fail('Invalid staff registration counter',409);
   const id='EMP-'+b.year+'-'+String(next).padStart(4,'0'),ref=school.collection('staff').doc(id);
   if((await tx.get(ref)).exists)fail('Staff number already exists',409);
   tx.set(counter,{last:next,updatedAt:stamp()},{merge:true});
   tx.create(ref,{...data,staffNo:id,active:true,createdAt:stamp(),updatedAt:stamp()});return {id};
  });
 }
 if(['directoryUpdateStaff','directorySetStaffActive'].includes(b.action)){
  if(!staffId(b.id))fail('Invalid staff ID');
  const data=b.action==='directoryUpdateStaff'?staffFields(b.fields):{active:b.active};
  if(b.action==='directorySetStaffActive'&&typeof b.active!=='boolean')fail('Invalid staff status');
  return scope.runTransaction(async(tx,school)=>{
   const ref=school.collection('staff').doc(b.id);if(!(await tx.get(ref)).exists)fail('Staff not found',404);
   tx.update(ref,{...data,updatedAt:stamp()});return {id:b.id};
  });
 }
 if(b.action==='directoryAssignTeacherSubjects'){
  if(!staffId(b.staffId)||!Array.isArray(b.subjects)||b.subjects.length<1||b.subjects.length>6)fail('Select 1–6 class subjects per save');
  const keys=new Set();
  for(const s of b.subjects){if(!s||!validId(s.classId)||!validId(s.id)||typeof s.name!=='string'||s.id!==slug(s.name)||keys.has(s.classId+'/'+s.id))fail('Select different active subjects');keys.add(s.classId+'/'+s.id);}
  return scope.runTransaction(async(tx,school)=>{
   const teacher=(await tx.get(school.collection('staff').doc(b.staffId))).data();
   if(teacher?.active!==true||teacher.roleType!=='teacher')fail('Select an active teacher',409);
   const groups=new Map(),assignments=[];
   for(const s of b.subjects){
    if(!groups.has(s.classId)){
     const cls=(await tx.get(school.collection('classes').doc(s.classId))).data();
     if(cls?.active!==true)fail('Only active classes can receive teachers',409);
     const ref=school.collection('teacher_class_links').doc(b.staffId+'__'+s.classId);
     const ids=(await tx.get(ref)).data()?.assignmentIds??[];
     groups.set(s.classId,{cls,ref,ids:new Set(ids)});
    }
    const catalog=(await tx.get(school.collection('classes').doc(s.classId).collection('subjects').doc(s.id))).data();
    if(catalog?.active!==true||catalog.name!==s.name)fail('A selected class subject has changed or is archived',409);
    const id=b.staffId+'__'+s.classId+'__'+s.id,ref=school.collection('teacher_assignments').doc(id),old=await tx.get(ref);
    if(old.data()?.active===true)fail('Subject already assigned',409);
    groups.get(s.classId).ids.add(id);assignments.push({s,ref,old});
   }
   for(const [classId,g] of groups)tx.set(g.ref,{staffId:b.staffId,classId,className:label(g.cls),assignmentIds:[...g.ids],active:true,updatedAt:stamp()},{merge:true});
   for(const {s,ref,old} of assignments){const data={subjectId:s.id,className:label(groups.get(s.classId).cls),active:true,updatedAt:stamp()};if(old.exists)tx.update(ref,data);else tx.create(ref,{...data,staffId:b.staffId,classId:s.classId,subject:s.name,createdAt:stamp()});}
   return {count:assignments.length};
  });
 }
 if(b.action==='directorySetAssignmentActive'){
  if(!validId(b.id)||typeof b.active!=='boolean')fail('Invalid assignment');
  return scope.runTransaction(async(tx,school)=>{
   const ref=school.collection('teacher_assignments').doc(b.id),d=(await tx.get(ref)).data();
   if(!d||!staffId(d.staffId)||!validId(d.classId))fail('Teacher assignment not found',404);
   const link=school.collection('teacher_class_links').doc(d.staffId+'__'+d.classId),ids=new Set((await tx.get(link)).data()?.assignmentIds??[]);
   if(b.active){
    const staff=(await tx.get(school.collection('staff').doc(d.staffId))).data(),cls=(await tx.get(school.collection('classes').doc(d.classId))).data();
    if(staff?.active!==true||staff.roleType!=='teacher'||cls?.active!==true)fail('Only active teachers and classes can be restored',409);ids.add(b.id);
   }else ids.delete(b.id);
   tx.update(ref,{active:b.active,updatedAt:stamp()});
   tx.set(link,{staffId:d.staffId,classId:d.classId,assignmentIds:[...ids],active:ids.size>0,updatedAt:stamp()},{merge:true});return {id:b.id};
  });
 }
 fail('Unsupported staff action',403);
}
module.exports={staffAction,staffFields};
