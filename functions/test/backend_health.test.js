const test=require('node:test');
const assert=require('node:assert/strict');
const {status,summarize}=require('../check_backend_health');
test('health does not interpret missing, future or disabled timestamps as fresh',()=>{
 const now=Date.parse('2026-12-12T10:00:00Z');
 assert.equal(status(null,now,35).state,'unavailable');
 assert.equal(status('2026-12-12T11:00:00Z',now,35).state,'unavailable');
 assert.equal(status('2026-12-12T09:00:00Z',now,35).state,'stale');
 assert.equal(status('2026-12-12T09:55:00Z',now,35).state,'fresh');
 assert.equal(status(null,now,35,false).state,'disabled');
 const r=summarize({}, {enabled:false}, {}, null, now);
 assert.equal(r.financeScheduler.state,'unavailable');
 assert.equal(r.dailyAutomation.state,'disabled');
 assert.equal(r.feeCursor.state,'unavailable');
});
