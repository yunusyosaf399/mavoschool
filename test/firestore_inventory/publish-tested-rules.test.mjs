import assert from 'node:assert/strict';
import { test } from 'node:test';
import { publishTestedRules } from './publish-tested-rules.mjs';
const source='rules_version = "2";';
const old='projects/suffah-high-school/rulesets/old',next='projects/suffah-high-school/rulesets/new';
function mock({same=false,race=false,badSource=false,patchFails=false}={}){
  const calls=[];let release=old,gets=0;
  async function request({method,url,data}){
    calls.push({method,url,data});
    if(method==='GET'&&url.endsWith('/releases/cloud.firestore')){
      gets++;if(race&&gets===2)release='projects/suffah-high-school/rulesets/other';
      return {data:{rulesetName:release}};
    }
    if(method==='GET'&&url.endsWith('/rulesets/old'))return {data:{source:{files:[{name:'firestore.rules',content:same?source:'old'}]}}};
    if(method==='POST'&&url.endsWith('/rulesets'))return {data:{name:next}};
    if(method==='GET'&&url.endsWith('/rulesets/new'))return {data:{source:{files:[{name:'firestore.rules',content:badSource?'different':source}]}}};
    if(method==='PATCH'&&url.endsWith('/releases/cloud.firestore')){
      if(patchFails)throw Error('permission denied');
      assert.equal(data.release.rulesetName,next);assert.equal(data.updateMask,'rulesetName');release=next;
      return {data:{rulesetName:release}};
    }
    throw Error('Unexpected request '+method+' '+url);
  }
  return {request,calls};
}
test('updates and verifies existing release without creating a duplicate release',async()=>{
  const m=mock();
  assert.deepEqual(await publishTestedRules(m.request,source),{ruleset:next,changed:true});
  assert.equal(m.calls.filter(c=>c.method==='PATCH').length,1);
  assert.equal(m.calls.filter(c=>c.method==='POST'&&c.url.endsWith('/releases')).length,0);
});
test('already deployed source is a no-op',async()=>{
  const m=mock({same:true});
  assert.deepEqual(await publishTestedRules(m.request,source),{ruleset:old,changed:false});
  assert.equal(m.calls.length,2);
});
test('mismatched source and concurrent changes fail before patch',async()=>{
  for(const options of [{badSource:true},{race:true}]){
    const m=mock(options);
    await assert.rejects(publishTestedRules(m.request,source));
    assert.equal(m.calls.filter(c=>c.method==='PATCH').length,0);
  }
});
test('a permission failure never falls back to release creation or deletion',async()=>{
  const m=mock({patchFails:true});
  await assert.rejects(publishTestedRules(m.request,source),/permission denied/);
  assert.equal(m.calls.filter(c=>c.method==='DELETE'||(c.method==='POST'&&c.url.endsWith('/releases'))).length,0);
});
