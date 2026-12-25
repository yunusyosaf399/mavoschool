'use strict';
const {test}=require('node:test');
const assert=require('node:assert/strict');
const {authorizeFinanceMember}=require('../tenant_authorization');
const {financeMemberAction}=require('../tenant_finance_member');
const {registryId}=require('../tenant_files');
const child='ST-2026-0001',other='ST-2026-0002',staff='EMP-2026-0001';
function fixture(role='parent'){
 const permission=role==='parent'?'parent_fees':'teacher_payroll';
 const records=new Map([
 ['schools/a',{status:'active'}],['school_links/u',{schoolId:'a'}],
 ['schools/a/members/u',{role,active:true}],
 ['schools/a/users/u',{role,active:true,email:'member@example.test',permissions:{[permission]:true},linkedStudentIds:[child],staffId:staff}],
 ['schools/a/students/'+child,{active:true,status:'admitted',fullName:'Child',details:{guardian:{email:'member@example.test'}}}],
 ['schools/a/students/'+other,{active:true,status:'admitted',details:{guardian:{email:'member@example.test'}}}],
 ['schools/a/staff/'+staff,{active:true,roleType:'teacher',email:'member@example.test'}],
 ]);
 const ref=path=>({path,collection:n=>ref(path+'/'+n),doc:n=>ref(path+'/'+n),where:(field,op,value)=>{assert.equal(op,'==');return {limit:n=>({path,field,value,n})};}});
 const queried=[];
 const db={collection:n=>ref(n),runTransaction:async fn=>fn({get:async r=>{
  if(r.field){queried.push(r);return {docs:[...records].filter(([p,d])=>p.startsWith(r.path+'/')&&p.slice(r.path.length+1).indexOf('/')===-1&&d[r.field]===r.value).slice(0,r.n).map(([p,d])=>({id:p.split('/').pop(),data:()=>d}))};}
  return {data:()=>records.get(r.path)};
 }})};
 const auth={verifyIdToken:async(token,revoked)=>{assert.equal(revoked,true);return {uid:'u',email_verified:true,email:'member@example.test'};}};
 return {records,queried,auth,db,token:'ok',schoolId:'a',role};
}
const call=async(f,b)=>financeMemberAction(await authorizeFinanceMember(f),b,f.role);
const fee=(studentId=child)=>({studentId,billId:'bill',category:'tuition',title:'Tuition',month:'2026-12',amountMinor:1000,paidMinor:500,status:'partial',currency:'PKR',generatedBy:'private-owner'});
test('parent receives own scoped bills, cash receipts and noncash advances without private fields',async()=>{
 const f=fixture(),p='schools/a/';
 f.records.set(p+'finance_fee_bills/bill',fee());
 f.records.set(p+'finance_fee_bills/other',{...fee(other),billId:'other'});
 f.records.set('schools/b/finance_fee_bills/bill',fee());
 f.records.set(p+'finance_ledger/r',{entryId:'r',studentId:child,sourceId:'bill',sourceType:'fee',direction:'credit',currency:'PKR',amountMinor:300,method:'Cash',createdBy:'secret',paymentRequest:{secret:true}});
 f.records.set(p+'finance_quick_payments/q',{studentId:child,summary:{studentId:child,allocations:[{billId:'bill',advanceMinor:300}]}});
 f.records.set(p+'finance_quick_reversal_links/q',{studentId:child,advanceAllocations:[{billId:'bill',amountMinor:100}]});
 f.records.set(p+'finance_student_advances/'+child,{studentId:child,balanceMinor:123});
 const r=await call(f,{action:'financeParentFees',studentId:child});
 assert.equal(r.rows.length,1);assert.equal(r.advanceMinor,123);
 assert.deepEqual(r.rows[0].receipts.map(x=>x.amountMinor).sort((a,b)=>a-b),[-100,300,300]);
 assert.equal(JSON.stringify(r).includes('secret'),false);assert.equal(JSON.stringify(r).includes('private-owner'),false);
 assert.ok(f.queried.every(q=>q.path.startsWith(p)&&q.value===child&&q.field==='studentId'));
});
test('parent cannot select another student or use teacher finance',async()=>{
 const f=fixture();
 await assert.rejects(call(f,{action:'financeParentFees',studentId:other}),{status:403});
 await assert.rejects(call(f,{action:'financeTeacherSalary'}),{status:403});
 f.records.set('schools/a/students/'+child,{active:true,status:'admitted',details:{guardian:{email:'changed@example.test'}}});
 await assert.rejects(call(f,{action:'financeParentFees',studentId:child}),{status:403});
});
test('finance permission, school link and activation are rechecked',async()=>{
 const f=fixture(),scope=await authorizeFinanceMember(f);
 const p=f.records.get('schools/a/users/u');p.permissions={parent_exams:true};
 await assert.rejects(financeMemberAction(scope,{action:'financeParentChildren'},'parent'),{status:403});
 p.permissions={parent_fees:true};f.records.set('school_links/u',{schoolId:'b'});
 await assert.rejects(financeMemberAction(scope,{action:'financeParentChildren'},'parent'),{status:403});
 f.records.set('school_links/u',{schoolId:'a'});f.records.set('schools/a',{status:'suspended'});
 await assert.rejects(financeMemberAction(scope,{action:'financeParentChildren'},'parent'),{status:403});
});
test('teacher salary is derived from verified staff link, not supplied identity',async()=>{
 const f=fixture('teacher'),p='schools/a/';
 f.records.set(p+'finance_salary_bills/s',{staffId:staff,billId:'s',month:'2026-12',category:'salary',currency:'PKR',amountMinor:1000,paidMinor:0,status:'unpaid'});
 f.records.set(p+'finance_salary_rates/'+staff,{staffId:staff,currency:'PKR',basicMinor:1000,allowanceMinor:100,bonusMinor:50,amountMinor:1150,notes:'confidential'});
 const r=await call(f,{action:'financeTeacherSalary'});assert.equal(r.rows.length,1);assert.equal(r.rate.amountMinor,1150);assert.equal(r.rate.notes,undefined);
 await assert.rejects(call(f,{action:'financeTeacherSalary',staffId:'EMP-2026-0002'}),{status:403});
 assert.ok(f.queried.every(q=>q.value===staff&&q.field==='staffId'));
});
test('invalid bills and unreconciled histories fail closed',async()=>{
 const f=fixture();f.records.set('schools/a/finance_fee_bills/bill',fee());
 await assert.rejects(call(f,{action:'financeParentFees',studentId:child}),{status:409});
 f.records.set('schools/a/finance_fee_bills/bill',{...fee(),paidMinor:0.5});
 await assert.rejects(call(f,{action:'financeParentFees',studentId:child}),{status:409});
});
test('concession response omits internal approval fields',async()=>{
 const f=fixture();f.records.set('schools/a/fee_concession_notices/n',{studentId:child,note:'Public',approvedBy:'private',reason:'private'});
 const r=await call(f,{action:'financeParentConcessions',studentId:child});
 assert.deepEqual(r.rows,[{id:'n',studentId:child,note:'Public'}]);
});

