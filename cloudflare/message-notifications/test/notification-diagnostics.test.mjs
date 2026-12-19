import test from 'node:test';
import assert from 'node:assert/strict';
import worker,{diagnosticPush,diagnosticFcmError} from '../src/index.js';

const trace='0123456789abcdef01234567';
test('system diagnostic is generic and Android-rendered; data diagnostics exercise the handler',()=>{
  const token='example_token_only',uid='example_uid';
  const system=diagnosticPush(token,uid,trace,'system').message;
  assert.equal(system.data.type,'school_diagnostic');
  assert.equal(system.data.recipientUid,uid);
  assert.equal(system.data.trace,trace);
  assert.equal(system.android.notification.channel_id,'school_messages_v3');
  assert.ok(system.notification.body.includes(trace));
  for(const mode of ['message','call','routine']){
    const data=diagnosticPush(token,uid,trace,mode).message;
    assert.equal(data.notification,undefined);
    assert.equal(data.android.notification,undefined);
    assert.equal(data.android.priority,mode==='routine'?'NORMAL':'HIGH');
    assert.equal(data.data.mode,mode);
    assert.equal(data.android.ttl,'120s');
  }
});
test('FCM error sanitizer returns status codes only',()=>{
  assert.equal(diagnosticFcmError({error:{status:'NOT_FOUND',details:[{errorCode:'UNREGISTERED'}],message:'secret'}}),'UNREGISTERED');
  assert.equal(diagnosticFcmError({error:{status:'PERMISSION_DENIED'}}),'PERMISSION_DENIED');
  assert.equal(diagnosticFcmError({error:{status:'private token value'}}),'UNKNOWN');
});
test('diagnostic rejects malformed input before contacting any provider',async()=>{
  const req=new Request('https://example.test/v1/notification-diagnostics',{method:'POST',body:JSON.stringify({uid:'u',deviceToken:'bad',trace,mode:'system'})});
  const response=await worker.fetch(req,{}, {});
  assert.equal(response.status,400);
  assert.deepEqual(await response.json(),{stage:'request',code:'INVALID'});
});
test('diagnostic rejects missing authentication without sending a push',async()=>{
  const req=new Request('https://example.test/v1/notification-diagnostics',{method:'POST',body:JSON.stringify({uid:'u',deviceToken:'a'.repeat(30),trace,mode:'system'})});
  const response=await worker.fetch(req,{}, {});
  assert.equal(response.status,403);
  assert.deepEqual(await response.json(),{trace,stage:'account',code:'FORBIDDEN'});
});
