'use strict';
const {TenantAccessError}=require('./tenant_authorization');
const id=x=>typeof x==='string'&&/^[A-Za-z0-9_-]{1,250}$/.test(x);
async function cashbookRecorders(scope,b){
 if(!Array.isArray(b.entryIds)||!b.entryIds.length||b.entryIds.length>100||!b.entryIds.every(id)||new Set(b.entryIds).size!==b.entryIds.length)throw new TenantAccessError('Invalid transaction references',400);
 return scope.runTransaction(async(tx,school)=>{
  const actors=new Set();
  for(const entry of await Promise.all(b.entryIds.map(i=>tx.get(school.collection('finance_ledger').doc(i))))){
   const data=entry.data();if(data&&id(data.createdBy)&&data.entryId===entry.id)actors.add(data.createdBy);
  }
  const rows=[];
  for(const uid of actors){
   const [user,member]=await Promise.all([tx.get(school.collection('users').doc(uid)),tx.get(school.collection('members').doc(uid))]);
   const p=user.data(),m=member.data();
   if(!m&&!p)continue;
   const name=[p?.fullName,p?.displayName,p?.name,m?.fullName,m?.displayName,m?.name].find(x=>typeof x==='string'&&x.trim())??'';
   rows.push({uid,name:name.slice(0,200),role:typeof m?.role==='string'?m.role:typeof p?.role==='string'?p.role:''});
  }
  return {rows};
 });
}
module.exports={cashbookRecorders};
