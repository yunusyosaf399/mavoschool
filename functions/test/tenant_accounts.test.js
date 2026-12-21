'use strict';
const {test}=require('node:test');
const assert=require('node:assert/strict');
const {accountAction,permissions,childIds}=require('../tenant_accounts');
function fixture(){
 const records=new Map(),ref=path=>({path,collection:n=>ref(path+'/'+n),doc:n=>ref(path+'/'+n),where:(k,op,v)=>({path,query:[k,v]})});
 const tx={get:async r=>r.query?{docs:[...records].filter(([p,d])=>p.startsWith(r.path+'/')&&d[r.query[0]]===r.query[1]).map(([p,d])=>({data:()=>d}))}:{exists:records.has(r.path),data:()=>records.get(r.path)},create:(r,d)=>{assert(!records.has(r.path));records.set(r.path,d);},update:(r,d)=>records.set(r.path,{...records.get(r.path),...d})};
 const scope={uid:'owner-a',schoolId:'a',runTransaction:async fn=>fn(tx,ref('schools/a'))};
 const auth={getUser:async uid=>({uid,email:'teacher@example.com',emailVerified:true,disabled:false})};
 const db={collection:n=>ref(n)};
 return {records,scope,auth,db};
}
const stamp=()=> 'timestamp';
const input={action:'directoryLinkAccount',uid:'teacher-a',name:'Teacher A',email:'teacher@example.com',role:'teacher',staffId:'EMP-2026-0001'};
function seed(f){f.records.set('schools/a/staff/EMP-2026-0001',{active:true,roleType:'teacher',fullName:'Teacher A',email:'teacher@example.com',staffNo:'EMP-2026-0001'});}
const call=(f,b)=>accountAction(f.scope,b,f.auth,f.db,stamp);
test('verified teacher account linked only to own school',async()=>{
 const f=fixture();seed(f);await call(f,input);
 assert.equal(f.records.get('school_links/teacher-a').schoolId,'a');
 assert.equal(f.records.get('schools/a/users/teacher-a').staffId,input.staffId);
 assert.equal(f.records.get('schools/a/members/teacher-a').role,'teacher');
 await call(f,{action:'directorySetAccountActive',uid:input.uid,active:false});
 assert.equal(f.records.get('schools/a/members/teacher-a').active,false);
 await call(f,{action:'directoryRemoveAccount',uid:input.uid});
 assert.equal(f.records.get('schools/a/users/teacher-a').removed,true);
 await assert.rejects(call(f,{action:'directorySetAccountActive',uid:input.uid,active:true}),{status:409});
});
test('existing other-school link cannot be reassigned',async()=>{
 const f=fixture();seed(f);f.records.set('school_links/teacher-a',{schoolId:'b'});
 await assert.rejects(call(f,input),{status:409});
});
test('teacher record in another school cannot be linked',async()=>{
 const f=fixture();f.records.set('schools/b/staff/EMP-2026-0001',{active:true,roleType:'teacher',fullName:input.name,email:input.email});
 await assert.rejects(call(f,input),{status:409});
});
test('owner role and role escalation forbidden',async()=>{
 const f=fixture();
 await assert.rejects(call(f,{...input,role:'owner'}),{status:400});
 assert.throws(()=>permissions('teacher',{parent_fees:true}),{status:400});
 assert.deepEqual(permissions('teacher',{teacher_attendance:false}),{teacher_attendance:false});
 assert.throws(()=>childIds('teacher',['ST-2026-0001']),{status:400});
});
test('unverified Auth account cannot be linked',async()=>{
 const f=fixture();seed(f);f.auth.getUser=async()=>({email:input.email,emailVerified:false});
 await assert.rejects(call(f,input),{status:403});
});
test('parent linkage requires matching guardian email',async()=>{
 const f=fixture();f.auth.getUser=async()=>({email:'parent@example.com',emailVerified:true});
 f.records.set('schools/a/students/ST-2026-0001',{status:'admitted',active:true,details:{guardian:{email:'other@example.com'}}});
 await assert.rejects(call(f,{action:'directoryLinkAccount',uid:'parent-a',name:'Parent A',email:'parent@example.com',role:'parent',guardianConfirmed:true,linkedStudentIds:['ST-2026-0001']}),{status:409});
});

test('original temporary-password flow creates a new identity and tenant role',async()=>{
 const f=fixture();seed(f);
 f.auth.createUser=async v=>{assert.equal(v.email,input.email);assert.equal(v.emailVerified,false);assert.equal(v.password.length,16);return {uid:input.uid,email:v.email,emailVerified:false};};
 f.auth.getUser=async()=>({uid:input.uid,email:input.email,emailVerified:false});
 const result=await call(f,{...input,action:'directoryCreateAccount',password:'ExamplePass12345'});
 assert.equal(result.uid,input.uid);
 assert.equal(f.records.get('schools/a/members/teacher-a').role,'teacher');
 assert.equal(f.records.get('school_links/teacher-a').schoolId,'a');
 assert(!Object.hasOwn(f.records.get('schools/a/users/teacher-a'),'password'));
});
test('short temporary password rejected before identity creation',async()=>{
 const f=fixture();let created=false;f.auth.createUser=async()=>{created=true;};
 await assert.rejects(call(f,{...input,action:'directoryCreateAccount',password:'short'}),{status:400});assert.equal(created,false);
});
