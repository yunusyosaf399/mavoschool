'use strict';
const {test}=require('node:test');
const assert=require('node:assert/strict');
const {authorizeTeacherAnalytics}=require('../tenant_authorization');
const {teacherAnalyticsAction}=require('../tenant_teacher_analytics');
function fixture(){
 const root='schools/a',uid='u',staffId='EMP-2026-0001',email='teacher@example.test';
 const p={staffId,active:true,resultStatus:'released',assignmentId:'a1',classId:'c',className:'Class A',subjectId:'s',subject:'Math',maxMarks:20,examDate:'2026-12-01',expectedStudentIds:['x','y']};
 const data=new Map([[root,{status:'active'}],['school_links/u',{schoolId:'a'}],[root+'/members/u',{role:'teacher',active:true}],[root+'/users/u',{role:'teacher',active:true,staffId,email,permissions:{teacher_academics:true,teacher_analytics:true}}],[root+'/staff/'+staffId,{active:true,roleType:'teacher',email}],[root+'/teacher_assignments/a1',{active:true,staffId,classId:'c',subjectId:'s'}],[root+'/classes/c',{active:true}],[root+'/classes/c/subjects/s',{active:true}],[root+'/examinations/p',p],[root+'/examinations/p/marks/x',{examId:'p',studentId:'x',classId:'c',score:0}],[root+'/examinations/p/marks/y',{examId:'p',studentId:'y',classId:'c',score:20}],[root+'/examinations/submit',{...p,resultStatus:'submitted'}],[root+'/examinations/revoked',{...p,assignmentId:'old'}],[root+'/examinations/other',{...p,staffId:'EMP-2026-0002'}],['schools/b/examinations/p',p]]);
 const reads=[];
 const ref=path=>({path,collection:n=>ref(path+'/'+n),doc:n=>ref(path+'/'+n),where:(field,op,value)=>{assert.equal(op,'==');return {limit:n=>({path,field,value,n})};},limit:n=>({path,n})});
 const db={collection:n=>ref(n),runTransaction:async fn=>fn({get:async r=>{
  reads.push(r.path);
  if(r.n)return {docs:[...data].filter(([k,v])=>k.startsWith(r.path+'/')&&!k.slice(r.path.length+1).includes('/')&&(!r.field||v[r.field]===r.value)).slice(0,r.n).map(([k,v])=>({id:k.split('/').pop(),data:()=>v}))};
  return {data:()=>data.get(r.path)};
 }})};
 const authorize=()=>authorizeTeacherAnalytics({auth:{verifyIdToken:async()=>({uid,email,email_verified:true})},db,token:'ok',schoolId:'a'});
 return {root,data,reads,authorize};
}
const request={memberAction:'teacherAnalyticsRead'};
test('aggregate includes zero marks and excludes revoked and foreign assignments',async()=>{
 const f=fixture(),scope=await f.authorize();
 const result=await teacherAnalyticsAction(scope,request);
 assert.deepEqual(result,{released:1,submitted:1,skipped:1,average:50,truncated:false,rows:[{name:'Class A • Math',papers:1,marks:2,average:50}]});
 assert(!f.reads.some(p=>p.includes('/revoked/marks')||p.includes('/submit/marks')||p.includes('/other/marks')||p.startsWith('schools/b')));
});
test('both permissions and active school are rechecked',async()=>{
 const f=fixture(),scope=await f.authorize(),p=f.data.get(f.root+'/users/u');
 p.permissions.teacher_analytics=false;
 await assert.rejects(teacherAnalyticsAction(scope,request),{status:403});
 p.permissions.teacher_analytics=true;p.permissions.teacher_academics=false;
 await assert.rejects(f.authorize(),{status:403});
 p.permissions.teacher_academics=true;f.data.get(f.root).status='suspended';
 await assert.rejects(teacherAnalyticsAction(scope,request),{status:403});
});
test('period excludes out-of-range papers and refuses malformed filters and identity overrides',async()=>{
 const f=fixture(),scope=await f.authorize();
 const r=await teacherAnalyticsAction(scope,{...request,fromDay:'2026-11-01',toDay:'2026-11-30'});
 assert.equal(r.average,null);assert.equal(r.released,0);
 assert(!f.reads.some(p=>p.endsWith('/marks')));
 await assert.rejects(teacherAnalyticsAction(scope,{...request,fromDay:'2026-02-30',toDay:'2026-03-01'}),{status:400});
 await assert.rejects(teacherAnalyticsAction(scope,{...request,staffId:'other'}),{status:403});
});
test('incomplete or inconsistent released marks fail closed',async()=>{
 const f=fixture(),scope=await f.authorize();
 f.data.get(f.root+'/examinations/p/marks/y').score=21;
 await assert.rejects(teacherAnalyticsAction(scope,request),{status:409});
 f.data.delete(f.root+'/examinations/p/marks/y');
 await assert.rejects(teacherAnalyticsAction(scope,request),{status:409});
});
