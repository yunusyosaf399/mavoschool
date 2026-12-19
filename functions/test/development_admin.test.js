'use strict';
const test=require('node:test');
const assert=require('node:assert/strict');
const {groups,selectedGroups,checkDevelopment,developmentResetAction}=require('../development_admin');
const {OWNER_UID}=require('../portal');
const it={role:'it_admin',active:true,permissions:{it_reset:true}};
test('development access requires active IT, explicit mode and reset permission',()=>{
  assert.doesNotThrow(()=>checkDevelopment('it',it,{mode:'development'},true));
  assert.doesNotThrow(()=>checkDevelopment(OWNER_UID,{role:'owner',active:true},{mode:'development'},true));
  for(const mode of [undefined,{}, {mode:'production'}])
    assert.throws(()=>checkDevelopment('it',it,mode,true),e=>e.status===403);
  for(const user of [{...it,active:false},{...it,removed:true},{...it,permissions:{}},{role:'principal',active:true}])
    assert.throws(()=>checkDevelopment('it',user,{mode:'development'},true),e=>e.status===403);
  assert.throws(()=>checkDevelopment(OWNER_UID,{role:'owner',active:true},{mode:'production'},true));
});
test('selection never includes protected accounts, credentials or audit roots',()=>{
  const roots=Object.values(groups).flat();
  for(const protectedRoot of ['users','ai_credentials','school_admin_control','development_reset_operations','counters','school_automation'])
    assert.ok(!roots.includes(protectedRoot));
  assert.equal(new Set(roots).size,roots.length);
  assert.deepEqual(selectedGroups(['academic','finance']),['finance','academic']);
  for(const selection of [['users'],['core'],['finance','finance'],[],['../users']])
    assert.throws(()=>selectedGroups(selection),e=>e.status===400);
  assert.deepEqual(selectedGroups(Object.keys(groups)),Object.keys(groups));
});
test('production denies reset before enumerating any school records',async()=>{
  const db={collection(name){assert.equal(name,'users');return {doc(){return {get:async()=>({data:()=>it})}}}},
    doc(path){assert.equal(path,'school_admin_control/mode');return {get:async()=>({data:()=>({mode:'production'})})}}};
  await assert.rejects(developmentResetAction(db,{uid:'it',role:'it_admin'},{action:'developmentResetPreview',groups:['finance']},()=>null),e=>e.status===403);
});
