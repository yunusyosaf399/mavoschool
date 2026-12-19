import test from 'node:test';
import assert from 'node:assert/strict';
import {adminRole,adminStages,nextAdminStage,stageSettings,collectAdminTasks,ledgerSummary,reviewerAllowed} from '../src/admin-tasks.js';
import {normalizedSettings,collect} from '../src/index.js';
const today='2026-12-03',row=(id,data)=>({id,data});
const config=categories=>normalizedSettings({enabled:true,categories});
const active=role=>({role,active:true});
async function notices(db,role,categories,stage='all',u=active(role)){
 const out=[];await collectAdminTasks(db,'uid',u,role,config(categories),today,'interval',(...args)=>out.push(args),stage);return out;
}
test('administrator role ceilings and stage order are explicit',()=>{
 assert.equal(adminRole('fake',active('owner'),'owner'),'');
 assert.equal(adminRole('uid',active('accountant'),'owner'),'');
 assert.equal(adminRole('uid',active('it_admin'),'owner'),'');
 assert.equal(adminRole('uid',{...active('principal'),removed:true},'owner'),'');
 const s=config({feeDue:true,absence:true,examReminder:true,lowStock:true,contractExpiry:true,syllabusDeadline:true});
 assert.deepEqual(adminStages('owner',active('owner'),s),['finance','attendance','exams','operations','approvals','syllabus']);
 assert.deepEqual(adminStages('principal',{...active('principal'),permissions:{principal_exams:false,principal_syllabus:false}},s),['finance','attendance','operations','approvals']);
 assert.deepEqual(adminStages('examiner',active('examiner'),s),['exams']);
 assert.deepEqual(adminStages('inventory_manager',active('inventory_manager'),s),['operations']);
 assert.equal(nextAdminStage(['finance','exams','approvals'],'finance'),'exams');
 assert.equal(nextAdminStage(['exams','approvals'],'attendance'),'exams');
 assert.equal(nextAdminStage(['finance'],'finance'),null);
 assert.equal(stageSettings(s,'finance').categories.absence,false);
});
test('finance counts only actual matching ledger flows and uses same-read-time liability sums',async()=>{
 const entries=[row('f',{createdAt:'2026-12-02T08:00:00.000Z',sourceType:'fee',direction:'credit',currency:'PKR',amountMinor:123400}),
 row('s',{createdAt:'2026-12-02T08:00:00.000Z',sourceType:'salary',direction:'debit',currency:'PKR',amountMinor:50000}),
 row('x',{createdAt:'2026-12-02T08:00:00.000Z',sourceType:'expense',direction:'debit',currency:'PKR',amountMinor:990000})];
 assert.deepEqual(ledgerSummary(entries),{fee:123400,feeCount:1,salary:50000,salaryCount:1});
 const db={query:async c=>{assert.equal(c,'finance_ledger');return entries;},sum:async(c,f,time)=>{
  if(f==='amountMinor'){assert.equal(time,undefined);return {total:1000000,readTime:'snapshot'};}
  assert.equal(time,'snapshot');return {total:600000,readTime:time};
 }};
 const n=await notices(db,'owner',{feeDue:true,feeOverdue:true,salaryGenerated:true,salaryPaid:true},'finance');
 assert.deepEqual(n.map(x=>x[0]),['adminFeeCollections','adminSalaryPayments','adminFeeOutstanding','adminSalaryLiability']);
 assert.match(n[0][4],/PKR 1234.00/);assert.match(n[2][4],/PKR 4000.00/);
 assert.deepEqual(await notices(null,'examiner',{feeDue:true,salaryPaid:true},'finance'),[]);
});
test('approval summaries exclude self, IT corrections for principal, disabled academic scope, and private reason',async()=>{
 const rows=[row('a',{status:'pending',requester:'teacher',requesterRole:'teacher',path:'attendance_days/a/marks/b',reason:'PRIVATE'}),
 row('b',{status:'pending',requester:'teacher',requesterRole:'teacher',path:'examinations/a/marks/b'}),
 row('c',{status:'pending',requester:'it',requesterRole:'it_admin',path:'students/a'}),
 row('d',{status:'pending',requester:'uid',requesterRole:'teacher',path:'attendance_days/a/marks/b'})];
 const db={query:async c=>{assert.equal(c,'school_change_requests');return rows;},count:async()=>2};
 const n=await notices(db,'principal',{},'approvals',{...active('principal'),permissions:{principal_exams:false}});
 assert.match(n[0][4],/^1 change/);assert.match(n[1][4],/^2 student/);assert.doesNotMatch(JSON.stringify(n),/PRIVATE/);
 assert.equal(reviewerAllowed('principal',active('principal'),'uid',rows[2].data),false);
 const owner=await notices(db,'owner',{},'approvals');assert.match(owner[0][4],/^3 change/);
});
test('stock details are department-scoped and archived items excluded',async()=>{
 const db={query:async()=>[row('a',{name:'Juice',department:'canteen',stockQty:0,reorderPoint:2,active:true}),
 row('b',{name:'Notebook',department:'stationery',stockQty:1,reorderPoint:2,active:true}),
 row('c',{name:'Archived',department:'canteen',stockQty:0,reorderPoint:2,active:true,archived:true})]};
 const n=await notices(db,'canteen_seller',{lowStock:true},'operations');
 assert.equal(n.length,1);assert.match(n[0][4],/Juice/);assert.doesNotMatch(JSON.stringify(n),/Notebook|Archived/);
 assert.deepEqual(await notices(db,'principal',{lowStock:true},'operations'),[]);
});
test('administrative attendance verifies each expected mark on last scheduled open day',async()=>{
 const db={get:async()=>null,query:async(c)=>({
 academic_years:[row('year',{start:'2026-01-01',end:'2026-12-31'})],
 closures:[],timetable:[row('p',{classId:'c',weekday:3,startMinute:540,endMinute:600})],
 classes:[row('c',{name:'Grade 5',active:true}),row('d',{name:'Other',active:true})],
 students:[row('a',{classId:'c',active:true}),row('b',{classId:'c',active:true}),row('z',{classId:'d',active:true}),row('draft',{classId:'c',active:true,status:'draft'})]
 }[c]),batchGet:async paths=>{assert.equal(paths.length,2);return new Map([['attendance_days/c_20261202/marks/a',{classId:'c',date:'2026-12-02',studentId:'a',status:'leave'}]]);}};
 const n=await notices(db,'owner',{absence:true},'attendance');assert.equal(n.length,1);assert.match(n[0][4],/1 classes; 1 unmarked students.*Grade 5/);
});
test('examiner reviews submitted results and past draft papers only in valid active terms',async()=>{
 const base={active:true,examDate:'2026-12-02',title:'Maths'};
 const db={query:async()=>[row('a',{...base,resultStatus:'draft'}),row('b',{...base,resultStatus:'submitted'}),row('c',{...base,resultStatus:'released'}),row('d',{...base,resultStatus:'submitted',cycleId:'closed'}),row('e',{...base,examDate:today,resultStatus:'draft'})],
 batchGet:async()=>new Map([['exam_term_cycles/closed',{status:'closed'}]])};
 const n=await notices(db,'examiner',{examReminder:true,resultReleased:true,examPublished:true},'exams');
 assert.deepEqual(n.map(x=>x[0]),['adminMarksPending','adminResultsReview','adminExamSchedule']);
 assert.match(n[1][4],/^1 submitted/);
 assert.deepEqual(await notices(null,'principal',{examReminder:true},'exams',{...active('principal'),permissions:{principal_exams:false}}),[]);
});
test('real collect denies spoofed owner and produces priority administrator notice',async()=>{
 const db={query:async()=>[],count:async()=>2};
 assert.deepEqual(await collect(null,{id:'fake',data:active('owner')},'owner',config({}),today),[]);
 const n=await collect(db,{id:'owner',data:active('owner')},'owner',config({}),today,'approvals');
 assert.equal(n.length,1);assert.equal(n[0].category,'adminLeavePending');assert.equal(n[0].priority,'high');
});
