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
test('unsupported action fails closed',async()=>{
 const {scope}=fixture();await assert.rejects(directoryAction(scope,{action:'unknownAction'},stamp),{status:403});
});

test('original subject create, edit and archive',async()=>{
 const {scope,records}=fixture();
 await directoryAction(scope,{action:'directoryCreateClass',name:'Grade 5',section:'A'},stamp);
 const body={action:'directorySaveSubject',classId:'grade-5-a',name:'Mathematics',code:'math',description:'Original subject',weeklyPeriods:5};
 const {id}=await directoryAction(scope,body,stamp);
 assert.equal(id,'mathematics');
 const path='schools/a/classes/grade-5-a/subjects/'+id;
 assert.equal(records.get(path).code,'MATH');
 await assert.rejects(directoryAction(scope,body,stamp),{status:409});
 await directoryAction(scope,{...body,existingId:id,weeklyPeriods:6},stamp);
 assert.equal(records.get(path).weeklyPeriods,6);
 await assert.rejects(directoryAction(scope,{...body,existingId:id,name:'Science'},stamp),{status:409});
 await directoryAction(scope,{action:'directorySetSubjectActive',classId:'grade-5-a',id,active:false},stamp);
 assert.equal(records.get(path).active,false);
});
test('subject creation requires active class',async()=>{
 const {scope}=fixture();
 await assert.rejects(directoryAction(scope,{action:'directorySaveSubject',classId:'grade-5-a',name:'Math',code:'',description:'',weeklyPeriods:5},stamp),{status:409});
});
