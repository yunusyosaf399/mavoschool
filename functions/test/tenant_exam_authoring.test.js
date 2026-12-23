'use strict';
const {test}=require('node:test');
const assert=require('node:assert/strict');
const {academicAction}=require('../tenant_academic');
const {examAction}=require('../tenant_exams');
const {authorAction}=require('../tenant_exam_authoring');
const {authorizeClassworkMember}=require('../tenant_authorization');
const {Timestamp}=require('firebase-admin/firestore');
const {version}=require('../tenant_admission');
const {directoryAction}=require('../tenant_directory');
function fixture(){
 const root='schools/a/',m=new Map(),writes=[];
 const ref=path=>({path,id:path.split('/').at(-1),collection:n=>query(path+'/'+n),doc:n=>ref(path+'/'+n)});
 const query=(path,cap=Infinity,filters=[])=>({...ref(path),q:true,cap,filters,limit:n=>query(path,n,filters),where:(k,op,v)=>query(path,cap,[...filters,[k,v,op]])});
 const snap=r=>({id:r.id,data:()=>m.get(r.path)});
 const tx={get:async r=>r.q?{docs:[...m.keys()].filter(p=>p.startsWith(r.path+'/')&&!p.slice(r.path.length+1).includes('/')).filter(p=>r.filters.every(([k,v,op])=>op==='array-contains'?m.get(p)[k]?.includes(v):m.get(p)[k]===v)).sort().slice(0,r.cap).map(p=>snap(ref(p)))}:snap(r),create:(r,d)=>{assert(!m.has(r.path));writes.push(r.path);m.set(r.path,d);},set:(r,d)=>{writes.push(r.path);m.set(r.path,d);},update:(r,d)=>{writes.push(r.path);m.set(r.path,{...m.get(r.path),...d});},delete:r=>{writes.push(r.path);m.delete(r.path);}};
 const scope={uid:'owner-a',schoolId:'a',runTransaction:async fn=>fn(tx,ref('schools/a'))};
 const seed=(p,d)=>m.set(root+p,d),get=p=>m.get(root+p);
 seed('classes/c',{name:'Grade 1',active:true});seed('classes/c/subjects/math',{name:'Math',active:true});
 const yearId='y1',year={title:'2025–2026',start:'2025-01-01',end:'2026-01-01',status:'active',terms:['First Term','Final Term']};
 const topic={id:'topic1',chapter:'Numbers',topic:'Addition',periods:2,due:'2025-01-05',term:'First Term',pages:'',objective:''};
 const act=(action,b={})=>academicAction(scope,{action,yearId,classId:'c',subjectId:'math',...b});
 const plan='syllabus_classes/c/years/y1/plans/math',yr='academic_years/y1';
 const setup=()=>act('academicSaveYear',{expectedUpdatedAt:null,value:year});
 return {root,m,writes,seed,get,act,scope,year,topic,plan,yr,setup,db:{collection:n=>query(n),runTransaction:async fn=>fn(tx)}};
}



test('private authoring validates class/subject, locks revisions, deduplicates and isolates accounts',async()=>{
 const f=fixture(),call=(action,b={},scope=f.scope)=>authorAction(scope,{action,...b});
 const payload=JSON.stringify({version:1,title:'First Term',className:'Grade 1',subject:'Math',language:'English',duration:'60 minutes',instructions:'',date:'',questions:[{type:'MCQ',text:'2+2?',marks:1,options:['3','4'],answer:'4'}]});
 const local='local:'+JSON.stringify(['First Term','c','Math']),bank=JSON.stringify(['c','Math']);
 const save={kind:'draft',scope:local,payload,expected:0};
 await call('examAuthorSave',save);
 const result=await call('examAuthorLoad',{kind:'draft',scope:local});
 assert.equal(result.revision,1);assert.equal(JSON.parse(result.payload).questions[0].answer,'4');
 await assert.rejects(call('examAuthorSave',save),{status:409});
 const second={...f.scope,uid:'owner-b'};
 assert.equal((await call('examAuthorLoad',{kind:'draft',scope:local},second)).payload,null);
 assert.equal((await call('examAuthorAdd',{kind:'bank',scope:bank,payload})).added,1);
 assert.equal((await call('examAuthorAdd',{kind:'bank',scope:bank,payload})).added,0);
 await assert.rejects(call('examAuthorSave',{...save,scope:'local:'+JSON.stringify(['Term','foreign','Math'])}),{status:409});
 await assert.rejects(call('examAuthorSave',{...save,expected:1,payload:payload.replace('"marks":1','"marks":101')}),{status:400});
 assert(f.writes.every(x=>x.startsWith(f.root+'exam_authoring/owner-a/records/')));
 await assert.rejects(directoryAction(f.scope,{action:'examAuthorLoad'},()=>null),{status:403});
});
test('scheduled question drafts cannot be reopened after school closure, marks or term closing',async()=>{
 const f=fixture(),date=new Date(Date.now()+86400000).toISOString().slice(0,10);
 f.seed('examinations/p',{kind:'term',active:true,resultStatus:'draft',markedStudentIds:[],endAt:Timestamp.fromMillis(Date.now()+86400000),cycleId:'cy',examDate:date});
 f.seed('exam_term_cycles/cy',{status:'active',paperIds:['p'],excludedDates:{}});
 const args={kind:'draft',scope:'p'};
 assert.equal((await authorAction(f.scope,{action:'examAuthorLoad',...args})).revision,0);
 f.seed('exam_term_cycles/cy',{...f.get('exam_term_cycles/cy'),excludedDates:{[date]:'Holiday'}});
 await assert.rejects(authorAction(f.scope,{action:'examAuthorLoad',...args}),{status:409});
 f.seed('exam_term_cycles/cy',{...f.get('exam_term_cycles/cy'),excludedDates:{}});
 f.seed('examinations/p/marks/student',{score:0});
 await assert.rejects(authorAction(f.scope,{action:'examAuthorLoad',...args}),{status:409});
 f.m.delete(f.root+'examinations/p/marks/student');
 f.seed('exam_term_cycles/cy',{...f.get('exam_term_cycles/cy'),status:'closed'});
 await assert.rejects(authorAction(f.scope,{action:'examAuthorLoad',...args}),{status:409});
});
