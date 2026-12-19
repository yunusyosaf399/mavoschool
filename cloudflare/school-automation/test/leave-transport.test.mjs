import test from 'node:test';
import assert from 'node:assert/strict';
import {generateKeyPairSync,verify} from 'node:crypto';
import worker,{runLeaveEvents} from '../src/index.js';

test('private wake rejects public and non-POST requests',async()=>{
 assert.equal((await worker.fetch(new Request('https://public.example/leave-wake',{method:'POST'}),{})).status,404);
 assert.equal((await worker.fetch(new Request('https://school-automation.internal/leave-wake'),{})).status,404);
});
test('real signed OAuth request drains leave outbox and retries only failed device',async()=>{
 const {privateKey,publicKey}=generateKeyPairSync('rsa',{modulusLength:2048});
 const project='demo-leave-transport';
 const root='projects/'+project+'/databases/(default)/documents';
 const env={FIREBASE_PROJECT_ID:project,FCM_SERVICE_ACCOUNT:JSON.stringify({
  project_id:project,client_email:'test-only@example.invalid',private_key:privateKey.export({type:'pkcs8',format:'pem'})
 })};
 const path='school_leave_events/evt_decision';
 const encode=x=>typeof x==='boolean'?{booleanValue:x}:typeof x==='number'?{integerValue:String(x)}:
  Array.isArray(x)?{arrayValue:{values:x.map(encode)}}:{stringValue:x};
 const fields=d=>Object.fromEntries(Object.entries(d).map(([k,v])=>[k,encode(v)]));
 let version=0;
 const row=(p,d)=>({name:root+'/'+p,fields:fields(d),updateTime:new Date(1760000000000+version++).toISOString()});
 const docs=new Map([[path,row(path,{requestId:'req',kind:'decision',parentUid:'parent',studentId:'child',fromDate:'2026-12-07',toDate:'2026-12-07',decision:'approved',status:'pending',leaseUntil:'',cursor:'',notified:0,pushFailures:0})],
 ['users/parent',row('users/parent',{role:'parent',active:true,linkedStudentIds:['child']})],
 ['push_devices/device-a',row('push_devices/device-a',{uid:'parent'})],
 ['push_devices/device-b',row('push_devices/device-b',{uid:'parent'})]]);
 const pushes=[];let oauth=0,notices=0;
 const fetcher=async(url,options)=>{
  if(url==='https://oauth2.googleapis.com/token'){
   oauth++;
   const assertion=options.body.get('assertion'),[h,p,s]=assertion.split('.');
   const payload=JSON.parse(Buffer.from(p,'base64url'));
   assert.equal(payload.iss,'test-only@example.invalid');
   assert.match(payload.scope,/firebase.messaging/);
   assert.ok(verify('RSA-SHA256',Buffer.from(h+'.'+p),publicKey,Buffer.from(s,'base64url')));
   return Response.json({access_token:'test-access-token',expires_in:3600});
  }
  assert.equal(options.headers.Authorization,'Bearer test-access-token');
  if(url.startsWith('https://fcm.googleapis.com/')){
   const {message}=JSON.parse(options.body);pushes.push(message);
   assert.equal(message.android.priority,'HIGH');
   assert.equal(message.data.title,'Leave request approved');
   assert.equal(message.data.recipientUid,'parent');
   assert.match(message.data.noticeId,/^[a-f0-9]{64}$/);
   if(message.token==='device-b'&&pushes.filter(x=>x.token==='device-b').length===1)
    return Response.json({error:{status:'UNAVAILABLE'}},{status:503});
   return Response.json({name:'fake-fcm-accepted'});
  }
  const base='https://firestore.googleapis.com/v1/'+root;
  assert.ok(url.startsWith(base));
  const suffix=url.slice(base.length);
  if(suffix===':runQuery'){
   const q=JSON.parse(options.body).structuredQuery,collection=q.from[0].collectionId;
   const field=q.where.fieldFilter.field.fieldPath,value=q.where.fieldFilter.value.stringValue;
   return Response.json([...docs.entries()].filter(([p,d])=>p.startsWith(collection+'/')&&d.fields[field]?.stringValue===value)
    .slice(0,q.limit).map(([,document])=>({document})));
  }
  if(suffix===':commit'){
   const w=JSON.parse(options.body).writes[0],p=w.update.name.slice(root.length+1);
   assert.equal(w.currentDocument.updateTime,docs.get(p).updateTime);
   const updateTime=new Date(1760000000000+version++).toISOString();
   docs.set(p,{...w.update,updateTime});
   return Response.json({writeResults:[{updateTime}]});
  }
  if(suffix===':batchWrite'){
   const w=JSON.parse(options.body).writes[0],p=w.update.name.slice(root.length+1);
   if(docs.has(p))return Response.json({status:[{code:6}]});
   notices++;docs.set(p,w.update);return Response.json({status:[{}]});
  }
  const found=docs.get(suffix.slice(1));return found?Response.json(found):new Response(null,{status:404});
 };
 assert.equal(await runLeaveEvents(env,Date.now(),fetcher),true);
 assert.equal(docs.get(path).fields.status.stringValue,'pending');
 assert.equal(docs.get(path).fields.deliveryAttempts.integerValue,'1');
 assert.equal(await runLeaveEvents(env,Date.parse(docs.get(path).fields.nextAttemptAt.stringValue)+1,fetcher),true);
 assert.equal(docs.get(path).fields.status.stringValue,'done');
 assert.equal(docs.get(path).fields.pushFailures.integerValue,'0');
 assert.equal(notices,1);assert.equal(oauth,1);
 assert.deepEqual(pushes.map(x=>x.token),['device-a','device-b','device-b']);
 assert.equal(new Set(pushes.map(x=>x.data.noticeId)).size,1);
});
