import test from 'node:test';
import assert from 'node:assert/strict';
import {wakeLeaveDelivery} from '../src/index.js';

test('leave wake uses fixed private service route and does not block committed request',async()=>{
 let work,called=0;
 wakeLeaveDelivery({SCHOOL_AUTOMATION:{fetch:async(url,options)=>{
  called++;assert.equal(url,'https://school-automation.internal/leave-wake');
  assert.equal(options.method,'POST');assert.equal(options.body,undefined);
  return new Response(null,{status:204});
 }}},{waitUntil:p=>{work=p;}});
 assert.equal(called,0);
 await work;assert.equal(called,1);
});
test('failed or unavailable wake never fails committed leave operation',async()=>{
 let work;
 wakeLeaveDelivery({SCHOOL_AUTOMATION:{fetch:async()=>{throw Error('offline');}}},{waitUntil:p=>{work=p;}});
 await work;
 assert.doesNotThrow(()=>wakeLeaveDelivery({},{}));
});
