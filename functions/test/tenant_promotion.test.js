'use strict';
const {test}=require('node:test');
const assert=require('node:assert/strict');
const {Timestamp}=require('firebase-admin/firestore');
const {promoteStudent}=require('../tenant_promotion');
const {directoryAction}=require('../tenant_directory');
const {yearClosingAction}=require('../tenant_year_closing');
function fixture(){
 const id='ST-2026-0001',prefix='schools/a/',records=new Map(),writes=[];
 const ref=path=>({path,id:path.split('/').at(-1),collection:n=>query(path+'/'+n),doc:n=>ref(path+'/'+n)});
 const query=(path,filters=[],cap=Infinity)=>({...ref(path),q:true,filters,cap,where:(k,op,v)=>query(path,[...filters,[k,v]],cap),limit:n=>query(path,filters,n)});
 const snap=r=>({id:r.id,ref:r,data:()=>records.get(r.path)});
 const tx={get:async r=>r.q?{docs:[...records.keys()].filter(p=>p.startsWith(r.path+'/')&&p.slice(r.path.length+1).split('/').length===1&&r.filters.every(([k,v])=>records.get(p)[k]===v)).slice(0,r.cap).map(p=>snap(ref(p)))}:snap(r),create:(r,d)=>{assert(!records.has(r.path));writes.push(r.path);records.set(r.path,d);},update:(r,d)=>{writes.push(r.path);records.set(r.path,{...records.get(r.path),...d});},set:(r,d,o)=>{writes.push(r.path);records.set(r.path,o?.merge?{...records.get(r.path),...d}:d);}};
 const scope={uid:'owner-a',schoolId:'a',runTransaction:async fn=>fn(tx,ref('schools/a'))};
 const seed=(p,d)=>records.set(prefix+p,d),date=Timestamp.fromDate(new Date('2026-01-01T00:00:00Z'));
 seed('students/'+id,{admissionNo:id,rollNo:'10000',fullName:'Student A',guardianName:'Guardian',active:true,status:'admitted',classId:'one',details:{academic:{classId:'one',academicYear:'2025-2026'},student:{firstName:'Student'}},enrollmentStartedAt:date});
 seed('classes/one',{name:'One',active:true});seed('classes/two',{name:'Two',active:true});
 const b={studentId:id,fromClass:'one',toClass:'two',academicYear:'2026-2027',term:'Annual',operationId:'op-1'};
 return {scope,b,records,writes,prefix,seed,date,id};
}
test('promotion preserves identity and links original school records only',async()=>{
 const f=fixture(),{scope,b,seed,date,id,records,prefix,writes}=f;
 seed('attendance_days/day-a',{classId:'one'});
 seed('attendance_days/day-a/marks/'+id,{studentId:id,classId:'one',date:'2026-01-02',status:'present'});
 seed('examinations/ex-a',{classId:'one',examDate:'2026-01-02',rosterSnapshot:{[id]:{}}});
 seed('examinations/ex-a/marks/'+id,{studentId:id,classId:'one',score:40});
 seed('finance_fee_bills/bill-a',{studentId:id,classId:'one',createdAt:date,amountMinor:1000});
 seed('finance_ledger/pay-a',{studentId:id,sourceType:'fee',sourceId:'bill-a',amountMinor:1000});
 seed('classwork/work-a',{classId:'one',title:'Homework',createdAt:date});
 seed('academic_years/old',{title:'2025-2026',status:'archived'});
 seed('academic_years/new',{title:'2026-2027',status:'active'});
 seed('syllabus_classes/one/years/old/plans/math',{published:true,subject:'Math',topics:[]});
 records.set('schools/b/finance_fee_bills/bill-b',{studentId:id,classId:'one',createdAt:date});
 const result=await promoteStudent(scope,b),h=records.get(prefix+'student_enrollment_history/'+result.id);
 assert.deepEqual(h.records,{attendance:['attendance_days/day-a/marks/'+id],exams:['examinations/ex-a/marks/'+id],papers:['examinations/ex-a'],fees:['finance_fee_bills/bill-a'],receipts:['finance_ledger/pay-a']});
 assert.equal(h.syllabusCount,1);assert.equal(h.classworkCount,1);
 assert.equal(records.get(prefix+'students/'+id).rollNo,'10000');
 assert.equal(records.get(prefix+'students/'+id).classId,'two');
 assert.equal(records.get(prefix+'class_rosters/one/students/'+id).active,false);
 assert.equal(records.get(prefix+'class_rosters/two/students/'+id).active,true);
 assert(writes.every(p=>p.startsWith(prefix)&&!/^schools\/a\/(attendance_days|examinations|finance_fee_bills|finance_ledger)\//.test(p)));
 const count=writes.length;assert.equal((await promoteStudent(scope,b)).alreadyCompleted,true);assert.equal(writes.length,count);
 await assert.rejects(promoteStudent(scope,{...b,term:'Term 1'}),{status:409});
});
test('foreign destination, inactive destination and pending exit fail closed',async()=>{
 const f=fixture();f.records.delete(f.prefix+'classes/two');f.records.set('schools/b/classes/two',{active:true});
 await assert.rejects(promoteStudent(f.scope,f.b),{status:409});assert.equal(f.writes.length,0);
 f.seed('classes/two',{active:false});await assert.rejects(promoteStudent(f.scope,f.b),{status:409});assert.equal(f.writes.length,0);
 f.seed('classes/two',{active:true});f.seed('student_exit_clearances/'+f.id,{state:'pending'});
 await assert.rejects(promoteStudent(f.scope,f.b),{status:409});assert.equal(f.writes.length,0);
});
test('closing or invalid session cannot use standard promotion',async()=>{
 const f=fixture();await assert.rejects(promoteStudent(f.scope,{...f.b,sourceYearId:'old'}),{status:400});
 f.seed('academic_years/old',{title:'2025-2026',status:'active'});
 await assert.rejects(promoteStudent(f.scope,f.b),{status:409});assert.equal(f.writes.length,0);
});
test('promotion API remains disabled until explicit deployment configuration',async()=>{
 const f=fixture();await assert.rejects(directoryAction(f.scope,{...f.b,action:'directoryPromoteStudent'},()=>Timestamp.now()),{status:403});assert.equal(f.writes.length,0);
});

function closingFixture(){
 const f=fixture(),{seed,id}=f;
 seed('academic_years/old',{title:'2025-2026',status:'active',start:'2025-04-01',end:'2026-03-31'});
 seed('academic_years/new',{title:'2026-2027',status:'planning',start:'2026-04-01',end:'2027-03-31'});
 seed('exam_term_cycles/2025_final',{academicYear:2025,category:'Final Term',status:'closed',paperIds:['paper'],releasedPaperIds:['paper'],plannedClassIds:['one'],classIds:['one']});
 seed('examinations/paper',{classId:'one',examDate:'2026-03-01',resultStatus:'released',expectedStudentIds:[id],markedStudentIds:[id],rosterSnapshot:{[id]:{}}});
 return {...f,closing:{...f.b,sourceYearId:'old',targetYearId:'new'},request:{action:'academicYearClosingPreview',sourceYearId:'old',targetYearId:'new'}};
}
test('year closing previews pending placements then finalizes atomically after repetition',async()=>{
 const f=closingFixture(),{scope,request,records,prefix,writes,id}=f;
 let report=await yearClosingAction(scope,request);
 assert.equal(report.ready,false);assert.equal(report.pendingCount,1);assert.equal(writes.length,0);
 await assert.rejects(yearClosingAction(scope,{...request,action:'academicYearClosingFinalize',confirm:true}),{status:409});
 const result=await promoteStudent(scope,{...f.closing,toClass:'one'});
 const history=records.get(prefix+'student_enrollment_history/'+result.id);
 assert.equal(history.decision,'repeat');assert.equal(history.closingSourceId,'old');
 assert.equal(records.get(prefix+'class_rosters/one/students/'+id).active,true);
 report=await yearClosingAction(scope,request);assert.equal(report.ready,true);assert.equal(report.moved,1);
 await assert.rejects(yearClosingAction(scope,{...request,action:'academicYearClosingFinalize'}),{status:409});
 const closed=await yearClosingAction(scope,{...request,action:'academicYearClosingFinalize',confirm:true});
 assert.equal(closed.closed,true);assert.equal(records.get(prefix+'academic_years/old').status,'archived');assert.equal(records.get(prefix+'academic_years/new').status,'active');
 assert.equal(records.get(prefix+'academic_year_control/current').revision,1);
 const count=writes.length;assert.equal((await yearClosingAction(scope,request)).closed,true);assert.equal(writes.length,count);
 assert(writes.every(p=>p.startsWith(prefix)));
});
test('unreleased or incomplete final results block year-end promotion',async()=>{
 const f=closingFixture();f.seed('examinations/paper',{classId:'one',resultStatus:'released',expectedStudentIds:[f.id],markedStudentIds:[]});
 await assert.rejects(promoteStudent(f.scope,f.closing),{status:409});assert.equal(f.writes.length,0);
 f.seed('exam_term_cycles/2025_final',{academicYear:2025,category:'Final Term',status:'open'});
 await assert.rejects(yearClosingAction(f.scope,f.request),{status:409});assert.equal(f.writes.length,0);
});
test('unresolved drafts, open terms and unknown student years block closing',async()=>{
 const f=closingFixture();await promoteStudent(f.scope,f.closing);
 f.seed('exam_term_drafts/draft',{academicYear:2025});f.seed('exam_term_cycles/2025_mid',{academicYear:2025,status:'open'});
 f.seed('students/ST-2026-0002',{status:'admitted',active:true,fullName:'Unknown',details:{academic:{}}});
 const report=await yearClosingAction(f.scope,f.request);
 assert.equal(report.draftCount,1);assert.equal(report.openCycles,1);assert.equal(report.unknownCount,1);assert.equal(report.ready,false);
 await assert.rejects(yearClosingAction(f.scope,{...f.request,action:'academicYearClosingFinalize',confirm:true}),{status:409});
});
test('another school session cannot satisfy closing and API stays gated',async()=>{
 const f=closingFixture();f.records.delete(f.prefix+'academic_years/new');f.records.set('schools/b/academic_years/new',{status:'planning',title:'2026-2027',start:'2026-04-01',end:'2027-03-31'});
 await assert.rejects(yearClosingAction(f.scope,f.request),{status:409});
 await assert.rejects(directoryAction(f.scope,f.request,()=>Timestamp.now()),{status:403});
 assert.equal(f.writes.length,0);
});
