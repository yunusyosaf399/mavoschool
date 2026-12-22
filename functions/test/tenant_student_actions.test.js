'use strict';
const {test}=require('node:test');
const assert=require('node:assert/strict');
const {studentAction}=require('../tenant_student_actions');
const {directoryAction}=require('../tenant_directory');
const {certificateAction}=require('../tenant_leaving_certificate');
function fixture(){
 const prefix='schools/a/',id='ST-2026-0001',records=new Map(),writes=[];
 const ref=path=>({path,id:path.split('/').at(-1),collection:n=>query(path+'/'+n),doc:n=>ref(path+'/'+n)});
 const query=(path,filters=[],cap=Infinity,cursor='')=>({...ref(path),q:true,filters,cap,cursor,where:(k,op,v)=>query(path,[...filters,[k,v]],cap,cursor),limit:n=>query(path,filters,n,cursor),orderBy:()=>query(path,filters,cap,cursor),startAfter:c=>query(path,filters,cap,c)});
 const snap=r=>({id:r.id,ref:r,exists:records.has(r.path),data:()=>records.get(r.path)});
 const tx={get:async r=>r.q?{docs:[...records.keys()].filter(p=>p.startsWith(r.path+'/')&&p.slice(r.path.length+1).split('/').length===1&&p.split('/').at(-1)>r.cursor&&r.filters.every(([k,v])=>records.get(p)[k]===v)).sort().slice(0,r.cap).map(p=>snap(ref(p)))}:snap(r),create:(r,d)=>{assert(!records.has(r.path));writes.push(r.path);records.set(r.path,d);},update:(r,d)=>{assert(records.has(r.path));writes.push(r.path);records.set(r.path,{...records.get(r.path),...d});},set:(r,d)=>{writes.push(r.path);records.set(r.path,d);}};
 const scope={uid:'owner-a',schoolId:'a',runTransaction:async fn=>fn(tx,ref('schools/a'))};
 const seed=(p,d)=>records.set(prefix+p,d),get=p=>records.get(prefix+p);
 seed('students/'+id,{admissionNo:id,rollNo:'10000',fullName:'Student',guardianName:'Guardian',active:true,status:'admitted',classId:'one',details:{academic:{classId:'one',academicYear:'2025-2026'}}});
 seed('classes/one',{name:'One',active:true});seed('parent_profiles/'+id,{active:true});
 const request=(action,values={})=>studentAction(scope,{action,id,...values});
 const create=target=>request('studentExitCreate',{operationId:'exit-1',target,reason:'Authorized request',expectedStatus:'active',expectedChangeId:''});
 async function review(c,department){return (await request('studentExitReview',{operationId:c.operationId,revision:c.revision,department,cleared:true,note:'Verified'})).case;}
 return {prefix,id,records,writes,scope,seed,get,request,create,review};
}
test('withdrawal requires all departments, preserves historical records, and permits reinstatement',async()=>{
 const f=fixture(),{request,review,id,seed,get}=f;
 let c=(await f.create('withdrawn')).case;assert.equal(get('students/'+id).active,true);
 await assert.rejects(request('studentExitFinalize',{operationId:c.operationId,revision:c.revision,confirmed:true,note:'Approved'}),{status:409});
 seed('finance_fee_bills/bill',{studentId:id,amountMinor:1000,paidMinor:0});
 await assert.rejects(review(c,'accounts'),{status:409});
 seed('finance_fee_bills/bill',{studentId:id,amountMinor:1000,paidMinor:1000});
 seed('library_borrowers/'+id,{studentId:id,loanIds:['loan']});seed('library_loans/loan',{id:'loan',studentId:id,status:'borrowed'});
 await assert.rejects(review(c,'library'),{status:409});
 seed('library_borrowers/'+id,{studentId:id,loanIds:[]});seed('library_loans/loan',{id:'loan',studentId:id,status:'returned'});
 for(const dept of ['accounts','library','property','academic'])c=await review(c,dept);
 c=(await request('studentExitFinalize',{operationId:c.operationId,revision:c.revision,confirmed:true,note:'Approved'})).case;
 assert.equal(c.state,'approved');assert.equal(get('students/'+id).active,false);assert.equal(get('students/'+id).enrollmentStatus,'withdrawn');
 assert.equal(get('students/'+id).rollNo,'10000');assert.equal(get('finance_fee_bills/bill').paidMinor,1000);assert.equal(get('parent_profiles/'+id).active,false);
 assert.equal(get('students/'+id+'/status_history/exit-1').to,'withdrawn');
 await request('directorySetStudentStatus',{status:'active',expectedStatus:'withdrawn',expectedChangeId:'exit-1',operationId:'reinstate',reason:'Approved reinstatement'});
 assert.equal(get('students/'+id).active,true);assert.equal(get('parent_profiles/'+id).active,true);
 assert(f.writes.every(p=>p.startsWith(f.prefix)));
});
test('direct exit and foreign student references fail closed',async()=>{
 const f=fixture();await assert.rejects(f.request('directorySetStudentStatus',{status:'graduated',exitApproved:true}),{status:409});
 f.records.set('schools/b/students/ST-2026-0002',{status:'admitted',active:true});
 await assert.rejects(f.request('studentExitGet',{id:'ST-2026-0002'}),{status:409});
 assert.equal(f.writes.length,0);
});
test('dismissal requires evidence, guardian contact, corrective measures and one-use approval',async()=>{
 const f=fixture(),{request,id,get,review}=f;const today=new Date(Date.now()+5*3600000).toISOString().slice(0,10);
 let c=(await request('disciplineCreate',{id:'case-1',studentId:id,category:'conduct',incidentDate:today,report:'Factual incident',source:'Report'})).case;
 await assert.rejects(request('disciplineDecide',{id:c.id,revision:c.revision,outcome:'dismissal_approved',confirmed:true,note:'Decision'}),{status:409});
 for(const type of ['student_response','review_evidence','guardian_contact','warning'])c=(await request('disciplineAddEvent',{id:c.id,revision:c.revision,eventId:type,type,date:today,note:'Evidence recorded'})).case;
 c=(await request('disciplineDecide',{id:c.id,revision:c.revision,outcome:'dismissal_approved',confirmed:true,note:'Decision'})).case;
 assert.equal(get('students/'+id).active,true);
 let e=(await request('studentExitCreate',{operationId:'dismiss-1',target:'dismissed',reason:'Approved case',expectedStatus:'active',expectedChangeId:'',disciplineId:c.id})).case;
 for(const dept of ['accounts','library','property','academic'])e=await review(e,dept);
 e=(await request('studentExitFinalize',{operationId:e.operationId,revision:e.revision,confirmed:true,note:'Approved'})).case;
 assert.equal(e.state,'approved');assert.equal(get('student_discipline_cases/case-1').consumedBy,'dismiss-1');assert.equal(get('students/'+id).enrollmentStatus,'dismissed');
 await assert.rejects(request('disciplineRevokeDismissal',{id:c.id,revision:c.revision+1,confirmed:true,note:'Revoke'}),{status:409});
});
test('advance refund records actual debit once and clears account review',async()=>{
 const f=fixture(),{request,seed,get,id}=f;
 const c=(await f.create('graduated')).case;
 seed('finance_student_advances/'+id,{studentId:id,balanceMinor:500});
 const values={operationId:c.operationId,revision:c.revision,confirmed:true,expectedAdvanceMinor:500,method:'Cash',note:'Actual refund',reference:'Receipt',refundId:'refund-1'};
 const result=await request('studentExitRefundAdvance',values);
 assert.equal(get('finance_student_advances/'+id).balanceMinor,0);
 assert.equal(get('finance_ledger/EXITREF-refund-1').amountMinor,500);
 assert.equal(get('finance_ledger/EXITREF-refund-1').direction,'debit');
 assert.equal(result.case.revision,1);
 await assert.rejects(request('studentExitRefundAdvance',values),{status:409});
});
test('student exit and discipline APIs are disabled by default',async()=>{
 const f=fixture();await assert.rejects(directoryAction(f.scope,{action:'studentExitGet',id:f.id},()=>null),{status:403});
 assert.equal(f.writes.length,0);
});

