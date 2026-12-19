import test from 'node:test';
import assert from 'node:assert/strict';
import {OWNER} from '../src/policy.js';
import {storageAction,notificationPath,notificationPageSpec,deletableNotices,metricPoint} from '../src/storage.js';
test('storage operations reject non-owners before accessing providers',async()=>{
  for(const action of ['storageMetrics','storageBucketPage','notificationCleanupStart','notificationCleanupPage'])
    await assert.rejects(storageAction(null,'teacher',{action},null,null),e=>e.status===403);
});
test('only exact notification paths and existing timestamps may be deleted',()=>{
  const at='2026-12-01T00:00:00Z',cutoff=Date.parse(at);
  const row=path=>({path,version:at,data:{createdAt:at}});
  assert.equal(notificationPath('message_alerts','message_alerts/a'),true);
  assert.equal(notificationPath('academic_notices','academic_inboxes/u/academic_notices/a'),true);
  const rows=[row('automation_inboxes/u/notices/a'),row('portal_threads/u/messages/a'),row('unrelated/u/notices/a'),
    {...row('automation_inboxes/u/notices/b'),data:{createdAt:'2026-12-02T00:00:00Z'}},
    {...row('automation_inboxes/u/notices/c'),data:{}}];
  assert.deepEqual(deletableNotices(rows,'notices',cutoff).map(x=>x.path),['automation_inboxes/u/notices/a']);
});
test('cleanup requires explicit confirmation and fixed collection names',async()=>{
  await assert.rejects(storageAction(null,OWNER,{action:'notificationCleanupStart'},null,null),e=>e.status===400);
  assert.throws(()=>notificationPageSpec('students','',''),e=>e.status===400);
  assert.equal(notificationPageSpec('notices','automation_inboxes/u/notices/a','prefix/').startAt.before,false);
  const start=await storageAction(null,OWNER,{action:'notificationCleanupStart',confirm:'DELETE NOTIFICATIONS'},null,null);
  const calls=[];
  const db={notificationPage:async()=>[{path:'message_alerts/a',version:start.cutoff,data:{createdAt:start.cutoff}}],
    deleteNotifications:async rows=>calls.push(...rows)};
  const result=await storageAction(db,OWNER,{action:'notificationCleanupPage',confirm:'DELETE NOTIFICATIONS',group:'message_alerts',cutoff:start.cutoff},null,null);
  assert.equal(result.deleted,1);assert.equal(calls.length,1);
});
test('R2 adds object bytes without reading bodies and preserves cursor',async()=>{
  const result=await storageAction(null,OWNER,{action:'storageBucketPage'},{
    STUDENT_FILES:{list:async()=>({objects:[{size:12},{size:34}],truncated:true,cursor:'next'})}},null);
  assert.equal(result.bytes,46);assert.equal(result.objects,2);assert.equal(result.cursor,'next');
});
test('monitoring picks latest valid measurement, not a sum of samples',()=>{
  assert.deepEqual(metricPoint([{points:[
    {value:{int64Value:'99'},interval:{endTime:'2026-12-01T00:00:00Z'}},
    {value:{int64Value:'42'},interval:{endTime:'2026-12-02T00:00:00Z'}}]}]),{bytes:42,measuredAt:'2026-12-02T00:00:00Z'});
  assert.equal(metricPoint([]),null);
});
