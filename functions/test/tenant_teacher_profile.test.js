'use strict';
const {test}=require('node:test');
const assert=require('node:assert/strict');
const {authorizeTeacherProfile}=require('../tenant_authorization');
const {teacherProfileAction}=require('../tenant_teacher_profile');
const {teacherDocumentsAction}=require('../tenant_teacher_documents');
const {registryId}=require('../tenant_files');
function fixture(){
 const uid='teacher-a',staffId='EMP-2026-0001',email='teacher@example.test';
 const root='schools/a',profile=root+'/users/'+uid,staff=root+'/staff/'+staffId,contract=root+'/staff_contracts/'+staffId;
 const data=new Map([
  [root,{status:'active'}],['school_links/'+uid,{schoolId:'a'}],[root+'/members/'+uid,{role:'teacher',active:true}],
  [profile,{role:'teacher',active:true,email,staffId,permissions:{teacher_profile:true}}],
  [staff,{active:true,roleType:'teacher',email,fullName:'Example Teacher',staffNo:staffId,designation:'Teacher',joinDate:'2025-01-01',phone:'123',qualification:'MSc',subjectSpecialization:'Science',privateNotes:'private',emergencyContactPhone:'secret'}],
  [contract,{staffId,type:'Permanent',startDate:'2025-01-01',endDate:'',details:'Agreed terms',signaturePath:'private.pdf',salaryMinor:500}],
  [root+'/staff/EMP-2026-0002',{fullName:'Other teacher'}],
  ['schools/b/staff/'+staffId,{fullName:'Other school'}],
  ['staff/'+staffId,{fullName:'Legacy root'}]
 ]);
 const reads=[];
 const ref=path=>({path,collection:n=>ref(path+'/'+n),doc:n=>ref(path+'/'+n)});
 const db={collection:n=>ref(n),runTransaction:async fn=>fn({get:async r=>{reads.push(r.path);return {data:()=>data.get(r.path)};}})};
 const authorize=(overrides={})=>authorizeTeacherProfile({auth:{verifyIdToken:async()=>({uid,email,email_verified:true,...overrides})},db,token:'token',schoolId:'a'});
 return {uid,staffId,root,profile,staff,contract,data,reads,authorize};
}
test('teacher reads only their own allowlisted personal and contract fields',async()=>{
 const f=fixture(),scope=await f.authorize();
 const result=await teacherProfileAction(scope,{action:'teacherProfileRead'});
 assert.deepEqual(result.profile,{fullName:'Example Teacher',staffNo:f.staffId,designation:'Teacher',joinDate:'2025-01-01',email:'teacher@example.test',phone:'123',qualification:'MSc',subjectSpecialization:'Science'});
 assert.deepEqual(result.contract,{type:'Permanent',startDate:'2025-01-01',endDate:'',details:'Agreed terms'});
 for(const key of ['staffId','uid','employeeId','userId'])await assert.rejects(teacherProfileAction(scope,{action:'teacherProfileRead',[key]:'someone-else'}),{status:400});
 await assert.rejects(teacherProfileAction(scope,{action:'teacherProfileWrite'}),{status:403});
 assert(f.reads.every(p=>p.startsWith(f.root)||p==='school_links/'+f.uid));
 assert(!f.reads.includes(f.root+'/staff/EMP-2026-0002'));
});
test('profile permission and school membership are rechecked on every transaction',async()=>{
 const f=fixture(),scope=await f.authorize(),p=f.data.get(f.profile);
 f.data.set(f.profile,{...p,permissions:{teacher_classwork:true}});
 await assert.rejects(teacherProfileAction(scope,{action:'teacherProfileRead'}),{status:403});
 await assert.rejects(f.authorize(),{status:403});
 f.data.set(f.profile,p);
 f.data.set('school_links/'+f.uid,{schoolId:'b'});
 await assert.rejects(teacherProfileAction(scope,{action:'teacherProfileRead'}),{status:403});
 f.data.set('school_links/'+f.uid,{schoolId:'a'});
 f.data.set(f.root,{status:'suspended'});
 await assert.rejects(teacherProfileAction(scope,{action:'teacherProfileRead'}),{status:403});
 f.data.set(f.root,{status:'active'});
 f.data.set(f.staff,{...f.data.get(f.staff),active:false});
 await assert.rejects(teacherProfileAction(scope,{action:'teacherProfileRead'}),{status:403});
 await assert.rejects(f.authorize({email_verified:false}),{status:403});
});
test('missing contracts return empty details; mismatched contract identity fails closed',async()=>{
 const f=fixture(),scope=await f.authorize();
 f.data.delete(f.contract);
 assert.deepEqual((await teacherProfileAction(scope,{action:'teacherProfileRead'})).contract,{});
 f.data.set(f.contract,{staffId:'EMP-2026-0002',details:'Other employee'});
 await assert.rejects(teacherProfileAction(scope,{action:'teacherProfileRead'}),{status:409});
});

