'use strict';
const {test}=require('node:test');
const assert=require('node:assert/strict');
const {academicAction}=require('../tenant_academic');
const {financeAction}=require('../tenant_finance');
const {salaryAction}=require('../tenant_salary');
const {expenseAction}=require('../tenant_expenses');
const {cashbookRecorders}=require('../tenant_cashbook');
const {tenantQuickPay}=require('../tenant_quick_pay');
const {tenantAdjustmentAction}=require('../tenant_fee_adjustments');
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



test('monthly fee generation is deterministic, uses live class rates and does not create cash entries',async()=>{
 const f=fixture(),sid='ST-2026-0001',month=new Date(Date.now()+5*3600000).toISOString().slice(0,7);
 f.seed('students/'+sid,{fullName:'Student',active:true,status:'admitted',classId:'c'});
 const act=(action,b={})=>financeAction(f.scope,{action,...b});
 await act('financeSetTuition',{classId:'c',amountMinor:50000,expectedUpdatedAt:null});
 await assert.rejects(act('financeSetTuition',{classId:'c',amountMinor:60000,expectedUpdatedAt:null}),{status:409});
 await act('financeSetTransport',{studentIds:[sid],amountMinor:10000});
 const args={studentIds:[sid],month,tuition:true,transport:true};
 assert.equal((await act('financeGenerateFees',args)).created,2);
 assert.equal((await act('financeGenerateFees',args)).existing,2);
 const key='FEE-'+month.replace('-','')+'-tuition-'+sid;
 assert.equal(f.get('finance_fee_bills/'+key).amountMinor,50000);
 assert(!f.writes.some(p=>p.includes('/finance_ledger/')));
 f.m.set('schools/b/students/foreign',{active:true,status:'admitted',classId:'c'});
 await assert.rejects(act('financeGenerateFees',{...args,studentIds:['foreign']}),{status:409});
 assert(f.writes.every(p=>p.startsWith(f.root)));
});
test('partial fee payments are atomic, idempotent and reject stale balances and overpayments',async()=>{
 const f=fixture(),sid='ST-2026-0001',month=new Date(Date.now()+5*3600000).toISOString().slice(0,7),act=(action,b={})=>financeAction(f.scope,{action,...b});
 f.seed('students/'+sid,{fullName:'Student',active:true,status:'admitted',classId:'c'});
 const args={studentIds:[sid],month,category:'Examination Fee',amountMinor:10000,groupId:'g',description:''};
 await act('financeOneTimeFees',args);assert.equal((await act('financeOneTimeFees',args)).existing,1);
 await assert.rejects(act('financeOneTimeFees',{...args,description:'Changed'}),{status:409});
 await assert.rejects(act('financeOneTimeFees',{...args,studentIds:[sid,'another']}),{status:409});
 const billId='ONE-g-'+sid,pay={billId,paymentId:'r1',amountMinor:4000,expectedPaidMinor:0,expectedAmountMinor:10000,method:'Cash'};
 await act('financeCollectFee',pay);assert.equal((await act('financeCollectFee',pay)).existing,true);
 assert.equal(f.get('finance_fee_bills/'+billId).paidMinor,4000);
 assert.equal(f.get('finance_ledger/r1').amountMinor,4000);
 await assert.rejects(act('financeCollectFee',{...pay,paymentId:'r2'}),{status:409});
 await assert.rejects(act('financeCollectFee',{...pay,paymentId:'r2',expectedPaidMinor:4000,expectedAmountMinor:11000}),{status:409});
 await assert.rejects(act('financeCollectFee',{...pay,paymentId:'r2',expectedPaidMinor:4000,amountMinor:6001}),{status:409});
 await act('financeCollectFee',{...pay,paymentId:'r2',expectedPaidMinor:4000,amountMinor:6000});
 assert.equal(f.get('finance_fee_bills/'+billId).status,'paid');
 await assert.rejects(act('financeCollectFee',{...pay,amountMinor:1}),{status:409});
 await assert.rejects(directoryAction(f.scope,{action:'financeCollectFee'},()=>null),{status:403});
});
test('recurring scholarship reduces generated obligation without cash entry',async()=>{
 const f=fixture(),sid='ST-2026-0001',month=new Date(Date.now()+5*3600000).toISOString().slice(0,7),key=Number(month.replace('-','')),act=(action,b={})=>financeAction(f.scope,{action,...b});
 f.seed('students/'+sid,{fullName:'Student',active:true,status:'admitted',classId:'c'});
 await act('financeSetTuition',{classId:'c',amountMinor:10001,expectedUpdatedAt:null});
 f.seed('finance_recurring_scholarships/'+sid+'_tuition',{studentId:sid,category:'tuition',current:{id:'s',from:key,to:key,bps:5000,note:'Half'},previous:{id:'',from:0,to:0}});
 await act('financeGenerateFees',{studentIds:[sid],month,tuition:true,transport:false});
 const b=f.get('finance_fee_bills/FEE-'+month.replace('-','')+'-tuition-'+sid);
 assert.equal(b.originalAmountMinor,10001);assert.equal(b.adjustmentMinor,5001);assert.equal(b.amountMinor,5000);
 assert(!f.writes.some(p=>p.includes('/finance_ledger/')));
});

