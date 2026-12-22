'use strict';
const {TenantAccessError}=require('./tenant_authorization');
const {createHash,timingSafeEqual}=require('node:crypto');
const kinds=new Set(['birth_certificate','transfer_certificate','previous_school_certificate','medical_report','other']);
const types=new Set(['application/pdf','image/jpeg','image/png','image/webp']);
const validId=id=>typeof id==='string'&&/^ST-\d{4}-\d{4}$/.test(id);
const fail=(m,s=400)=>{throw new TenantAccessError(m,s);};
const registryId=path=>createHash('sha256').update(path).digest('hex');
function validPath(school,id,path,kind){
 if(!validId(id)||typeof path!=='string')return false;
 const prefix='schools/'+school+'/'+(kind==='photo'?'student-photos/'+id+'/':'student-documents/'+id+'/'+kind+'/');
 return path.startsWith(prefix)&&/^[a-f0-9-]{36}$/.test(path.slice(prefix.length));
}
function secretMatches(a,b){if(!a||!b)return false;const x=Buffer.from(a),y=Buffer.from(b);return x.length===y.length&&timingSafeEqual(x,y);}
const staffId=id=>typeof id==='string'&&/^EMP-\d{4}-\d{4}$/.test(id);
const uuid=/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/;
function assetPrefix(school,kind,id){
 if(kind==='contract'&&staffId(id))return 'schools/'+school+'/staff-contracts/'+id+'/';
 if(kind==='logo'&&id==='school')return 'schools/'+school+'/branding/logo/';
 fail('Invalid school asset');
}
async function assetAction(scope,b,secret,provided){
 const {kind,assetId:id}=b,prefix=assetPrefix(scope.schoolId,kind,id);
 return scope.runTransaction(async(tx,school)=>{
  if(kind==='contract'&&!(await tx.get(school.collection('staff').doc(id))).exists)fail('Staff member not found',404);
  const pointer=school.collection('private_assets').doc(kind+'_'+id),current=(await tx.get(pointer)).data();
  if(b.action==='assetAuthorize')return {path:current?.path??''};
  if(b.action==='assetRead'){
   if(!current||current.kind!==kind||current.assetId!==id||typeof current.path!=='string'||!current.path.startsWith(prefix)||!uuid.test(current.path.slice(prefix.length)))fail('File not found',404);
   const item=(await tx.get(school.collection('file_registry').doc(registryId(current.path)))).data();
   if(!item||item.path!==current.path||item.kind!==kind||item.assetId!==id)fail('File not found',404);
   return item;
  }
  if(b.action!=='assetRegister'||!secretMatches(secret,provided))fail('Worker authorization required',403);
  const {path,contentType,bytes,expectedPath}=b;
  if(typeof path!=='string'||!path.startsWith(prefix)||!uuid.test(path.slice(prefix.length))||contentType!==(kind==='contract'?'application/pdf':'image/png')||!Number.isInteger(bytes)||bytes<1||bytes>(kind==='contract'?5242880:1048576))fail('Invalid asset metadata');
  if(typeof expectedPath!=='string'||expectedPath!==(current?.path??''))fail('File changed. Refresh and retry.',409);
  const item={path,kind,assetId:id,contentType,bytes};
  tx.create(school.collection('file_registry').doc(registryId(path)),item);
  tx.set(pointer,item);
  return item;
 });
}
async function changeAttachment(scope,b){
 if(!validId(b.id)||typeof b.key!=='string'||!(kinds.has(b.key)||/^other_\d{1,20}$/.test(b.key))||typeof b.expectedPath!=='string'||b.expectedPath.length>500)fail('Invalid attachment request');
 return scope.runTransaction(async(tx,school)=>{
  const ref=school.collection('students').doc(b.id),d=(await tx.get(ref)).data();
  if(!d)fail('Student not found',404);
  const files={...(d.attachments??{})},old=files[b.key];
  if((old?.path??'')!==b.expectedPath||(!old&&b.replacement===null))fail('Document changed. Refresh and retry.',409);
  if(b.replacement===null)delete files[b.key];
  else{
   const v=b.replacement,kind=b.key.startsWith('other_')?'other':b.key;
   if(!v||typeof v.name!=='string'||!v.name.trim()||v.name.length>250||v.kind!==kind||!validPath(scope.schoolId,b.id,v.path,kind))fail('Invalid attachment',403);
   const item=(await tx.get(school.collection('file_registry').doc(registryId(v.path)))).data();
   if(!item||item.studentId!==b.id||item.kind!==kind||item.path!==v.path)fail('File not registered',403);
   files[b.key]={path:item.path,kind,contentType:item.contentType,bytes:item.bytes,name:v.name.replace(/[\r\n]/g,' ')};
  }
  if(Object.keys(files).length>50)fail('Maximum 50 attachments per student');
  tx.update(ref,{attachments:files,updatedAt:require('firebase-admin/firestore').Timestamp.now()});
  if(d.status==='admitted')tx.set(school.collection('parent_documents').doc(b.id),{photoPath:d.photoPath??'',attachments:files});
  return {id:b.id};
 });
}
const roles=['Director','Principal','Accountant','Controller of Examination','Other authorized officer','School seal'];
function authSlot(kind,slot){
 if(!['signature','badge'].includes(kind)||!Number.isInteger(slot)||slot<1||slot>(kind==='signature'?4:3))fail('Invalid authorization image slot');
 return kind+'_'+slot;
}
function authPublic(d){return {kind:d.kind,slot:d.slot,name:d.name,role:d.role,version:d.version};}
function authPath(school,kind,slot){return 'schools/'+school+'/authorization-images/'+kind+'/'+slot+'/';}
async function authorizationImageAction(scope,b,secret,provided){
 return scope.runTransaction(async(tx,school)=>{
  const col=school.collection('private_assets');
  if(b.action==='authorizationList'){
   const slots=[...Array.from({length:4},(_,i)=>'signature_'+(i+1)),...Array.from({length:3},(_,i)=>'badge_'+(i+1))];
   const rows=await Promise.all(slots.map(k=>tx.get(col.doc(k))));
   return {items:rows.map(r=>r.data()).filter(d=>d&&d.version&&d.path).map(authPublic)};
  }
  const {kind,slot}=b,key=authSlot(kind,slot),prefix=authPath(scope.schoolId,kind,slot),ref=col.doc(key),current=(await tx.get(ref)).data();
  if(b.action==='authorizationPrepare')return {version:current?.version??''};
  if(b.action==='authorizationRead'){
   if(!current||current.version!==b.version||current.kind!==kind||current.slot!==slot||!uuid.test(current.version)||current.path!==prefix+current.version)fail('Authorization image changed or not found',404);
   const item=(await tx.get(school.collection('file_registry').doc(registryId(current.path)))).data();
   if(!item||item.path!==current.path||item.kind!==kind||item.slot!==slot||item.version!==current.version)fail('Authorization image not found',404);
   return item;
  }
  if(b.action==='authorizationRemove'){
   if(!current||current.version!==b.version)fail('Authorization image changed. Refresh.',409);
   tx.delete(ref);return {};
  }
  if(b.action!=='authorizationRegister'||!secretMatches(secret,provided))fail('Worker authorization required',403);
  const {name,role,version,path,bytes,expectedVersion}=b;
  if(typeof name!=='string'||!name.trim()||name.trim().length>80||/[\x00-\x1f]/.test(name)||!roles.includes(role)||(kind==='signature'&&role==='School seal')||!uuid.test(version??'')||path!==prefix+version||!Number.isInteger(bytes)||bytes<1||bytes>10485760||b.contentType!=='image/png')fail('Invalid authorization image');
  if(typeof expectedVersion!=='string'||expectedVersion!==(current?.version??''))fail('Authorization image changed. Refresh.',409);
  const item={kind,slot,name:name.trim(),role,version,path,bytes,contentType:'image/png'};
  tx.create(school.collection('file_registry').doc(registryId(path)),item);
  tx.set(ref,item);
  return authPublic(item);
 });
}
async function fileAction(scope,b,secret,provided){
 if(['authorizationList','authorizationPrepare','authorizationRegister','authorizationRead','authorizationRemove'].includes(b.action))return authorizationImageAction(scope,b,secret,provided);
 if(['assetAuthorize','assetRegister','assetRead'].includes(b.action))return assetAction(scope,b,secret,provided);
 if(!validId(b.studentId))fail('Invalid student');
 const id=b.studentId;
 return scope.runTransaction(async(tx,school)=>{
  const student=await tx.get(school.collection('students').doc(id));
  if(!student.exists)fail('Student not found',404);
  if(b.action==='authorize')return {schoolId:scope.schoolId,studentId:id};
  if(b.action==='register'){
   if(!secretMatches(secret,provided))fail('Worker authorization required',403);
   const {path,kind,contentType,bytes}=b;
   if(!validPath(scope.schoolId,id,path,kind)||!(kind==='photo'||kinds.has(kind))||!types.has(contentType)||!Number.isInteger(bytes)||bytes<1||bytes>(kind==='photo'?102400:5242880)||(kind==='photo'&&contentType!=='image/webp'))fail('Invalid upload metadata');
   tx.create(school.collection('file_registry').doc(registryId(path)),{path,studentId:id,kind,contentType,bytes});
   return {path};
  }
  if(b.action==='read'){
   if(typeof b.path!=='string'||b.path.length>500)fail('Invalid path');
   const record=(await tx.get(school.collection('file_registry').doc(registryId(b.path)))).data();
   if(!record||record.studentId!==id||record.path!==b.path||!validPath(scope.schoolId,id,b.path,record.kind))fail('File not found',404);
   return record;
  }
  fail('Unsupported file action',403);
 });
}
module.exports={fileAction,registryId,validPath,kinds,changeAttachment};
