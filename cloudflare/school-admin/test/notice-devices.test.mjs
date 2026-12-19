import test from 'node:test';
import assert from 'node:assert/strict';
import {registerParentNoticeDevice,registerSchoolNoticeDevice,noticeRegistrationCurrent} from '../src/notice-devices.js';
const token='valid-device-token:0123456789';
function mock(user,old=null){
  let writes=[];
  const db={transaction:async fn=>{const r=await fn('tx');writes=r.writes;return r.result;},get:async p=>p.startsWith('users/')?{data:user}:old,
    write:(path,data,version,mask,stamp)=>({path,data,version,mask,stamp})};
  return {db,get writes(){return writes;}};
}
test('only active parents with messages disabled may register through notice-only endpoint',async()=>{
  for(const user of [{role:'teacher',active:true},{role:'parent',active:false},{role:'parent',active:true,removed:true}]){
    const {db}=mock(user);
    await assert.rejects(registerParentNoticeDevice(db,'p',{token}),e=>e.status===403);
  }
  await assert.rejects(registerParentNoticeDevice(mock({role:'parent',active:true}).db,'p',{token}),e=>e.status===409);
  await assert.rejects(registerParentNoticeDevice(mock({role:'parent',active:true}).db,'p',{token:'../users/other'}),e=>e.status===400);
});
test('registration is bound to verified uid, not a caller-selected recipient or privilege',async()=>{
  const m=mock({role:'parent',active:true,permissions:{messages:false}},{version:'old-version'});
  const result=await registerParentNoticeDevice(m.db,'parent-a',{token,uid:'other',callFullscreen:true,role:'owner'});
  assert.deepEqual(result,{registered:true});
  assert.equal(m.writes[0].path,'push_devices/'+token);
  assert.deepEqual(m.writes[0].data,{uid:'parent-a',callChannel:'school_calls',callFullscreen:false,notificationVersion:1});
  assert.equal(m.writes[0].version,'old-version');
  assert.deepEqual(m.writes[0].stamp,['updatedAt']);
});

test('recent identical notice registration does not write again',async()=>{
  const old={version:'v',data:{uid:'p',callChannel:'school_calls',callFullscreen:false,notificationVersion:1,updatedAt:new Date().toISOString()}};
  const u={role:'parent',active:true,permissions:{messages:false}};
  for(const register of [registerParentNoticeDevice,registerSchoolNoticeDevice]){
    const m=mock(u,old);
    assert.deepEqual(await register(m.db,'p',{token}),{registered:true});
    assert.equal(m.writes.length,0);
  }
  assert.equal(noticeRegistrationCurrent(old,'different'),false);
  assert.equal(noticeRegistrationCurrent(old,'p',Date.now()+13*3600000),false);
  assert.equal(noticeRegistrationCurrent(old,'p',Date.parse(old.data.updatedAt)-1),false);
});
