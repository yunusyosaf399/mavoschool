'use strict';
const {test}=require('node:test');
const assert=require('node:assert/strict');
const {staffAction}=require('../tenant_staff');
const data={firstName:'Test',middleName:'M',lastName:'Teacher',designation:'Teacher',roleType:'teacher',phone:'123',joinDate:'2020-01-01',highestQualification:'MSc',presentAddress:'Example address',email:'TEST@example.com'};
function fixture(schoolId='a',records=new Map()){
 const root='schools/'+schoolId;
 const ref=path=>({path,collection:n=>ref(path+'/'+n),doc:n=>ref(path+'/'+n)});
 const tx={get:async r=>({exists:records.has(r.path),data:()=>records.get(r.path)}),create:(r,d)=>{assert(!records.has(r.path));records.set(r.path,d);},set:(r,d,o)=>records.set(r.path,o?.merge?{...records.get(r.path),...d}:d),update:(r,d)=>records.set(r.path,{...records.get(r.path),...d})};
 return {records,root,scope:{runTransaction:async fn=>fn(tx,ref(root))}};
}
const stamp=()=> 'timestamp';
const create={action:'directoryCreateStaff',year:2026,fields:data};
test('staff registration preserves original fields and independent counters',async()=>{
 const a=fixture(),b=fixture('b',a.records);
 const one=await staffAction(a.scope,create,stamp),two=await staffAction(a.scope,create,stamp),other=await staffAction(b.scope,create,stamp);
 assert.equal(one.id,'EMP-2026-0001');assert.equal(two.id,'EMP-2026-0002');assert.equal(other.id,one.id);
 const d=a.records.get(a.root+'/staff/'+one.id);assert.equal(d.fullName,'Test M Teacher');assert.equal(d.qualification,'MSc');assert.equal(d.email,'test@example.com');assert.equal(d.address,'Example address');assert.equal(d.active,true);
});
test('update and archive preserve employee number',async()=>{
 const f=fixture();const {id}=await staffAction(f.scope,create,stamp);
 await staffAction(f.scope,{action:'directoryUpdateStaff',id,fields:{...data,designation:'Senior teacher'}},stamp);
 await staffAction(f.scope,{action:'directorySetStaffActive',id,active:false},stamp);
 const d=f.records.get(f.root+'/staff/'+id);assert.equal(d.staffNo,id);assert.equal(d.designation,'Senior teacher');assert.equal(d.active,false);
});
test('reject invalid staff category and protected fields',async()=>{
 const f=fixture();await assert.rejects(staffAction(f.scope,{...create,fields:{...data,roleType:'owner'}},stamp),{status:400});await assert.rejects(staffAction(f.scope,{...create,fields:{...data,active:true}},stamp),{status:400});
});
test('teacher assignment and class index stay consistent',async()=>{
 const f=fixture();const {id}=await staffAction(f.scope,create,stamp);
 f.records.set(f.root+'/classes/grade-1',{name:'Grade 1',section:'A',active:true});
 f.records.set(f.root+'/classes/grade-1/subjects/math',{name:'Math',active:true});
 const body={action:'directoryAssignTeacherSubjects',staffId:id,subjects:[{classId:'grade-1',id:'math',name:'Math'}]};
 await staffAction(f.scope,body,stamp);
 const assignment=id+'__grade-1__math',link=f.root+'/teacher_class_links/'+id+'__grade-1';
 assert.deepEqual(f.records.get(link).assignmentIds,[assignment]);await assert.rejects(staffAction(f.scope,body,stamp),{status:409});
 await staffAction(f.scope,{action:'directorySetAssignmentActive',id:assignment,active:false},stamp);
 assert.equal(f.records.get(link).active,false);assert.equal(f.records.get(f.root+'/teacher_assignments/'+assignment).active,false);
});
test('reject subject from another school',async()=>{
 const a=fixture();const {id}=await staffAction(a.scope,create,stamp);
 a.records.set('schools/b/classes/grade-1',{active:true});
 await assert.rejects(staffAction(a.scope,{action:'directoryAssignTeacherSubjects',staffId:id,subjects:[{classId:'grade-1',id:'math',name:'Math'}]},stamp),{status:409});
});
