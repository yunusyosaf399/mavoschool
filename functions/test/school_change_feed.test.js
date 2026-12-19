'use strict';
const {test}=require('node:test');
const assert=require('node:assert/strict');
const {SHARDS,MAX_EVENTS,project,bucket,planDirectory,publishDirectory,mutateDirectoryRecord}=require('../school_change_feed');

const first=[{id:'a',fullName:'Alice',active:true},{id:'b',fullName:'Bob',active:true}];
const bootstrap=()=>planDirectory('students',null,[],first,()=> 'g1');

test('initial publication is disabled, bounded and private',()=>{
 const result=bootstrap();
 assert.equal(result.head.enabled,false);
 assert.equal(result.head.rowCount,2);
 assert.equal(result.head.floor,result.head.revision);
 assert.equal(result.shards.length,SHARDS);
 assert.equal(result.events.length,0);
 assert.deepEqual(project('students','a',{fullName:'Alice',guardianPhone:'secret',details:{address:'secret'},active:true}),first[0]);
 assert.equal(result.shards[bucket('a')].rows.find(r=>r.id==='a').fullName,'Alice');
});
test('changes produce contiguous revisions, explicit deletes and safe projections',()=>{
 const start=bootstrap();
 const next=[{id:'a',fullName:'Alicia',active:true},{id:'c',fullName:'Charlie',active:true}];
 const result=planDirectory('students',start.head,first,next);
 assert.equal(result.head.generation,'g1');
 assert.equal(result.head.revision,start.head.revision+3);
 assert.deepEqual(result.events.map(e=>e.revision),[2,3,4]);
 assert.deepEqual(result.events[0],{recordId:'b',operation:'delete',generation:'g1',revision:2});
 assert.deepEqual(result.events[1].row,{fullName:'Alicia',active:true});
 assert.equal(result.head.rowCount,2);
});
test('unchanged records produce no writes',()=>{
 const result=planDirectory('students',bootstrap().head,first,[...first].reverse());
 assert.equal(result.changed,false);
 assert.equal(result.shards.length,0);
 assert.equal(result.events.length,0);
});
test('large batch rotates generation instead of publishing a partial journal',()=>{
 const next=Array.from({length:MAX_EVENTS+1},(_,i)=>({id:'new'+i,fullName:'Example'}));
 const result=planDirectory('students',bootstrap().head,first,next,()=> 'g2');
 assert.equal(result.reset,true);
 assert.equal(result.head.generation,'g2');
 assert.equal(result.head.floor,result.head.revision);
 assert.equal(result.events.length,0);
 assert.equal(result.shards.length,SHARDS);
});
test('invalid sources and incompatible active feeds fail closed',()=>{
 assert.throws(()=>planDirectory('students',{...bootstrap().head,enabled:true},first,first),/active feed/);
 assert.throws(()=>planDirectory('students',bootstrap().head,first.slice(1),first),/Incomplete/);
 assert.throws(()=>planDirectory('students',null,[],[first[0],first[0]]),/Invalid/);
 assert.throws(()=>planDirectory('students',null,[],[{...first[0],guardianPhone:'private'}]),/Invalid/);
 assert.throws(()=>project('classes','bad/path',{}),/Invalid/);
 assert.throws(()=>project('staff','x',{fullName:'x'.repeat(9000)}),/size/);
});

function fakeDb(rows,previous=null,shards=null) {
 const writes=[];
 const doc=(path)=>({path,collection:c=>collection(path+'/'+c)});
 const collection=(path)=>({path,doc:id=>doc(path+'/'+id),limit:n=>({path,n})});
 const db={collection,runTransaction:async fn=>fn({
  get:async ref=>ref.path==='students'
   ?{docs:rows.map(({id,...data})=>({id,data:()=>data}))}
   :{exists:!!previous,data:()=>previous},
  getAll:async(...refs)=>refs.map((_,i)=>({exists:!!shards,data:()=>shards?.[i]})),
  set:(ref,data)=>writes.push({type:'set',path:ref.path,data}),
  create:(ref,data)=>writes.push({type:'create',path:ref.path,data}),
 })};
 return {db,writes};
}
test('preview never writes; publication commits only feed documents',async()=>{
 const {db,writes}=fakeDb(first);
 const preview=await publishDirectory(db,'students');
 assert.equal(preview.published,false);
 assert.equal(writes.length,0);
 const result=await publishDirectory(db,'students',{publish:true});
 assert.equal(result.published,true);
 assert.equal(writes.length,SHARDS+1);
 assert.ok(writes.every(w=>w.path.startsWith('school_sync_feeds/students')));
 assert.equal(writes.at(-1).data.enabled,false);
});
test('oversized source and missing shards never stage any writes',async()=>{
 const oversized=fakeDb(Array.from({length:1001},(_,i)=>({id:String(i)})));
 await assert.rejects(publishDirectory(oversized.db,'students',{publish:true}),/row limit/);
 assert.equal(oversized.writes.length,0);
 const missing=fakeDb(first,bootstrap().head);
 await assert.rejects(publishDirectory(missing.db,'students',{publish:true}),/Missing/);
 assert.equal(missing.writes.length,0);
});