async function approvedDeparture(f){
 let c=(await f.create('withdrawn')).case;
 for(const dept of ['accounts','library','property','academic'])c=await f.review(c,dept);
 return (await f.request('studentExitFinalize',{operationId:c.operationId,revision:c.revision,confirmed:true,note:'Approved'})).case;
}
test('certificate issue is atomic, per-school, immutable and uses registered identity',async()=>{
 const f=fixture(),{scope,id,records,writes}=f;
 records.set('schools/a',{name:'Alpha School',address:'Alpha address',phone:'123',email:'alpha@example.test'});
 records.set('schools/b/school_leaving_certificate_control/sequence',{lastSequence:999});
 const c=await approvedDeparture(f),values={name:'Student',admissionNo:id,issued:c.effectiveDate,leaving:c.effectiveDate,reason:'Transfer',dues:'Cleared',library:'Cleared'};
 const body={action:'leavingCertificateIssue',id,values};
 const r=(await certificateAction(scope,body)).record;
 assert.equal(r.sequence,1);assert.equal(r.branding.name,'Alpha School');assert.equal(r.values.serialNo,'MVS-SLC-000001');
 records.set('schools/a',{name:'Renamed School'});
 const count=writes.length;
 const reprint=(await certificateAction(scope,{...body,values:{...values,reason:'Changed'}})).record;
 assert.deepEqual(reprint,r);assert.equal(writes.length,count);
 assert.deepEqual((await certificateAction(scope,{action:'leavingCertificateHistory',id})).rows,[r]);
 assert(writes.every(p=>p.startsWith(f.prefix)));
});
test('certificate blocks unapproved exits, altered identity and newly outstanding balances',async()=>{
 const f=fixture(),{scope,id,records,seed}=f;
 records.set('schools/a',{name:'Alpha School'});
 const today=new Date(Date.now()+5*3600000).toISOString().slice(0,10);
 const body={action:'leavingCertificateIssue',id,values:{name:'Student',admissionNo:id,issued:today,leaving:today,reason:'Transfer',dues:'Cleared',library:'Cleared'}};
 await assert.rejects(certificateAction(scope,body),{status:409});
 await approvedDeparture(f);
 await assert.rejects(certificateAction(scope,{...body,values:{...body.values,name:'Wrong student'}}),{status:409});
 seed('finance_fee_bills/new',{studentId:id,amountMinor:1000,paidMinor:0});
 await assert.rejects(certificateAction(scope,body),{status:409});
 assert.equal(f.get('school_leaving_certificate_control/sequence'),undefined);
 await assert.rejects(directoryAction(scope,body,()=>null),{status:403});
});
