'use strict';
const {test}=require('node:test');
const assert=require('node:assert/strict');
const {fileAction,changeAttachment,registryId}=require('../tenant_files');
function fixture(){
 const id='ST-2026-0001',staff='EMP-2026-0001',root='schools/a/',records=new Map(),writes=[];
 const ref=path=>({path,collection:n=>ref(path+'/'+n),doc:n=>ref(path+'/'+n)});
 const tx={get:async r=>({exists:records.has(r.path),data:()=>records.get(r.path)}),create:(r,d)=>{assert(!records.has(r.path));writes.push(r.path);records.set(r.path,d);},set:(r,d)=>{writes.push(r.path);records.set(r.path,d);},update:(r,d)=>{writes.push(r.path);records.set(r.path,{...records.get(r.path),...d});},delete:r=>{writes.push(r.path);records.delete(r.path);}};
 const scope={schoolId:'a',uid:'owner-a',runTransaction:async fn=>fn(tx,ref('schools/a'))};
 records.set(root+'students/'+id,{status:'admitted',fullName:'Student',photoPath:'',attachments:{}});
 records.set(root+'staff/'+staff,{active:true});
 return {id,staff,root,records,writes,scope};
}
const uuid='00000000-0000-4000-8000-000000000001';
test('attachment changes require registered school and student file and preserve all other details',async()=>{
 const f=fixture(),path=f.root+'student-documents/'+f.id+'/medical_report/'+uuid;
 const input={id:f.id,key:'medical_report',expectedPath:'',replacement:{path,kind:'medical_report',name:'Medical.pdf',bytes:999}};
 await assert.rejects(changeAttachment(f.scope,input),{status:403});
 f.records.set(f.root+'file_registry/'+registryId(path),{path,studentId:f.id,kind:'medical_report',contentType:'application/pdf',bytes:100});
 await changeAttachment(f.scope,input);
 const d=f.records.get(f.root+'students/'+f.id);
 assert.equal(d.fullName,'Student');assert.equal(d.attachments.medical_report.bytes,100);
 assert.deepEqual(f.records.get(f.root+'parent_documents/'+f.id).attachments,d.attachments);
 await assert.rejects(changeAttachment(f.scope,input),{status:409});
 await changeAttachment(f.scope,{...input,expectedPath:path,replacement:null});
 assert.deepEqual(f.records.get(f.root+'students/'+f.id).attachments,{});
 assert(f.records.has(f.root+'file_registry/'+registryId(path)));
});
test('contract register requires worker secret and same school staff; stale replacement cannot overwrite',async()=>{
 const f=fixture(),path=f.root+'staff-contracts/'+f.staff+'/'+uuid;
 const input={action:'assetRegister',kind:'contract',assetId:f.staff,path,contentType:'application/pdf',bytes:100,expectedPath:''};
 await assert.rejects(fileAction(f.scope,input,'secret','wrong'),{status:403});
 await assert.rejects(fileAction(f.scope,{...input,path:path.replace('schools/a/','schools/b/')},'secret','secret'),{status:400});
 await fileAction(f.scope,input,'secret','secret');
 assert.equal((await fileAction(f.scope,{action:'assetRead',kind:'contract',assetId:f.staff})).path,path);
 await assert.rejects(fileAction(f.scope,input,'secret','secret'),{status:409});
 f.records.set('schools/b/staff/EMP-2026-0002',{active:true});
 await assert.rejects(fileAction(f.scope,{action:'assetRead',kind:'contract',assetId:'EMP-2026-0002'}),{status:404});
});
test('school logo registry rejects wrong MIME and cross-school path',async()=>{
 const f=fixture(),input={action:'assetRegister',kind:'logo',assetId:'school',path:f.root+'branding/logo/'+uuid,contentType:'image/png',bytes:100,expectedPath:''};
 await assert.rejects(fileAction(f.scope,{...input,contentType:'image/jpeg'},'secret','secret'),{status:400});
 await fileAction(f.scope,input,'secret','secret');
 assert.equal((await fileAction(f.scope,{action:'assetRead',kind:'logo',assetId:'school'})).path,input.path);
 assert(f.writes.every(p=>p.startsWith(f.root)));
});

test('authorization library preserves original slots, metadata and exact versions',async()=>{
 const f=fixture(),path=f.root+'authorization-images/signature/1/'+uuid;
 const input={action:'authorizationRegister',kind:'signature',slot:1,name:'Principal',role:'Principal',version:uuid,expectedVersion:'',path,bytes:100,contentType:'image/png'};
 await assert.rejects(fileAction(f.scope,input,'secret','wrong'),{status:403});
 await assert.rejects(fileAction(f.scope,{...input,slot:5},'secret','secret'),{status:400});
 await assert.rejects(fileAction(f.scope,{...input,path:path.replace('schools/a/','schools/b/')},'secret','secret'),{status:400});
 await fileAction(f.scope,input,'secret','secret');
 const list=await fileAction(f.scope,{action:'authorizationList'});
 assert.deepEqual(list.items,[{kind:'signature',slot:1,name:'Principal',role:'Principal',version:uuid}]);
 const read={action:'authorizationRead',kind:'signature',slot:1,version:uuid};
 assert.equal((await fileAction(f.scope,read)).path,path);
 await assert.rejects(fileAction(f.scope,{...read,version:'stale'}),{status:404});
 await assert.rejects(fileAction(f.scope,input,'secret','secret'),{status:409});
 await assert.rejects(fileAction(f.scope,{...read,action:'authorizationRemove',version:'stale'}),{status:409});
 await fileAction(f.scope,{...read,action:'authorizationRemove'});
 assert.deepEqual((await fileAction(f.scope,{action:'authorizationList'})).items,[]);
 await assert.rejects(fileAction(f.scope,read),{status:404});
 assert(f.records.has(f.root+'file_registry/'+registryId(path)));
 assert(f.writes.every(p=>p.startsWith(f.root)));
});
