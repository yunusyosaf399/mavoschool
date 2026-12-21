'use strict';
const {test}=require('node:test');
const assert=require('node:assert/strict');
const {authorizeSchoolOwner}=require('../tenant_authorization');
function fixture(){
 const records=new Map([
 ['schools/a',{status:'active'}],
 ['school_links/u',{schoolId:'a'}],
 ['schools/a/members/u',{role:'owner',active:true}],
 ['schools/b',{status:'active'}],
 ['schools/b/members/u',{role:'owner',active:true}]
 ]);
 const ref=path=>({path,collection:n=>ref(path+'/'+n),doc:n=>ref(path+'/'+n)});
 const db={collection:n=>ref(n),runTransaction:async fn=>fn({get:async r=>({data:()=>records.get(r.path)})})};
 const auth={verifyIdToken:async token=>{if(token==='bad')throw Error('invalid');return {uid:'u',email_verified:token!=='unverified'};}};
 return {records,db,auth,token:'ok',schoolId:'a'};
}
test('active linked owner allowed',async()=>{const scope=await authorizeSchoolOwner(fixture());assert.equal(scope.school.path,'schools/a');});
test('other school denied even with membership',async()=>{await assert.rejects(authorizeSchoolOwner({...fixture(),schoolId:'b'}),{status:403});});
test('invalid token denied',async()=>{await assert.rejects(authorizeSchoolOwner({...fixture(),token:'bad'}),{status:401});});
test('unverified email denied',async()=>{await assert.rejects(authorizeSchoolOwner({...fixture(),token:'unverified'}),{status:403});});
test('suspended school denied',async()=>{const f=fixture();f.records.set('schools/a',{status:'suspended'});await assert.rejects(authorizeSchoolOwner(f),{status:403});});
test('inactive membership denied',async()=>{const f=fixture();f.records.set('schools/a/members/u',{role:'owner',active:false});await assert.rejects(authorizeSchoolOwner(f),{status:403});});
test('transaction rechecks activation',async()=>{const f=fixture();const scope=await authorizeSchoolOwner(f);f.records.set('schools/a',{status:'blocked'});let called=false;await assert.rejects(scope.runTransaction(()=>{called=true;}),{status:403});assert.equal(called,false);});
