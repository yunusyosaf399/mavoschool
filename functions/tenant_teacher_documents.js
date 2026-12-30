'use strict';
const {TenantAccessError}=require('./tenant_authorization');
const {registryId}=require('./tenant_files');
const fail=(m,s=403)=>{throw new TenantAccessError(m,s);};
const uuid=/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/;
async function asset(tx,school,schoolId,kind,staffId){
 const assetId=kind==='contract'?staffId:'school';
 const prefix='schools/'+schoolId+'/'+(kind==='contract'?'staff-contracts/'+staffId+'/':'branding/logo/');
 const type=kind==='contract'?'application/pdf':'image/png',max=kind==='contract'?5242880:1048576,min=kind==='contract'?5:33;
 const current=(await tx.get(school.collection('private_assets').doc(kind+'_'+assetId))).data();
 if(!current)return null;
 const version=typeof current.path==='string'&&current.path.startsWith(prefix)?current.path.slice(prefix.length):'';
 if(!uuid.test(version)||current.kind!==kind||current.assetId!==assetId||current.contentType!==type||!Number.isInteger(current.bytes)||current.bytes<min||current.bytes>max)fail('Invalid registered employment asset',409);
 const registry=(await tx.get(school.collection('file_registry').doc(registryId(current.path)))).data();
 if(!registry||['path','kind','assetId','contentType','bytes'].some(k=>registry[k]!==current[k]))fail('Registered employment asset unavailable',409);
 return {path:current.path,version,bytes:current.bytes,contentType:type,assetId};
}
async function teacherDocumentsAction(scope,b,mode='metadata'){
 if(!['metadata','contract','logo'].includes(mode)||['staffId','assetId','path','uid','employeeId','userId'].some(k=>Object.hasOwn(b,k)))fail('Document identity is determined by the verified teacher',400);
 return scope.runTransaction(async(tx,school,actor)=>{
  if(actor?.uid!==scope.uid||actor.role!=='teacher'||!/^EMP-\d{4}-\d{4}$/.test(actor.staffId??''))fail('Verified teacher required');
  if(mode!=='metadata'){
   if(!uuid.test(b.version??''))fail('Invalid document version',400);
   const item=await asset(tx,school,scope.schoolId,mode,actor.staffId);
   if(!item||item.version!==b.version)fail('Document changed or unavailable. Refresh.',404);
   return item;
  }
  const staff=(await tx.get(school.collection('staff').doc(actor.staffId))).data();
  if(staff?.active!==true||staff.roleType!=='teacher'||typeof staff.fullName!=='string'||!staff.fullName.trim())fail('Staff profile unavailable');
  const identity=(await tx.get(school)).data(),branding={};
  for(const k of ['name','address','phones','phone','email'])if(typeof identity?.[k]==='string')branding[k]=identity[k].trim();
  if(!branding.name)fail('Registered school identity unavailable',409);
  const contract=await asset(tx,school,scope.schoolId,'contract',actor.staffId);
  const logo=await asset(tx,school,scope.schoolId,'logo',actor.staffId);
  return {staffId:actor.staffId,name:staff.fullName,designation:typeof staff.designation==='string'?staff.designation:'',branding,contractVersion:contract?.version??'',logoVersion:logo?.version??''};
 });
}
module.exports={teacherDocumentsAction};