test('approved concession updates only unpaid obligation, publishes notice and reverses without cash movement',async()=>{
 const f=fixture(),sid='ST-2026-0001',month=new Date(Date.now()+5*3600000).toISOString().slice(0,7);
 f.seed('students/'+sid,{fullName:'Student',active:true,status:'admitted',classId:'c'});
 const act=(action,b={})=>financeAction(f.scope,{action,...b}),adj=(action,b={})=>tenantAdjustmentAction(f.scope,{action,...b});
 await act('financeOneTimeFees',{studentIds:[sid],month,category:'Examination Fee',amountMinor:10000,groupId:'g'});
 const billId='ONE-g-'+sid;
 await adj('feeAdjustmentRequest',{id:'a1',studentId:sid,billId,type:'concession',mode:'fixed',value:3000,expectedAmountMinor:10000,expectedPaidMinor:0,expectedAdjustmentMinor:0,reason:'Confidential reason',parentNote:'Approved reduction'});
 await adj('feeAdjustmentDecide',{id:'a1',revision:0,confirmed:true,decision:'approve',note:'Owner approved'});
 assert.equal(f.get('finance_fee_bills/'+billId).amountMinor,7000);
 assert.equal(f.get('finance_fee_bills/'+billId).adjustmentMinor,3000);
 const notice=(await adj('feeConcessionList',{studentId:sid})).rows[0];
 assert.equal(notice.payableAfterMinor,7000);assert.equal(notice.reason,undefined);
 await adj('feeAdjustmentReverse',{id:'a1',revision:1,confirmed:true,note:'Owner reversed',parentNote:'Reduction reversed'});
 assert.equal(f.get('finance_fee_bills/'+billId).amountMinor,10000);
 assert.equal((await adj('feeConcessionList',{studentId:sid})).rows.length,2);
 assert(!f.writes.some(p=>p.includes('/finance_ledger/')));
 assert(f.writes.every(p=>p.startsWith(f.root)));
});
test('recurring scholarship approval feeds original monthly generator and stop preserves current month',async()=>{
 const f=fixture(),sid='ST-2026-0001',month=new Date(Date.now()+5*3600000).toISOString().slice(0,7);
 f.seed('students/'+sid,{fullName:'Student',active:true,status:'admitted',classId:'c'});
 const act=(action,b={})=>financeAction(f.scope,{action,...b}),adj=(action,b={})=>tenantAdjustmentAction(f.scope,{action,...b});
 await act('financeSetTuition',{classId:'c',amountMinor:10000,expectedUpdatedAt:null});
 await adj('feeAdjustmentRequest',{id:'sch',studentId:sid,recurring:true,category:'tuition',value:2500,startMonth:month,reason:'Confidential reason',parentNote:'Monthly scholarship'});
 await adj('feeAdjustmentDecide',{id:'sch',revision:0,confirmed:true,decision:'approve',note:'Owner approved'});
 await act('financeGenerateFees',{studentIds:[sid],month,tuition:true,transport:false});
 const billId='FEE-'+month.replace('-','')+'-tuition-'+sid;
 assert.equal(f.get('finance_fee_bills/'+billId).amountMinor,7500);
 await adj('feeAdjustmentReverse',{id:'sch',revision:1,confirmed:true,note:'Stop future months'});
 assert.equal(f.get('finance_recurring_scholarships/'+sid+'_tuition').current.to,Number(month.replace('-','')));
 assert.equal(f.get('finance_fee_bills/'+billId).amountMinor,7500);
 assert(!f.writes.some(p=>p.includes('/finance_ledger/')));
});