function mutationDb({active=true,dirty=false,source={fullName:'Alice',active:true},projection=first[0],headOverride={}}={}) {
 const index=bucket('a'), root='school_sync_feeds/students';
 const head={...bootstrap().head,enabled:active,mode:active?'atomic_v1':'staging_snapshot',dirty,...headOverride};
 const state=new Map([[root,head],[root+'/snapshot/'+index,{generation:'g1',index,rows:projection?[projection]:[]} ]]);
 if(source!==null)state.set('students/a',source);
 const writes=[];
 const doc=path=>({path,collection:c=>({doc:id=>doc(path+'/'+c+'/'+id)})});
 const db={collection:c=>({doc:id=>doc(c+'/'+id)}),runTransaction:async fn=>{
  const pending=[];
  const result=await fn({
   get:async ref=>{assert.equal(pending.length,0,'all reads precede writes');return {exists:state.has(ref.path),data:()=>structuredClone(state.get(ref.path))};},
   set:(ref,data)=>pending.push({path:ref.path,data}),
   create:(ref,data)=>{assert.ok(!state.has(ref.path));pending.push({path:ref.path,data});},
   delete:ref=>pending.push({path:ref.path,deleted:true}),
  });
  for(const w of pending){if(w.deleted)state.delete(w.path);else state.set(w.path,w.data);}
  writes.push(...pending);return result;
 }};
 return {db,state,writes,root,index};
}
test('atomic update changes source, shard, event and head together',async()=>{
 const m=mutationDb();
 await mutateDirectoryRecord(m.db,'students','a',old=>({...old,fullName:'Alicia',guardianPhone:'private'}));
 assert.equal(m.writes.length,4);
 assert.equal(m.state.get(m.root).revision,2);
 assert.equal(m.state.get(m.root).rowCount,2);
 assert.deepEqual(m.state.get(m.root+'/snapshot/'+m.index).rows,[{id:'a',fullName:'Alicia',active:true}]);
 assert.deepEqual(m.state.get(m.root+'/changes/0000000000000002').row,{fullName:'Alicia',active:true});
 assert.equal(m.state.get('students/a').guardianPhone,'private');
});
test('atomic deletion creates tombstone and decreases count',async()=>{
 const m=mutationDb();
 await mutateDirectoryRecord(m.db,'students','a',()=>null);
 assert.equal(m.state.has('students/a'),false);
 assert.equal(m.state.get(m.root).rowCount,1);
 assert.equal(m.state.get(m.root+'/changes/0000000000000002').operation,'delete');
 assert.deepEqual(m.state.get(m.root+'/snapshot/'+m.index).rows,[]);
});
test('atomic creation increments count and private-only edits avoid journal writes',async()=>{
 const m=mutationDb({source:null,projection:null,headOverride:{rowCount:1}});
 await mutateDirectoryRecord(m.db,'students','a',()=>({fullName:'New',active:true}));
 assert.equal(m.state.get(m.root).rowCount,2);
 const n=m.writes.length;
 await mutateDirectoryRecord(m.db,'students','a',old=>({...old,guardianPhone:'private'}));
 assert.equal(m.writes.length,n+1);
 assert.equal(m.state.get(m.root).revision,2);
 await mutateDirectoryRecord(m.db,'students','a',old=>old);
 assert.equal(m.writes.length,n+1);
});
test('divergent source or malformed head rejects all writes',async()=>{
 const m=mutationDb({projection:{id:'a',fullName:'Wrong'}});
 await assert.rejects(mutateDirectoryRecord(m.db,'students','a',old=>({...old,fullName:'New'})),/diverged/);
 assert.equal(m.writes.length,0);
 const bad=mutationDb({headOverride:{mode:'unknown'}});
 await assert.rejects(mutateDirectoryRecord(bad.db,'students','a',()=>null),/Unsupported/);
 assert.equal(bad.writes.length,0);
});
test('staging mutation marks feed dirty without enabling it',async()=>{
 const m=mutationDb({active:false});
 await mutateDirectoryRecord(m.db,'students','a',old=>({...old,fullName:'New'}));
 assert.equal(m.state.get(m.root).dirty,true);
 assert.equal(m.state.get(m.root).enabled,false);
 assert.equal(m.writes.length,2);
});

test('dirty active feed refuses mutation even when source matches',async()=>{
 const m=mutationDb({dirty:true});
 await assert.rejects(mutateDirectoryRecord(m.db,'students','a',old=>({...old,fullName:'New'})),/Unsupported/);
 assert.equal(m.writes.length,0);
});
test('verified unchanged staging snapshot clears dirty marker without journal events',()=>{
 const plan=planDirectory('students',{...bootstrap().head,dirty:true},first,first);
 assert.equal(plan.changed,true);
 assert.equal(plan.head.dirty,undefined);
 assert.equal(plan.events.length,0);
 assert.equal(plan.shards.length,0);
 assert.equal(plan.head.enabled,false);
});

test('restore rebuild rotates generation even when projected records match',()=>{
 const original=bootstrap();
 const plan=planDirectory('students',{...original.head,dirty:true,rebuildRequired:true},first,first,()=> 'restored');
 assert.equal(plan.reset,true);
 assert.equal(plan.head.generation,'restored');
 assert.equal(plan.head.revision,original.head.revision+1);
 assert.equal(plan.head.floor,plan.head.revision);
 assert.equal(plan.head.enabled,false);
 assert.equal(plan.head.rebuildRequired,undefined);
 assert.equal(plan.shards.length,SHARDS);
 assert.equal(plan.events.length,0);
});
