'use strict';
const {test}=require('node:test');
const assert=require('node:assert/strict');
const {authorizeSchoolOwner}=require('../tenant_authorization');
const {directoryAction}=require('../tenant_directory');
const stamp=()=> 'server-time';
const staffId='EMP-2026-0001',userId='teacher-a',root='schools/a';
const path=root+'/staff_contracts/'+staffId;
const fields={type:'Permanent',startDate:'2026-01-01',endDate:'',details:'Agreed terms'};
function fixture(){
 const map=new Map([
  [root,{status:'active'}],['school_links/owner-a',{schoolId:'a'}],[root+'/members/owner-a',{role:'owner',active:true}],
  [root+'/users/'+userId,{role:'teacher',active:true,staffId,email:'teacher@example.test'}],
  [root+'/members/'+userId,{role:'teacher',active:true}],
  [root+'/staff/'+staffId,{active:true,roleType:'teacher',email:'teacher@example.test'}],
  ['schools/b/staff_contracts/'+staffId,{details:'Private other school'}],
  ['staff_contracts/'+staffId,{details:'Legacy private contract'}],
 ]);
 const ref=path=>({path,collection:n=>ref(path+'/'+n),doc:n=>ref(path+'/'+n)});
 const reads=[],writes=[];
 const tx={get:async r=>{reads.push(r.path);return {data:()=>map.get(r.path)};},
  create:(r,d)=>{assert(!map.has(r.path));writes.push(r.path);map.set(r.path,d);},
  update:(r,d)=>{assert(map.has(r.path));writes.push(r.path);map.set(r.path,{...map.get(r.path),...d});}};
 const db={collection:n=>ref(n),runTransaction:async fn=>fn(tx)};
 const authorize=(uid='owner-a',schoolId='a')=>authorizeSchoolOwner({auth:{verifyIdToken:async()=>({uid,email_verified:true})},db,token:'ok',schoolId});
 const read=scope=>directoryAction(scope,{action:'directoryReadStaffContract',userId,staffId},stamp);
 const save=(scope,expectedRevision,value=fields,overrides={})=>directoryAction(scope,{action:'directorySaveStaffContract',userId,staffId,expectedRevision,fields:value,...overrides},stamp);
 return {map,reads,writes,authorize,read,save};
}
test('owner creates and edits contract in school only, preserving existing metadata',async()=>{
 const f=fixture(),scope=await f.authorize();
 assert.deepEqual(await f.read(scope),{staffId,contract:{},revision:null});
 const first=await f.save(scope,null);
 assert.match(first.revision,/^[a-f0-9]{64}$/);
 assert.deepEqual(first.contract,fields);
 assert.equal(f.map.get(path).createdBy,'owner-a');
 assert.equal(f.map.get(path).updatedBy,'owner-a');
 f.map.set(path,{...f.map.get(path),documentMetadata:'preserve'});
 const second=await f.save(scope,first.revision,{...fields,details:'Updated terms'});
 assert.notEqual(first.revision,second.revision);
 assert.equal(f.map.get(path).documentMetadata,'preserve');
 assert.equal((await f.read(scope)).contract.details,'Updated terms');
 assert(f.writes.every(p=>p===path));
 assert(f.reads.every(p=>p.startsWith(root)||p==='school_links/owner-a'));
 assert.equal(f.map.get('schools/b/staff_contracts/'+staffId).details,'Private other school');
});
test('stale creates and edits, missing revisions and invalid original fields are rejected',async()=>{
 const f=fixture(),scope=await f.authorize(),first=await f.save(scope,null);
 await assert.rejects(f.save(scope,null),{status:409});
 await assert.rejects(f.save(scope,undefined),{status:400});
 const next=await f.save(scope,first.revision,{...fields,details:'New terms'});
 await assert.rejects(f.save(scope,first.revision),{status:409});
 for(const value of [
  {...fields,startDate:'2026-02-30'},
  {...fields,endDate:'2025-01-01'},
  {...fields,details:'x'.repeat(2001)},
  {...fields,type:3},
  {...fields,privatePath:'secret'},
 ])await assert.rejects(f.save(scope,next.revision,value),{status:400});
 assert.equal(f.writes.length,2);
});
test('linked teacher identity, school ownership and active staff are required on every write',async()=>{
 const f=fixture(),scope=await f.authorize();
 await assert.rejects(f.authorize('teacher-a'),{status:403});
 await assert.rejects(f.authorize('owner-a','b'),{status:403});
 await assert.rejects(f.save(scope,null,fields,{staffId:'EMP-2026-0002'}),{status:409});
 const account=f.map.get(root+'/users/'+userId);
 f.map.set(root+'/users/'+userId,{...account,removed:true});
 await assert.rejects(f.save(scope,null),{status:409});
 f.map.set(root+'/users/'+userId,account);
 f.map.set(root+'/staff/'+staffId,{active:false,roleType:'teacher',email:account.email});
 await assert.rejects(f.save(scope,null),{status:409});
 f.map.set(root+'/staff/'+staffId,{active:true,roleType:'teacher',email:account.email});
 f.map.set(root+'/members/owner-a',{role:'owner',active:false});
 await assert.rejects(f.save(scope,null),{status:403});
 assert.equal(f.writes.length,0);
});
test('contract identity mismatch is rejected and suspended teachers retain owner-managed terms',async()=>{
 const f=fixture(),scope=await f.authorize();
 f.map.set(path,{staffId:'EMP-2026-0002',details:'Other employee'});
 await assert.rejects(f.read(scope),{status:409});
 f.map.delete(path);
 f.map.set(root+'/users/'+userId,{...f.map.get(root+'/users/'+userId),active:false});
 f.map.set(root+'/members/'+userId,{role:'teacher',active:false});
 assert.equal((await f.save(scope,null)).contract.details,fields.details);
});