const logoVersion='00000000-0000-4000-8000-000000000001';
const printRequest={action:'financeParentConcessionPrint',studentId:child,noticeId:'ADJ-1'};
function printFixture(){
 const f=fixture(),root='schools/a/';
 f.records.set('schools/a',{status:'active',name:'Registered school A',phone:'123',ownerUid:'private-owner',billing:'private-billing'});
 f.records.set(root+'fee_concession_notices/ADJ-1',{studentId:child,studentName:'Child',amountMinor:100,noticeKind:'applied',payableBeforeMinor:500,payableAfterMinor:400,note:'Public',approvedBy:'private-approver'});
 const path=root+'branding/logo/'+logoVersion;
 const record={path,kind:'logo',assetId:'school',contentType:'image/png',bytes:100};
 f.records.set(root+'private_assets/logo_school',record);
 f.records.set(root+'file_registry/'+registryId(path),record);
 return {f,root,path,record};
}
test('exact concession print returns only verified child notice, public identity and logo version',async()=>{
 const {f}=printFixture();
 const r=await call(f,printRequest);
 assert.deepEqual(r.branding,{name:'Registered school A',phone:'123'});
 assert.equal(r.row.studentId,child);assert.equal(r.row.id,'ADJ-1');assert.equal(r.row.approvedBy,undefined);
 assert.equal(r.logoVersion,logoVersion);assert.equal(r.path,undefined);assert.equal(f.queried.length,0);
});
test('concession print and logo cannot be used for other notices or children',async()=>{
 const {f,root}=printFixture();
 f.records.set(root+'fee_concession_notices/ADJ-other',{studentId:other,amountMinor:100});
 await assert.rejects(call(f,{...printRequest,noticeId:'ADJ-other'}),{status:404});
 await assert.rejects(call(f,{...printRequest,studentId:other}),{status:403});
 await assert.rejects(call(f,{...printRequest,noticeId:'../ADJ-1'}),{status:400});
 f.records.set('schools/b/fee_concession_notices/ADJ-cross',{studentId:child,amountMinor:100});
 await assert.rejects(call(f,{...printRequest,noticeId:'ADJ-cross'}),{status:404});
 const scope=await authorizeFinanceMember(f);
 f.records.get(root+'users/u').linkedStudentIds=[];
 await assert.rejects(financeMemberAction(scope,{...printRequest,logoVersion},'parent',{logoOnly:true}),{status:403});
});
test('logo access requires exact current registered version and never accepts arbitrary path',async()=>{
 const {f,root,path,record}=printFixture(),scope=await authorizeFinanceMember(f);
 const request={...printRequest,logoVersion,path:'schools/b/branding/logo/other'};
 assert.deepEqual(await financeMemberAction(scope,request,'parent',{logoOnly:true}),{path,contentType:'image/png',bytes:100});
 await assert.rejects(financeMemberAction(scope,{...request,logoVersion:'stale'},'parent',{logoOnly:true}),{status:404});
 f.records.set(root+'private_assets/logo_school',{...record,path:path.replace('/a/','/b/')});
 await assert.rejects(call(f,printRequest),{status:409});
 f.records.delete(root+'private_assets/logo_school');
 assert.equal((await call(f,printRequest)).logoVersion,'');
 await assert.rejects(financeMemberAction(scope,request,'parent',{logoOnly:true}),{status:404});
});
test('concession logo worker authorizes exact notice before R2 and cannot use supplied path',async t=>{
 const worker=(await import('../../cloudflare-tenant-files/worker.mjs')).default;
 let denied=true,reads=0;
 const path='schools/a/branding/logo/'+logoVersion;
 t.mock.method(globalThis,'fetch',async(url,init)=>{
  assert.match(url,/tenantFileAuthorization$/);
  const b=JSON.parse(init.body);
  assert.deepEqual(b,{action:'financeConcessionLogo',schoolId:'a',studentId:child,noticeId:'ADJ-1',logoVersion});
  return denied?Response.json({error:'Denied'},{status:403}):Response.json({path,contentType:'image/png',bytes:100});
 });
 const env={FILES:{get:async p=>{assert.equal(p,path);reads++;return {size:100,body:new Uint8Array(100)};}}};
 const url='https://example.test/v1/branding/concession-logo?schoolId=a&studentId='+child+'&noticeId=ADJ-1&version='+logoVersion+'&path=schools/b/secret';
 const request=()=>new Request(url,{headers:{Authorization:'Bearer token'}});
 assert.equal((await worker.fetch(request(),env)).status,403);assert.equal(reads,0);
 denied=false;const response=await worker.fetch(request(),env);
 assert.equal(response.status,200);assert.equal(response.headers.get('Cache-Control'),'private, no-store');assert.equal(reads,1);
});
