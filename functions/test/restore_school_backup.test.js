const {test}=require('node:test');
const assert=require('node:assert/strict');
const {validPath,decodeValue,prepareBackup,restoreRows}=require('../restore_school_backup');
const db={doc:path=>({path})};
test('typed values decode without changing types',()=>{
  assert.equal(decodeValue({integerValue:'123'},db),123);
  assert.equal(decodeValue({booleanValue:false},db),false);
  assert.deepEqual(decodeValue({arrayValue:[{stringValue:'x'},{nullValue:null}]},db),['x',null]);
  assert.equal(decodeValue({bytesValue:'YWJj'},db).toString(),'abc');
  assert.throws(()=>decodeValue({integerValue:'999999999999999999999'},db));
});
test('validates known paths, duplicate IDs and count',()=>{
  assert.equal(validPath('syllabus_classes/c/years/y/plans/p'),true);
  assert.equal(validPath('unknown/a'),false);
  const d={path:'academic_years/y',fields:{title:{stringValue:'2026–2027'}}};
  assert.deepEqual(prepareBackup({schemaVersion:1,documentCount:1,documents:[d]},db),[{path:d.path,data:{title:'2026–2027'}}]);
  assert.throws(()=>prepareBackup({schemaVersion:1,documentCount:2,documents:[d,d]},db));
});

function fixture(initial={}){
  const state=new Map(Object.entries(initial)),commits=[];
  const db={doc:path=>({path}),runTransaction:async fn=>{
    const writes=[];
    const tx={
      getAll:async(...refs)=>{
        assert.equal(writes.length,0,'all reads must precede writes');
        return refs.map(({path})=>({exists:state.has(path),data:()=>state.get(path)}));
      },
      set:(ref,data,options)=>writes.push({path:ref.path,data,merge:options?.merge}),
      create:(ref,data)=>{
        assert.ok(!state.has(ref.path));
        writes.push({path:ref.path,data});
      }
    };
    const result=await fn(tx);
    for(const w of writes)state.set(w.path,w.merge?{...state.get(w.path),...w.data}:w.data);
    commits.push(writes);
    return result;
  }};
  return {db,state,commits};
}
test('restoring directory records invalidates only affected existing heads in same transaction',async()=>{
  const head={enabled:true,mode:'atomic_v1',revision:12,generation:'old',rowCount:1};
  const f=fixture({'school_sync_feeds/students':head,'school_sync_feeds/staff':head,'school_sync_feeds/classes':head,'students/existing':{fullName:'Keep'}});
  const result=await restoreRows(f.db,[
    {path:'students/new',data:{fullName:'Restored'}},
    {path:'students/existing',data:{fullName:'Never overwrite'}},
    {path:'classes/c/subjects/math',data:{name:'Math'}},
    {path:'finance_fee_bills/b',data:{status:'unpaid'}}
  ]);
  assert.deepEqual(result,{restored:3,skipped:1,invalidated:['students']});
  assert.equal(f.state.get('students/existing').fullName,'Keep');
  assert.deepEqual(f.state.get('school_sync_feeds/students'),{...head,enabled:false,mode:'staging_snapshot',dirty:true,rebuildRequired:true});
  assert.deepEqual(f.state.get('school_sync_feeds/staff'),head);
  assert.deepEqual(f.state.get('school_sync_feeds/classes'),head);
  assert.ok(f.commits[0].some(w=>w.path==='school_sync_feeds/students'));
  assert.ok(f.commits[0].some(w=>w.path==='students/new'));
});
test('retries skip existing source records and never rewrite or enable feeds',async()=>{
  const f=fixture({'school_sync_feeds/students':{enabled:true,mode:'atomic_v1'}});
  const rows=[{path:'students/new',data:{fullName:'Restored'}}];
  await restoreRows(f.db,rows);
  const old=structuredClone(f.state.get('school_sync_feeds/students'));
  assert.deepEqual(await restoreRows(f.db,rows),{restored:0,skipped:1,invalidated:[]});
  assert.deepEqual(f.state.get('school_sync_feeds/students'),old);
  assert.deepEqual(f.commits.at(-1),[]);
});
test('derived journals are excluded and current grade policy exports are accepted',()=>{
  for(const path of ['school_sync_feeds/students','school_sync_feeds/students/snapshot/0','school_sync_feeds/students/changes/0000000000000001']){
    assert.equal(validPath(path),false);
    assert.throws(()=>prepareBackup({schemaVersion:1,documentCount:1,documents:[{path,fields:{}}]},db));
  }
  for(const path of ['grade_policies/p','grade_class_policies/c','dmc_component_scores/s','dmc_cards/d','classes/c/grade_settings/default','classwork/w/grade_scores/s']){
    assert.equal(validPath(path),true);
  }
});
