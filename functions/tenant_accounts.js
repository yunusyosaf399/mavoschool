'use strict';
const {TenantAccessError}=require('./tenant_authorization');
const rolePermissions={
 it_admin:['messages'],examiner:['messages'],accountant:['messages'],clerk:['messages'],canteen_seller:['messages','inventory_access'],inventory_manager:['messages','inventory_access'],
 parent:['parent_profile','parent_fees','parent_attendance','parent_exams','parent_documents','parent_syllabus','messages'],
 teacher:['teacher_profile','teacher_payroll','teacher_academics','teacher_classwork','teacher_attendance','teacher_analytics','teacher_syllabus','messages'],
 principal:['principal_exams','principal_syllabus','messages']
};
const fail=(m,s=400)=>{throw new TenantAccessError(m,s);};
const hasRole=r=>typeof r==='string'&&Object.hasOwn(rolePermissions,r);
const validUid=v=>typeof v==='string'&&/^[A-Za-z0-9_-]{1,128}$/.test(v);
function permissions(role,value){
 if(!hasRole(role)||!value||typeof value!=='object'||Array.isArray(value)||Object.entries(value).some(([k,v])=>!rolePermissions[role].includes(k)||typeof v!=='boolean'))fail('Unsupported permission');
 return value;
}
function childIds(role,ids){
 if(!Array.isArray(ids)||ids.length>50||new Set(ids).size!==ids.length||ids.some(i=>typeof i!=='string'||!/^ST-\d{4}-\d{4}$/.test(i))||(role!=='parent'&&ids.length))fail('Invalid child links');
 return ids;
}
async function accountAction(scope,b,auth,db,stamp,createdTarget=null){
 if(b.action==='directoryCreateAccount'){
  const email=typeof b.email==='string'?b.email.trim().toLowerCase():'';
  if(!hasRole(b.role)||!email||email.length>254||!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email)||typeof b.password!=='string'||b.password.length<12||b.password.length>128||typeof b.name!=='string'||!b.name.trim()||b.name.trim().length>200)fail('Invalid new account');
  // Only newly created identities may bypass the pre-existing account email-verification check.
  let target;
  try{target=await auth.createUser({email,password:b.password,displayName:b.name.trim(),emailVerified:false});}
  catch(e){if(e.code==='auth/email-already-exists')fail('This email already has a sign-in account',409);throw e;}
  try{return await accountAction(scope,{...b,action:'directoryLinkAccount',uid:target.uid},auth,db,stamp,target);}
  catch(e){
   // Do not delete a newly created identity after an uncertain database commit.
   // Without a school link it has no operational access. Reconcile manually.
   throw new TenantAccessError('Account setup could not be confirmed. Contact support with the new account email. '+(e instanceof TenantAccessError?e.message:''),e instanceof TenantAccessError?e.status:503);
  }
 }
 if(b.action==='directoryLinkAccount'){
  // Link a pre-created, verified Auth account; do not take over an existing school account.
  const role=b.role,name=typeof b.name==='string'?b.name.trim():'',email=typeof b.email==='string'?b.email.trim().toLowerCase():'';
  if(!hasRole(role)||!name||name.length>200||!email||email.length>254||!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email)||!validUid(b.uid)||b.uid===scope.uid)fail('Invalid account information');
  const ids=childIds(role,b.linkedStudentIds??[]);
  if(role==='parent'&&(!ids.length||b.guardianConfirmed!==true))fail('Confirm guardian identity and select children');
  if(role==='teacher'&&(typeof b.staffId!=='string'||!/^EMP-\d{4}-\d{4}$/.test(b.staffId)))fail('Select an active teacher');
  if(role!=='teacher'&&b.staffId)fail('Only teachers may link a staff profile');
  let target;try{target=await auth.getUser(b.uid);}catch(_){fail('Authentication account unavailable',404);}
  if(target.disabled||(!target.emailVerified&&!(createdTarget&&createdTarget.uid===b.uid&&target.uid===b.uid))||target.email?.toLowerCase()!==email)fail('Account identity is not verified',403);
  return scope.runTransaction(async(tx,school)=>{
   const link=db.collection('school_links').doc(b.uid),member=school.collection('members').doc(b.uid),user=school.collection('users').doc(b.uid);
   const [l,m,u,admin,application]=await Promise.all([tx.get(link),tx.get(member),tx.get(user),tx.get(db.collection('platform_admins').doc(b.uid)),tx.get(db.collection('school_applications').doc(b.uid))]);
   if(l.exists||m.exists||u.exists||admin.exists||application.exists)fail('Account already assigned or reserved',409);
   let staff;
   if(role==='teacher'){
    staff=(await tx.get(school.collection('staff').doc(b.staffId))).data();
    if(staff?.active!==true||staff.roleType!=='teacher'||staff.fullName!==name||![staff.email,staff.alternateEmail].includes(email))fail('Teacher information changed',409);
    const existing=await tx.get(school.collection('users').where('staffId','==',b.staffId));
    if(existing.docs.some(d=>d.data().removed!==true))fail('Teacher already linked',409);
   }
   for(const id of ids){
    const d=(await tx.get(school.collection('students').doc(id))).data();
    if(d?.status!=='admitted'||d.active===false||d.details?.guardian?.email?.trim().toLowerCase()!==email)fail('Verify the guardian email on each admitted student first',409);
   }
   const profile={displayName:name,email,role,active:true,removed:false,linkedStudentIds:ids,permissions:role==='it_admin'?{it_reset:false}:{},createdBy:scope.uid,createdAt:stamp(),updatedAt:stamp(),...(staff?{staffId:b.staffId,staffNo:staff.staffNo??b.staffId}:{})};
   tx.create(link,{schoolId:scope.schoolId,createdAt:stamp()});tx.create(member,{role,active:true,createdAt:stamp()});tx.create(user,profile);return {uid:b.uid,email};
  });
 }
 if(['directorySetAccountActive','directorySaveAccountAccess','directoryRemoveAccount'].includes(b.action)){
  if(!validUid(b.uid)||b.uid===scope.uid)fail('Invalid account');
  return scope.runTransaction(async(tx,school)=>{
   const user=school.collection('users').doc(b.uid),member=school.collection('members').doc(b.uid),link=db.collection('school_links').doc(b.uid);
   const [u,m,l]=await Promise.all([tx.get(user),tx.get(member),tx.get(link)]),d=u.data();
   if(!d||!hasRole(d.role)||m.data()?.role!==d.role||l.data()?.schoolId!==scope.schoolId)fail('Account not available',404);
   if(d.removed===true&&b.action!=='directoryRemoveAccount')fail('Account removed',409);
   if(b.action==='directorySetAccountActive'){
    if(typeof b.active!=='boolean')fail('Invalid account status');
    tx.update(user,{active:b.active,updatedAt:stamp()});tx.update(member,{active:b.active});
   }else if(b.action==='directoryRemoveAccount'){
    tx.update(user,{active:false,removed:true,removedAt:stamp(),updatedAt:stamp()});tx.update(member,{active:false});
   }else{
    const p=permissions(d.role,b.permissions),ids=childIds(d.role,b.linkedStudentIds);
    for(const id of ids){
     const child=(await tx.get(school.collection('students').doc(id))).data();
     if(child?.status!=='admitted'||child.active===false||child.details?.guardian?.email?.trim().toLowerCase()!==d.email)fail('Guardian verification required',409);
    }
    tx.update(user,{permissions:d.role==='it_admin'?{...p,it_reset:false}:p,linkedStudentIds:ids,updatedAt:stamp()});
   }
   return {uid:b.uid};
  });
 }
 fail('Unsupported account action',403);
}
module.exports={accountAction,rolePermissions,permissions,childIds};
