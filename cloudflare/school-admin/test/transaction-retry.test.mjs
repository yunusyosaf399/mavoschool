import test from 'node:test';
import assert from 'node:assert/strict';
import {createFirestoreRestDatabase} from '../src/index.js';

const json=(data,status=200)=>Response.json(data,{status});
function fixture(commit){
  let begins=0,commits=0,rollbacks=0;
  const db=createFirestoreRestDatabase({auth:'test',prefix:'projects/demo-test/databases/(default)/documents/',base:'http://127.0.0.1:8080/v1/test',transport:async url=>{
    if(url.endsWith(':beginTransaction'))return json({transaction:'tx'+(++begins)});
    if(url.endsWith(':rollback')){rollbacks++;return json({});}
    if(url.endsWith(':commit'))return commit(++commits);
    throw Error('Unexpected request');
  }});
  return {db,stats:()=>({begins,commits,rollbacks})};
}
test('explicit Firestore ABORTED retries entire transaction and returns committed version',async()=>{
  const f=fixture(n=>n===1?json({error:{status:'ABORTED'}},409):json({writeResults:[{transformResults:[{timestampValue:'2026-12-06T10:00:00.123456Z'}]}]}));
  const attempts=[];
  const result=await f.db.transaction(async tx=>{
    attempts.push(tx);return {writes:[{}],result:{id:'saved'},returnTimestampAt:0};
  },{retryAborted:true});
  assert.deepEqual(attempts,['tx1','tx2']);
  assert.deepEqual(result,{id:'saved',updatedAt:'2026-12-06T10:00:00.123456Z'});
  assert.deepEqual(f.stats(),{begins:2,commits:2,rollbacks:1});
});
test('unknown commit outcome is never automatically replayed',async()=>{
  const f=fixture(()=>{throw Error('Network disconnected after send');});
  await assert.rejects(f.db.transaction(async()=>({writes:[{}],result:{}}),{retryAborted:true}),/Network disconnected/);
  assert.deepEqual(f.stats(),{begins:1,commits:1,rollbacks:1});
});
test('explicit abort retries are capped and disabled by default',async()=>{
  const f=fixture(()=>json({error:{status:'ABORTED'}},409));
  await assert.rejects(f.db.transaction(async()=>({writes:[{}],result:{}}),{retryAborted:true}),/Concurrent/);
  assert.equal(f.stats().commits,3);
  const g=fixture(()=>json({error:{status:'ABORTED'}},409));
  await assert.rejects(g.db.transaction(async()=>({writes:[{}],result:{}})),/Concurrent/);
  assert.equal(g.stats().commits,1);
});
test('business conflicts and ordinary failed preconditions are not retried',async()=>{
  const f=fixture(()=>json({error:{status:'FAILED_PRECONDITION'}},412));
  await assert.rejects(f.db.transaction(async()=>({writes:[{}],result:{}}),{retryAborted:true}));
  assert.equal(f.stats().commits,1);
  const g=fixture(()=>{throw Error('Must not commit');});
  await assert.rejects(g.db.transaction(async()=>{throw Error('Stale record');},{retryAborted:true}),/Stale record/);
  assert.equal(g.stats().commits,0);
  assert.equal(g.stats().begins,1);
});

test('staff report transport uses fixed date order, inclusive bounds and exclusive resume cursor',async()=>{
 const prefix='projects/demo-test/databases/(default)/documents/';
 const calls=[];
 const dates=Array.from({length:32},(_,i)=>new Date(Date.UTC(2026,0,i+1)).toISOString().slice(0,10));
 const db=createFirestoreRestDatabase({auth:'test',prefix,base:'http://127.0.0.1:8080/v1/test',transport:async(url,options)=>{
   assert.ok(url.endsWith(':runQuery'));
   const q=JSON.parse(options.body).structuredQuery;calls.push(q);
   const from=q.startAt.values[0].referenceValue.split('/').pop(),to=q.endAt.values[0].referenceValue.split('/').pop();
   return json(dates.filter(d=>(q.startAt.before?d>=from:d>from)&&d<=to).slice(0,q.limit).map(date=>({document:{name:prefix+'staff_attendance_days/'+date,fields:{date:{stringValue:date}}}})));
 }});
 const first=await db.staffAttendancePage('2026-01-01','2026-02-01');
 assert.equal(first.rows.length,31);assert.equal(first.cursor,'2026-01-31');
 const second=await db.staffAttendancePage('2026-01-01','2026-02-01',first.cursor);
 assert.equal(second.rows.length,1);assert.equal(second.rows[0].data.date,'2026-02-01');assert.equal(second.cursor,'');
 assert.deepEqual(calls[0].from,[{collectionId:'staff_attendance_days'}]);assert.equal(calls[0].orderBy[0].field.fieldPath,'__name__');
 assert.equal(calls[0].startAt.before,true);assert.equal(calls[1].startAt.before,false);assert.equal(calls[0].endAt.before,false);
});
