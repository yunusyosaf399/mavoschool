'use strict';
const {test}=require('node:test');
const assert=require('node:assert/strict');
const {directoryAction}=require('../tenant_directory');
function fixture(){
 const records=new Map();
 const ref=path=>({path,collection:n=>ref(path+'/'+n),doc:n=>ref(path+'/'+n)});
 const scope={runTransaction:async fn=>fn({get:async r=>({exists:records.has(r.path),data:()=>records.get(r.path)}),set:(r,d)=>records.set(r.path,d),create:(r,d)=>{assert(!records.has(r.path));records.set(r.path,d);},update:(r,d)=>records.set(r.path,{...records.get(r.path),...d})},ref('schools/a'))};
 return {scope,records};
}
const stamp=()=> 'timestamp';
test('original registration and roll counters',async()=>{
 const {scope,records}=fixture();
 const body={action:'directoryStartAdmission',year:2026,date:'2026-12-21'};
 const a=await directoryAction(scope,body,stamp),b=await directoryAction(scope,body,stamp);
 assert.equal(a.id,'ST-2026-0001');assert.equal(a.record.rollNo,'10000');
 assert.equal(b.id,'ST-2026-0002');assert.equal(b.record.rollNo,'10001');
 assert.equal(records.get('schools/a/students/'+a.id).status,'draft');
 assert.equal(records.get('schools/a/counters/student_registration_2026').last,2);
});
test('class schema and duplicate protection',async()=>{
 const {scope,records}=fixture();const body={action:'directoryCreateClass',name:'Grade 5',section:'a'};
 const a=await directoryAction(scope,body,stamp);assert.equal(a.id,'grade-5-a');
 assert.equal(records.get('schools/a/classes/'+a.id).section,'A');
 await assert.rejects(directoryAction(scope,body,stamp),{status:409});
});
test('unsupported admission save fails closed',async()=>{
 const {scope}=fixture();await assert.rejects(directoryAction(scope,{action:'directorySaveAdmission'},stamp),{status:403});
});
