'use strict';
const {test}=require('node:test');
const assert=require('node:assert/strict');
const {Timestamp}=require('firebase-admin/firestore');
const {saveAdmission,version}=require('../tenant_admission');
function fixture(){
 const id='ST-2026-0001',now=Timestamp.now(),root='schools/a/';
 const records=new Map([[root+'students/'+id,{admissionNo:id,rollNo:'10000',status:'draft',active:false,details:{academic:{}},updatedAt:now}],[root+'classes/grade-1',{name:'Grade 1',section:'A',active:true}]]);
 const ref=path=>({path,collection:n=>ref(path+'/'+n),doc:n=>ref(path+'/'+n)});
 const scope={runTransaction:async fn=>fn({get:async r=>({data:()=>records.get(r.path)}),set:(r,d)=>records.set(r.path,d),update:(r,d)=>records.set(r.path,{...records.get(r.path),...d})},ref('schools/a'))};
 const body={id,expectedStatus:'draft',expectedActive:false,expectedClass:'',expectedUpdatedAt:version(now),complete:true,currentStep:6,details:{student:{firstName:'Test',lastName:'Student',dateOfBirth:'2015-01-01'},guardian:{firstName:'Test',lastName:'Guardian',relationship:'Father',phone:'123'},academic:{classId:'grade-1',campus:'Main'}}};
 return {scope,body,records,root};
}
test('complete admission writes original school projections',async()=>{
 const {scope,body,records,root}=fixture();const result=await saveAdmission(scope,body);
 assert.equal(result.status,'admitted');assert.equal(result.active,true);
 for(const p of ['students/','parent_children/','parent_profiles/','parent_documents/','student_photo_directory/','inventory_student_directory/','class_rosters/grade-1/students/'])assert(records.has(root+p+body.id));
 assert.equal(records.get(root+'students/'+body.id).rollNo,'10000');
});
test('stale version denied',async()=>{const {scope,body}=fixture();await assert.rejects(saveAdmission(scope,{...body,expectedUpdatedAt:'stale'}),{status:409});});
test('missing required field denied',async()=>{const {scope,body}=fixture();delete body.details.guardian.phone;await assert.rejects(saveAdmission(scope,body),{status:400});});
test('unverified file path denied',async()=>{const {scope,body}=fixture();await assert.rejects(saveAdmission(scope,{...body,photoPath:'schools/b/photo.webp'}),{status:403});});

test('new admission cannot complete in an archived class',async()=>{
 const {scope,body,records,root}=fixture();records.set(root+'classes/grade-1',{name:'Grade 1',active:false});
 await assert.rejects(saveAdmission(scope,body),{status:409});
 assert.equal(records.get(root+'students/'+body.id).status,'draft');
});
test('class in another school cannot satisfy admission validation',async()=>{
 const {scope,body,records,root}=fixture();records.delete(root+'classes/grade-1');records.set('schools/b/classes/grade-1',{name:'Grade 1',active:true});
 await assert.rejects(saveAdmission(scope,body),{status:400});
 assert.equal(records.get(root+'students/'+body.id).status,'draft');
 assert.equal(records.has('schools/b/students/'+body.id),false);
});
test('editing previously admitted student preserves an archived class',async()=>{
 const {scope,body,records,root}=fixture();const saved=await saveAdmission(scope,body);
 records.set(root+'classes/grade-1',{name:'Grade 1',active:false});
 const result=await saveAdmission(scope,{...body,expectedStatus:'admitted',expectedActive:true,expectedClass:'grade-1',expectedUpdatedAt:saved.updatedAt});
 assert.equal(result.status,'admitted');assert.equal(records.get(root+'students/'+body.id).classId,'grade-1');
});
