import {test} from 'node:test';
import assert from 'node:assert/strict';
import {cycleDate,schoolDate,normalizedSettings,deadlineDue,unpaid,collect,permitted,budgetedFetch,noticeContent,noticePush,prioritizedNotices} from '../src/index.js';
test('Pakistan day and configurable daily start',()=>{
 assert.equal(schoolDate(Date.parse('2026-11-30T20:00:00Z')),'2026-12-01');
 assert.equal(cycleDate(Date.parse('2026-12-01T01:29:00Z'),390),'2026-11-30');
 assert.equal(cycleDate(Date.parse('2026-12-01T01:30:00Z'),390),'2026-12-01');
});
test('disabled by default, permissions and completion checked',()=>{
 assert.equal(normalizedSettings().enabled,false);
 assert.equal(permitted({active:true,permissions:{parent_fees:false}},'parent_fees'),false);
 assert.equal(unpaid({amountMinor:100,paidMinor:100}),false);
 assert.equal(deadlineDue({id:'x',due:'2026-12-05'},{partial:{x:100}},'2026-12-01',7),false);
 assert.equal(deadlineDue({id:'x',due:'2026-12-05'},{},'2026-12-01',7),true);
});
test('parent only uses admitted linked students and stable fee identity',async()=>{
 const db={batchGet:async()=>new Map([['students/a',{classId:'c',status:'admitted'}],['students/b',{classId:'c',status:'withdrawn'}]]),query:async(c,o)=>{
  assert.equal(c,'finance_fee_bills');assert.equal(o.filters[0].fieldFilter.value.stringValue,'a');
  return [{id:'x',data:{studentId:'a',category:'tuition',month:'2026-12',amountMinor:500,paidMinor:0}}];
 }};
 const u={id:'p',data:{role:'parent',active:true,linkedStudentIds:['a','b']}};
 const settings=normalizedSettings({enabled:true,categories:{feeDue:true},feeDay:5});
 const a=await collect(db,u,'owner',settings,'2026-12-05'),b=await collect(db,u,'owner',settings,'2026-12-06');
 assert.equal(a.length,1);assert.deepEqual(a,b);
 assert.deepEqual(await collect(db,{...u,data:{...u.data,permissions:{parent_fees:false}}},'owner',settings,'2026-12-05'),[]);
});
test('request budget refuses additional subrequests',async()=>{
 const b=budgetedFetch(async()=>new Response('ok'));
 for(let i=0;i<43;i++)await b.request('https://example.com');
 await assert.rejects(b.request('https://example.com'),/budget/);
});

