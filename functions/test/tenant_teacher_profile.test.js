'use strict';
const {test}=require('node:test');
const assert=require('node:assert/strict');
const {authorizeTeacherProfile}=require('../tenant_authorization');
const {teacherProfileAction}=require('../tenant_teacher_profile');
function fixture(){
 const uid='teacher-a',staffId='EMP-2026-0001',email='teacher@example.test';
 const root='schools/a',profile=root+'/users/'+uid,staff=root+'/staff/'+staffId,contract=root+'/staff_contracts/'+staffId;
 const data=new Map([
  [root,{status:'active'}],['school_links/'+uid,{schoolId:'a'}],[root+'/members/'+uid,{role:'teacher',active:true}],
  [profile,{role:'teacher',active:true,email,staffId,permissions:{teacher_profile:true}}],
  [staff,{active:true,roleType:'teacher',email,fullName:'Example Teacher',staffNo:staffId,designation:'Teacher',joinDate:'2025-01-01',phone:'123',qualification:'MSc',subjectSpecialization:'Science',privateNotes:'private',emergencyContactPhone:'secret'}],
  [contract,{staffId,type:'Permanent',startDate:'2025-01-01',endDate:'',details:'Agreed terms',signaturePath:'private.pdf',salaryMinor:500}],
  [root+'/staff/EMP-2026-0002',{fullName:'Other teacher'}],
  ['schools/b/staff/'+staffId,{fullName:'Other school'}],
  ['staff/'+staffId,{fullName:'Legacy root'}]
 ]);
 const reads=[];
 const ref=path=>({path,collection:n=>ref(path+'/'+n),doc:n=>ref(path+'/'+n)});
 const db={collection:n=>ref(n),runTransaction:async fn=>fn({get:async r=>{reads.push(r.path);return {data:()=>data.get(r.path)};}})};
 const authorize=(overrides={})=>authorizeTeacherProfile({auth:{verifyIdToken:async()=>({uid,email,email_verified:true,...overrides})},db,token:'token',schoolId:'a'});
 return {uid,staffId,root,profile,staff,contract,data,reads,authorize};
}
test('teacher reads only their own allowlisted personal and contract fields',async()=>{
 const f=fixture(),scope=await f.authorize();
 const result=await teacherProfileAction(scope,{action:'teacherProfileRead'});
 assert.deepEqual(result.profile,{fullName:'Example Teacher',staffNo:f.staffId,designation:'Teacher',joinDate:'2025-01-01',email:'teacher@example.test',phone:'123',qualification:'MSc',subjectSpecialization:'Science'});
 assert.deepEqual(result.contract,{type:'Permanent',startDate:'2025-01-01',endDate:'',details:'Agreed terms'});
 for(const key of ['staffId','uid','employeeId','userId'])await assert.rejects(teacherProfileAction(scope,{action:'teacherProfileRead',[key]:'someone-else'}),{status:400});
 await assert.rejects(teacherProfileAction(scope,{action:'teacherProfileWrite'}),{status:403});
 assert(f.reads.every(p=>p.startsWith(f.root)||p==='school_links/'+f.uid));
 assert(!f.reads.includes(f.root+'/staff/EMP-2026-0002'));
});
test('profile permission and school membership are rechecked on every transaction',async()=>{
 const f=fixture(),scope=await f.authorize(),p=f.data.get(f.profile);
 f.data.set(f.profile,{...p,permissions:{teacher_classwork:true}});
 await assert.rejects(teacherProfileAction(scope,{action:'teacherProfileRead'}),{status:403});
 await assert.rejects(f.authorize(),{status:403});
 f.data.set(f.profile,p);
 f.data.set('school_links/'+f.uid,{schoolId:'b'});
 await assert.rejects(teacherProfileAction(scope,{action:'teacherProfileRead'}),{status:403});
 f.data.set('school_links/'+f.uid,{schoolId:'a'});
 f.data.set(f.root,{status:'suspended'});
 await assert.rejects(teacherProfileAction(scope,{action:'teacherProfileRead'}),{status:403});
 f.data.set(f.root,{status:'active'});
 f.data.set(f.staff,{...f.data.get(f.staff),active:false});
 await assert.rejects(teacherProfileAction(scope,{action:'teacherProfileRead'}),{status:403});
 await assert.rejects(f.authorize({email_verified:false}),{status:403});
});
test('missing contracts return empty details; mismatched contract identity fails closed',async()=>{
 const f=fixture(),scope=await f.authorize();
 f.data.delete(f.contract);
 assert.deepEqual((await teacherProfileAction(scope,{action:'teacherProfileRead'})).contract,{});
 f.data.set(f.contract,{staffId:'EMP-2026-0002',details:'Other employee'});
 await assert.rejects(teacherProfileAction(scope,{action:'teacherProfileRead'}),{status:409});
});