test('Quick Pay deposits and reuses advance exactly once while retaining allocation receipts',async()=>{
 const f=fixture(),sid='ST-2026-0001',month=new Date(Date.now()+5*3600000).toISOString().slice(0,7);
 f.seed('students/'+sid,{fullName:'Student',active:true,status:'admitted',classId:'c'});
 await financeAction(f.scope,{action:'financeOneTimeFees',studentIds:[sid],month,category:'Examination Fee',amountMinor:10000,groupId:'g'});
 const billId='ONE-g-'+sid;
 const pay=(b)=>tenantQuickPay(f.scope,{action:'quickPay',studentId:sid,method:'Cash',payerName:'Guardian',reference:'',notes:'',...b});
 const deposit={paymentId:'AAAAAAAAAAAAAAAAAAAA',cashMinor:12000,expectedAdvanceMinor:0,useAdvance:false,saveAdvance:true,allocations:[]};
 await pay(deposit);await pay(deposit);
 assert.equal(f.get('finance_student_advances/'+sid).balanceMinor,12000);
 const apply={paymentId:'BBBBBBBBBBBBBBBBBBBB',cashMinor:0,expectedAdvanceMinor:12000,useAdvance:true,saveAdvance:false,allocations:[{billId,amountMinor:10000,expectedPaidMinor:0,expectedTotalMinor:10000}]};
 const result=await pay(apply);assert.equal(result.advanceUsedMinor,10000);
 assert.deepEqual(await pay(apply),result);
 assert.equal(f.get('finance_fee_bills/'+billId).paidMinor,10000);
 assert.equal(f.get('finance_student_advances/'+sid).balanceMinor,2000);
 assert.equal(f.get('finance_ledger/AAAAAAAAAAAAAAAAAAAA_advance').amountMinor,12000);
 assert.equal(f.writes.filter(p=>p.includes('/finance_ledger/')).length,1);
 await assert.rejects(pay({...apply,paymentId:'CCCCCCCCCCCCCCCCCCCC'}),{status:409});
 await assert.rejects(pay({...deposit,cashMinor:12001}),{status:409});
 assert(f.writes.every(p=>p.startsWith(f.root)));
});

test('salary setup is versioned and monthly bills snapshot rates without recording cash',async()=>{
 const f=fixture(),sid='EMP-2026-0001',month=new Date(Date.now()+5*3600000).toISOString().slice(0,7);
 f.seed('staff/'+sid,{fullName:'Teacher',active:true,roleType:'teacher'});
 const act=(action,b={})=>salaryAction(f.scope,{action,...b});
 const rate={staffId:sid,basicMinor:100000,allowanceMinor:20000,bonusMinor:5000,notes:'Monthly',expectedUpdatedAt:null};
 await act('financeSetSalary',rate);
 await assert.rejects(act('financeSetSalary',rate),{status:409});
 const args={month,staffIds:[sid]};
 assert.equal((await act('financeGenerateSalaries',args)).created,1);
 await act('financeSetSalary',{...rate,basicMinor:200000,expectedUpdatedAt:version(f.get('finance_salary_rates/'+sid).updatedAt)});
 assert.equal((await act('financeGenerateSalaries',args)).existing,1);
 assert.equal(f.get('finance_salary_bills/SAL-'+month.replace('-','')+'-'+sid).amountMinor,125000);
 assert(!f.writes.some(p=>p.includes('/finance_ledger/')));
 f.m.set('schools/b/staff/foreign',{active:true,roleType:'teacher'});
 await assert.rejects(act('financeGenerateSalaries',{month,staffIds:['foreign']}),{status:409});
 assert(f.writes.every(p=>p.startsWith(f.root)));
});
test('oldest salary allocation is atomic and idempotent and rejects stale totals',async()=>{
 const f=fixture(),sid='EMP-2026-0001';
 f.seed('staff/'+sid,{fullName:'Teacher',active:false,roleType:'teacher'});
 for(const [billId,month] of [['old','2025-01'],['new','2025-02']])f.seed('finance_salary_bills/'+billId,{billId,staffId:sid,staffName:'Teacher',category:'salary',currency:'PKR',month,amountMinor:10000,paidMinor:0,status:'unpaid'});
 const act=(b)=>salaryAction(f.scope,{action:'payEmployeeSalary',staffId:sid,method:'Cash',...b});
 const pay={paymentId:'AAAAAAAAAAAAAAAAAAAA',amountMinor:15000,expected:[{billId:'old',amountMinor:10000,paidMinor:0,totalMinor:10000},{billId:'new',amountMinor:5000,paidMinor:0,totalMinor:10000}]};
 await assert.rejects(act({...pay,expected:[...pay.expected].reverse()}),{status:409});
 assert.equal((await act(pay)).receiptId,pay.paymentId);await act(pay);
 assert.equal(f.get('finance_salary_bills/old').status,'paid');
 assert.equal(f.get('finance_salary_bills/new').paidMinor,5000);
 assert.equal(f.get('finance_ledger/'+pay.paymentId).direction,'debit');
 assert.equal(f.get('finance_ledger/'+pay.paymentId+'_1').amountMinor,5000);
 assert.equal(f.writes.filter(p=>p.includes('/finance_ledger/')).length,2);
 await assert.rejects(act({...pay,paymentId:'BBBBBBBBBBBBBBBBBBBB'}),{status:409});
 await assert.rejects(act({...pay,amountMinor:15001}),{status:409});
 await assert.rejects(directoryAction(f.scope,{action:'payEmployeeSalary'},()=>null),{status:403});
});

