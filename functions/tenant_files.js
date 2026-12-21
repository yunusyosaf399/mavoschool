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
async function fileAction(scope,b,secret,provided){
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
module.exports={fileAction,registryId,validPath,kinds};