test('parent fee notices include new bills and partial or full payments, scoped to linked students',async()=>{
 const today='2026-12-03',at='2026-12-03T08:00:00Z';
 const u={id:'p',data:{role:'parent',active:true,linkedStudentIds:['a','b']}};
 const settings=normalizedSettings({enabled:true,categories:{feeDue:true}});
 const rows=[{id:'bill-a',data:{studentId:'a',category:'tuition',month:'2026-12',amountMinor:1000,paidMinor:300,status:'partial',createdAt:at,updatedAt:at,lastPaymentId:'r1'}},
  {id:'other',data:{studentId:'z',category:'tuition',amountMinor:100,paidMinor:100,status:'paid',createdAt:at,updatedAt:at}},
  {id:'old',data:{studentId:'a',category:'transport',month:'2026-09',amountMinor:100,paidMinor:100,status:'paid',createdAt:'2026-09-01T00:00:00Z',updatedAt:'2026-09-01T00:00:00Z'}}];
 const db={batchGet:async()=>new Map([['students/a',{classId:'c',status:'admitted'}],['students/b',{classId:'c',status:'withdrawn'}]]),query:async(c,o)=>{
  assert.equal(c,'finance_fee_bills');assert.equal(o.filters[0].fieldFilter.value.stringValue,'a');
  assert.deepEqual(o.filters[1].fieldFilter.value.arrayValue.values.map(x=>x.stringValue),['unpaid','partial','paid']);return rows;}};
 const first=await collect(db,u,'owner',settings,today);
 assert.deepEqual(first.map(n=>n.category).sort(),['feeGenerated','feePayment']);
 assert.deepEqual(await collect(db,u,'owner',settings,today),first);
 rows[0].data.paidMinor=1000;rows[0].data.status='paid';rows[0].data.lastPaymentId='r2';
 const next=await collect(db,u,'owner',settings,today);
 assert.equal(first.find(n=>n.category==='feeGenerated').id,next.find(n=>n.category==='feeGenerated').id);
 assert.notEqual(first.find(n=>n.category==='feePayment').id,next.find(n=>n.category==='feePayment').id);
 assert.deepEqual(await collect(db,{...u,data:{...u.data,permissions:{parent_fees:false}}},'owner',settings,today),[]);
});
test('parent exam rescheduling and released results require current class and an actual child mark',async()=>{
 const at='2026-12-03T08:00:00Z',today='2026-12-03';
 const u={id:'p',data:{role:'parent',active:true,linkedStudentIds:['a']}};
 const papers=[
  {id:'rescheduled',data:{classId:'c',active:true,examDate:'2026-12-04',createdAt:'2026-11-25T00:00:00Z',updatedAt:at,rescheduleReason:'School closure',startMinute:600,endMinute:660,resultStatus:'draft'}},
  {id:'released',data:{classId:'c',active:false,updatedAt:at,resultStatus:'released'}},
  {id:'missing',data:{classId:'c',active:true,updatedAt:at,resultStatus:'released'}},
  {id:'foreign',data:{classId:'other',active:true,createdAt:at,updatedAt:at,resultStatus:'released'}}];
 const db={batchGet:async paths=>paths[0]?.startsWith('students/')?new Map([['students/a',{classId:'c'}]]):new Map([['examinations/released/marks/a',{score:0}]]),
  query:async(c,o)=>{assert.equal(c,'examinations');assert.equal(o.filters[0].fieldFilter.value.stringValue,'c');return papers;}};
 const settings=normalizedSettings({enabled:true,categories:{examPublished:true,examReminder:true,resultReleased:true}});
 const result=await collect(db,u,'owner',settings,today);
 assert.deepEqual(result.map(n=>n.category).sort(),['examReminder','examRescheduled','resultReleased']);
 assert.deepEqual(await collect(db,{...u,data:{...u.data,permissions:{parent_exams:false}}},'owner',settings,today),[]);
});
test('new homework and assignment notices are distinct from their due reminders',async()=>{
 const at='2026-12-03T08:00:00Z';
 const rows=[{id:'hw',data:{classId:'c',active:true,kind:'homework',createdAt:at,dueDate:'2026-12-04'}},
  {id:'a',data:{classId:'c',active:true,kind:'assignment',createdAt:at,dueDate:'2026-12-04'}},
  {id:'foreign',data:{classId:'other',active:true,kind:'homework',createdAt:at,dueDate:'2026-12-04'}}];
 const u={id:'p',data:{role:'parent',active:true,linkedStudentIds:['s']}};
 const db={batchGet:async()=>new Map([['students/s',{classId:'c'}]]),query:async(c,o)=>{assert.equal(c,'classwork');assert.equal(o.filters[0].fieldFilter.value.stringValue,'c');return rows;}};
 const settings=normalizedSettings({enabled:true,categories:{classwork:true}});
 const items=await collect(db,u,'owner',settings,'2026-12-03');
 assert.deepEqual(items.map(n=>n.category).sort(),['assignmentAssigned','assignmentDue','homeworkAssigned','homeworkDue']);
 assert.equal(new Set(items.map(n=>n.id)).size,4);
});
test('attendance alerts never include an unlinked student or unrecorded day',async()=>{
 const u={id:'p',data:{role:'parent',active:true,linkedStudentIds:['s']}};
 const db={batchGet:async()=>new Map([['students/s',{classId:'c'}]]),query:async(c,o)=>{
  assert.equal(o.parent,'parent_attendance/s');
  const date=o.filters[0].fieldFilter.value.stringValue;
  return [{data:{studentId:'s',date,status:date==='2026-12-03'?'late':'leave'}},{data:{studentId:'other',date,status:'absent'}}];
 }};
 const items=await collect(db,u,'owner',normalizedSettings({enabled:true,categories:{absence:true}}),'2026-12-03');
 assert.deepEqual(items.map(n=>n.category).sort(),['attendanceLate','attendanceLeave']);
});

test('individual school push contains saved title/detail and urgent priority',()=>{
 const regular={id:'a',...noticeContent('homeworkAssigned','Mathematics · December')};
 const urgent={id:'b',...noticeContent('examRescheduled','Mathematics · 2026-12-05 · 10:00–11:00')};
 assert.deepEqual(prioritizedNotices([regular,urgent]).map(n=>n.id),['b','a']);
 const msg=noticePush('device','parent',urgent).message;
 assert.equal(msg.data.title,'Examination rescheduled');
 assert.equal(msg.data.detail,urgent.detail);
 assert.equal(msg.data.priority,'high');
 assert.equal(msg.data.noticeId,'b');
 assert.equal(msg.android.priority,'HIGH');
 assert.equal(msg.notification,undefined);
 assert.equal(noticePush('device','parent',regular).message.android.priority,'NORMAL');
});
test('source preview does not leak another child or exam marks',async()=>{
 const today='2026-12-03',at='2026-12-03T08:00:00Z';
 const u={id:'p',data:{active:true,role:'parent',linkedStudentIds:['a']}};
 const db={batchGet:async paths=>paths[0]?.startsWith('students/')?new Map([['students/a',{classId:'c'}]]):new Map([['examinations/paper/marks/a',{score:73}]]),
  query:async()=>[{id:'paper',data:{title:'December test',subject:'Maths',classId:'c',active:true,examDate:'2026-12-03',updatedAt:at,resultStatus:'released'}}]};
 const items=await collect(db,u,'owner',normalizedSettings({enabled:true,categories:{resultReleased:true}}),today);
 assert.equal(items.length,1);assert.match(items[0].detail,/December test.*Maths/);assert.doesNotMatch(items[0].detail,/73/);
});

test('fee confirmations and actionable teacher or principal tasks use the same heads-up priority as leave alerts',()=>{
 for(const category of ['feeGenerated','feePayment','feeDue','feeOverdue','salaryGenerated','salaryPaid','marksReminder','attendanceReminder','teacherHomeworkDue','teacherAssignmentDue','teacherHomeworkReview','teacherAssignmentReview','adminAttendance','adminMarksPending','adminResultsReview','adminExamSchedule','adminLeavePending','syllabusDeadline']){
  const notice={id:'test',...noticeContent(category)};
  assert.equal(notice.priority,'high',category);
  assert.equal(noticePush('device','recipient',notice).message.android.priority,'HIGH',category);
 }
 assert.equal(noticeContent('teacherTimetable').priority,'normal');
});