const v='00000000-0000-4000-8000-000000000001';
function documentsFixture(){
 const f=fixture();
 f.data.set(f.root,{status:'active',name:'School A',phone:'123',ownerUid:'private'});
 const path=f.root+'/staff-contracts/'+f.staffId+'/'+v,logo=f.root+'/branding/logo/'+v;
 for(const [kind,assetId,p,contentType,bytes] of [['contract',f.staffId,path,'application/pdf',200],['logo','school',logo,'image/png',100]]){
  const record={kind,assetId,path:p,contentType,bytes};
  f.data.set(f.root+'/private_assets/'+kind+'_'+assetId,record);
  f.data.set(f.root+'/file_registry/'+registryId(p),record);
 }
 return {f,path,logo};
}
test('teacher employment metadata is self-only and exposes public branding and versions, not paths',async()=>{
 const {f}=documentsFixture(),scope=await f.authorize();
 const r=await teacherDocumentsAction(scope,{});
 assert.deepEqual(r,{staffId:f.staffId,name:'Example Teacher',designation:'Teacher',branding:{name:'School A',phone:'123'},contractVersion:v,logoVersion:v});
 assert(!JSON.stringify(r).includes('private'));
 await assert.rejects(teacherDocumentsAction(scope,{staffId:'EMP-2026-0002'}),{status:400});
});
test('contract and logo require the current pointer and verified permission, with no arbitrary path',async()=>{
 const {f,path,logo}=documentsFixture(),scope=await f.authorize();
 assert.equal((await teacherDocumentsAction(scope,{version:v},'contract')).path,path);
 assert.equal((await teacherDocumentsAction(scope,{version:v},'logo')).path,logo);
 await assert.rejects(teacherDocumentsAction(scope,{version:v,path:'schools/b/secret'},'contract'),{status:400});
 await assert.rejects(teacherDocumentsAction(scope,{version:'00000000-0000-4000-8000-000000000002'},'contract'),{status:404});
 f.data.get(f.profile).permissions.teacher_profile=false;
 await assert.rejects(teacherDocumentsAction(scope,{version:v},'contract'),{status:403});
});
test('unregistered, foreign and missing assets cannot be downloaded',async()=>{
 const {f,path}=documentsFixture(),scope=await f.authorize(),pointer=f.root+'/private_assets/contract_'+f.staffId;
 f.data.delete(f.root+'/file_registry/'+registryId(path));
 await assert.rejects(teacherDocumentsAction(scope,{version:v},'contract'),{status:409});
 f.data.set(pointer,{...f.data.get(pointer),path:path.replace('schools/a/','schools/b/')});
 await assert.rejects(teacherDocumentsAction(scope,{version:v},'contract'),{status:409});
 f.data.delete(pointer);
 assert.equal((await teacherDocumentsAction(scope,{})).contractVersion,'');
 await assert.rejects(teacherDocumentsAction(scope,{version:v},'contract'),{status:404});
});
test('teacher contract worker checks authorization before R2 and ignores injected targets',async t=>{
 const worker=(await import('../../cloudflare-tenant-files/worker.mjs')).default;
 const assetId='EMP-2026-0001',path='schools/a/staff-contracts/'+assetId+'/'+v;
 let allowed=false,foreign=false,reads=0;
 t.mock.method(globalThis,'fetch',async(url,init)=>{
  assert.match(url,/tenantFileAuthorization$/);
  assert.deepEqual(JSON.parse(init.body),{action:'teacherOwnContract',schoolId:'a',version:v});
  return allowed?Response.json({assetId,path:foreign?path.replace('schools/a/','schools/b/'):path,version:v,bytes:200,contentType:'application/pdf'}):Response.json({error:'Denied'},{status:403});
 });
 const env={FILES:{get:async p=>{assert.equal(p,path);reads++;return {size:200,body:new Uint8Array(200)};}}};
 const request=()=>new Request('https://example.test/v1/teacher-documents/contract?schoolId=a&version='+v+'&staffId=EMP-2026-9999',{headers:{Authorization:'Bearer token'}});
 assert.equal((await worker.fetch(request(),env)).status,403);assert.equal(reads,0);
 allowed=true;foreign=true;assert.equal((await worker.fetch(request(),env)).status,409);assert.equal(reads,0);
 foreign=false;const result=await worker.fetch(request(),env);assert.equal(result.status,200);assert.equal(result.headers.get('Cache-Control'),'private, no-store');assert.equal(reads,1);
});