test('monthly expense generation snapshots plans, disables future bills and never creates a debit',async()=>{
 const f=fixture(),act=(action,b={})=>expenseAction(f.scope,{action,...b}),month=new Date(Date.now()+5*3600000).toISOString().slice(0,7);
 const plan={operationId:'rent',name:'Rent',category:'Building',subcategory:'Building Rent',amountMinor:100000,description:'',scheduleDay:1,automaticEnabled:false};
 await act('expenseCreatePlan',plan);await act('expenseCreatePlan',plan);
 await assert.rejects(act('expenseCreatePlan',{...plan,amountMinor:100001}),{status:409});
 await assert.rejects(act('expenseCreatePlan',{...plan,operationId:'auto',automaticEnabled:true}),{status:400});
 assert.equal((await act('expenseGenerate',{month,planIds:['rent']})).created,1);
 assert.equal((await act('expenseGenerate',{month,planIds:['rent']})).existing,1);
 await act('expenseDisablePlan',{planId:'rent',expectedUpdatedAt:version(f.get('finance_recurring_plans/rent').updatedAt)});
 assert.equal(f.get('finance_recurring_plans/rent').active,false);
 assert.equal(f.get('finance_recurring_bills/EXP-'+month.replace('-','')+'-rent').amountMinor,100000);
 assert(!f.writes.some(p=>p.includes('/finance_ledger/')));
 f.m.set('schools/b/finance_recurring_plans/foreign',{...plan,active:true,planId:'foreign',currency:'PKR'});
 await assert.rejects(act('expenseGenerate',{month,planIds:['foreign']}),{status:409});
 assert(f.writes.every(p=>p.startsWith(f.root)));
});
test('one-time, partial and direct expenses record exact debits with idempotent retries',async()=>{
 const f=fixture(),act=(action,b={})=>expenseAction(f.scope,{action,...b});
 const details={name:'Power bill',category:'Utilities',subcategory:'Electricity',description:'December',amountMinor:10000};
 await act('expenseCreateBill',{...details,operationId:'bill'});await act('expenseCreateBill',{...details,operationId:'bill'});
 assert(!f.writes.some(p=>p.includes('/finance_ledger/')));
 const pay={billId:'bill',operationId:'p1',amountMinor:4000,expectedPaidMinor:0,expectedAmountMinor:10000,method:'Cash'};
 await act('expensePayBill',pay);await act('expensePayBill',pay);
 assert.equal(f.get('finance_recurring_bills/bill').paidMinor,4000);
 assert.equal(f.get('finance_ledger/p1').direction,'debit');
 await assert.rejects(act('expensePayBill',{...pay,operationId:'p2'}),{status:409});
 await assert.rejects(act('expensePayBill',{...pay,operationId:'p2',expectedPaidMinor:4000,amountMinor:6001}),{status:409});
 await act('expensePayBill',{...pay,operationId:'p2',expectedPaidMinor:4000,amountMinor:6000});
 assert.equal(f.get('finance_recurring_bills/bill').status,'paid');
 await act('expenseDirectPayment',{...details,operationId:'direct',method:'Cash'});
 await act('expenseDirectPayment',{...details,operationId:'direct',method:'Cash'});
 assert.equal(f.get('finance_ledger/direct').sourceType,'direct_expense');
 assert.equal(f.writes.filter(p=>p.includes('/finance_ledger/')).length,3);
 await assert.rejects(directoryAction(f.scope,{action:'expenseDirectPayment'},()=>null),{status:403});
});

test('cashbook recorder lookup exposes only names and roles of actors from this school ledger',async()=>{
 const f=fixture();
 f.seed('finance_ledger/receipt',{entryId:'receipt',createdBy:'owner-a'});
 f.seed('users/owner-a',{fullName:'School Owner',email:'private@example.test',role:'owner'});
 f.seed('members/owner-a',{role:'owner'});
 f.m.set('schools/b/finance_ledger/foreign',{entryId:'foreign',createdBy:'foreign'});
 f.m.set('schools/b/users/foreign',{fullName:'Other School',role:'owner'});
 assert.deepEqual((await cashbookRecorders(f.scope,{entryIds:['receipt','foreign']})).rows,[{uid:'owner-a',name:'School Owner',role:'owner'}]);
 await assert.rejects(cashbookRecorders(f.scope,{entryIds:['../receipt']}),{status:400});
});
