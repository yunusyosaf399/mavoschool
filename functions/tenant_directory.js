'use strict';
const {TenantAccessError}=require('./tenant_authorization');
async function directoryAction(scope,body,stamp){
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
