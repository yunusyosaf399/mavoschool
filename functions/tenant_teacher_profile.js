'use strict';
const {TenantAccessError}=require('./tenant_authorization');
const profileFields=['fullName','staffNo','designation','joinDate','email','phone','qualification','subjectSpecialization'];
const contractFields=['type','startDate','endDate','details'];
function project(source,fields){
 const out={};
 for(const k of fields){
  const value=source?.[k];
  if(value===undefined||value===null)continue;
  if(typeof value!=='string'||value.length>20000)throw new TenantAccessError('Invalid stored employee information',409);
  out[k]=value;
 }
 return out;
}
async function teacherProfileAction(scope,body){
 if(body.action!=='teacherProfileRead')throw new TenantAccessError('Invalid teacher profile action',403);
 // Never accept another employee's identifier, even inside the same school.
 if(Object.hasOwn(body,'staffId')||Object.hasOwn(body,'uid')||Object.hasOwn(body,'employeeId')||Object.hasOwn(body,'userId'))throw new TenantAccessError('Profile target is determined by the signed-in account',400);
 return scope.runTransaction(async(tx,school,actor)=>{
  if(actor?.uid!==scope.uid||actor?.role!=='teacher'||typeof actor.staffId!=='string'||!/^EMP-\d{4}-\d{4}$/.test(actor.staffId))throw new TenantAccessError('Verified teacher required',403);
  const [staff,contract]=await Promise.all([
   tx.get(school.collection('staff').doc(actor.staffId)),
   tx.get(school.collection('staff_contracts').doc(actor.staffId))
  ]);
  const data=staff.data(),terms=contract.data();
  if(data?.active!==true||data.roleType!=='teacher')throw new TenantAccessError('Staff profile unavailable',403);
  if(terms?.staffId!==undefined&&terms.staffId!==actor.staffId)throw new TenantAccessError('Contract identity mismatch',409);
  return {profile:{...project(data,profileFields),staffNo:actor.staffId},contract:project(terms,contractFields)};
 });
}
module.exports={teacherProfileAction};
