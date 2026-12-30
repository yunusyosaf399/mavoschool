'use strict';
const {createHash,randomUUID}=require('node:crypto');
const {TenantAccessError}=require('./tenant_authorization');
const actions=['directoryReadStaffContract','directorySaveStaffContract'];
const limits={type:80,startDate:10,endDate:10,details:2000};
const fail=(message,status=400)=>{throw new TenantAccessError(message,status);};
const validUid=v=>typeof v==='string'&&v.length>0&&v.length<=128&&!v.includes('/')&&v!=='.'&&v!=='..';
const validStaffId=v=>typeof v==='string'&&/^EMP-\d{4}-\d{4}$/.test(v);
function dateValid(v){
 if(v==='')return true;
 if(!/^\d{4}-\d{2}-\d{2}$/.test(v)||v.startsWith('0000-'))return false;
 const d=new Date(v+'T00:00:00Z');
 return Number.isFinite(d.getTime())&&d.toISOString().slice(0,10)===v;
}
function contractFields(input){
 if(!input||typeof input!=='object'||Array.isArray(input)||Object.keys(input).length!==4||Object.keys(input).some(k=>!Object.hasOwn(limits,k)))fail('Invalid contract fields');
 const result={};
 for(const [key,max] of Object.entries(limits)){
  if(typeof input[key]!=='string'||input[key].trim().length>max)fail('Invalid contract field: '+key);
  result[key]=input[key].trim();
 }
 if(!dateValid(result.startDate)||!dateValid(result.endDate))fail('Enter valid dates in YYYY-MM-DD format');
 if(result.startDate&&result.endDate&&result.endDate<result.startDate)fail('Contract end date cannot precede the start date');
 return result;
}
function existingFields(data){
 const fields={};
 for(const key of Object.keys(limits)){
  const value=data[key]??'';
  if(typeof value!=='string'||value.length>20000)fail('Stored contract details are invalid',409);
  fields[key]=value;
 }
 return fields;
}
function revision(data,staffId){
 if(!data)return null;
 return createHash('sha256').update(JSON.stringify([staffId,existingFields(data),data.contractRevision??null])).digest('hex');
}
async function staffContractAction(scope,body,stamp){
 if(!actions.includes(body.action))fail('Invalid staff contract action',403);
 if(!validUid(body.userId)||!validStaffId(body.staffId))fail('Invalid linked teacher identity');
 const saving=body.action==='directorySaveStaffContract';
 const fields=saving?contractFields(body.fields):null;
 if(saving&&body.expectedRevision!==null&&!(typeof body.expectedRevision==='string'&&/^[a-f0-9]{64}$/.test(body.expectedRevision)))fail('A current contract revision is required');
 // Called only through the owner authorization scope. Its transaction
 // rechecks the owner's active membership and school status before writes.
 return scope.runTransaction(async(tx,school)=>{
  const ref=school.collection('staff_contracts').doc(body.staffId);
  const [account,member,staff,contract]=await Promise.all([
   tx.get(school.collection('users').doc(body.userId)),
   tx.get(school.collection('members').doc(body.userId)),
   tx.get(school.collection('staff').doc(body.staffId)),
   tx.get(ref)
  ]);
  const user=account.data(),membership=member.data(),employee=staff.data(),old=contract.data();
  if(!user||user.role!=='teacher'||user.removed===true||user.staffId!==body.staffId||
    membership?.role!=='teacher'||typeof user.email!=='string'||!user.email||
    employee?.active!==true||employee.roleType!=='teacher'||![employee.email,employee.alternateEmail].includes(user.email))fail('Linked teacher information changed or is unavailable',409);
  if(old?.staffId!==undefined&&old.staffId!==body.staffId)fail('Contract identity mismatch',409);
  const current=revision(old,body.staffId);
  if(!saving)return {staffId:body.staffId,contract:old?existingFields(old):{},revision:current};
  if(body.expectedRevision!==current)fail('Contract changed. Reopen the editor before saving.',409);
  const next={...fields,staffId:body.staffId,contractRevision:randomUUID(),updatedBy:scope.uid,updatedAt:stamp()};
  if(old)tx.update(ref,next);else tx.create(ref,{...next,createdAt:stamp(),createdBy:scope.uid});
  return {staffId:body.staffId,contract:fields,revision:revision(next,body.staffId)};
 });
}
module.exports={staffContractActions:actions,staffContractAction,contractFields};
