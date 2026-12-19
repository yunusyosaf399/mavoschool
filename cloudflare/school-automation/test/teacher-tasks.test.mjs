import test from 'node:test';
import assert from 'node:assert/strict';
import {collectTeacherTasks,periodsOn,isClosure,missingAttendance,examDraftDetail} from '../src/teacher-tasks.js';
import {collect,normalizedSettings} from '../src/index.js';
const today='2026-12-03';
const a={id:'a',data:{active:true,staffId:'t',classId:'c',className:'Grade 5',subject:'Maths',subjectId:'math'}};
const u={role:'teacher',active:true,staffId:'t'};
const row=(id,data)=>({id,data});
const owned={staffId:'t',assignmentId:'a',classId:'c',subjectId:'math',active:true};
const config=categories=>normalizedSettings({enabled:true,categories});
async function reminders(db,cats,user=u){const notices=[];await collectTeacherTasks(db,user,'t',[a],config(cats),today,(category,key,setting,identity,detail)=>notices.push({category,key,detail}));return notices;}
test('marks reminders exclude future, submitted, foreign and closed-term papers, distinguish incomplete vs ready for review',async()=>{
 const base={...owned,examDate:'2026-12-02',resultStatus:'draft',expectedStudentIds:['x','y'],markedStudentIds:['x'],title:'Math test'};
 const db={query:async c=>{assert.equal(c,'examinations');return [
  row('a',base),row('b',{...base,title:'All recorded',markedStudentIds:['x','y']}),
  row('c',{...base,title:'Foreign',staffId:'other'}),row('d',{...base,title:'Submitted',resultStatus:'submitted'}),
  row('e',{...base,title:'Future',examDate:today}),row('f',{...base,title:'Closed',cycleId:'closed'}),
  row('g',{...base,title:'Closure',cycleId:'closure'})];},
  batchGet:async()=>new Map([['exam_term_cycles/closed',{status:'closed'}],['exam_term_cycles/closure',{status:'active',excludedDates:{'2026-12-02':'holiday'}}]])};
 const n=await reminders(db,{examReminder:true});
 assert.equal(n.length,1);assert.equal(n[0].category,'marksReminder');assert.match(n[0].detail,/1 of 2 student marks pending/);assert.match(n[0].detail,/submit results for review/);
 assert.doesNotMatch(n[0].detail,/Foreign|Submitted|Future|Closed|Closure/);
 assert.deepEqual(await reminders(db,{examReminder:true},{...u,permissions:{teacher_academics:false}}),[]);
 assert.match(examDraftDetail(row('legacy',{title:'Legacy',examDate:'2026-12-01'})),/not been submitted/);
});
test('classwork deadlines use assigned staff and class, never invent a grading status',async()=>{
 const db={query:async c=>{assert.equal(c,'classwork');return [
 row('h',{...owned,kind:'homework',title:'Fractions',dueDate:'2026-12-04'}),
 row('a',{...owned,kind:'assignment',title:'Geometry',dueDate:today}),
 row('old',{...owned,kind:'assignment',title:'Revision',dueDate:'2026-12-01'}),
 row('foreign',{...owned,staffId:'other',kind:'homework',title:'Private',dueDate:today}),
 row('archived',{...owned,active:false,kind:'assignment',title:'Archived',dueDate:today})];}};
 const n=await reminders(db,{classwork:true});
 assert.deepEqual(n.map(x=>x.category).sort(),['teacherAssignmentDue','teacherAssignmentReview','teacherHomeworkDue']);
 assert.match(n.find(x=>x.category==='teacherHomeworkDue').detail,/Fractions.*2026-12-04/);
 assert.doesNotMatch(JSON.stringify(n),/Private|Archived|ungraded/);
 assert.deepEqual(await reminders(db,{classwork:true},{...u,permissions:{teacher_classwork:false}}),[]);
});
test('calendar respects weekly days, daily template, Friday closing time and closures',()=>{
 const period=row('p',{weekday:1,startMinute:600,endMinute:660});
 assert.equal(periodsOn([period],{mode:'weekly'},'2026-12-07').length,1);
 assert.equal(periodsOn([period],{mode:'weekly'},today).length,0);
 assert.equal(periodsOn([period],{mode:'daily',days:[4,5],fridayEnd:630},today).length,1);
 assert.equal(periodsOn([period],{mode:'daily',days:[4,5],fridayEnd:630},'2026-12-04').length,0);
 assert.equal(isClosure(today,[row('h',{startDate:'2026-12-01',endDate:'2026-12-05'})]),true);
});
test('attendance uses reciprocal class assignment, last scheduled day, and actual unmarked roster count',async()=>{
 const link={staffId:'t',classId:'homeroom',className:'Grade 2',active:true};
 const period={weekday:3,startMinute:540,endMinute:600,classId:'homeroom'};
 const roster=[row('x',{active:true}),row('y',{active:true}),row('z',{active:false})];
 const marks=[row('x',{studentId:'x',classId:'homeroom',date:'2026-12-02',status:'present'}),row('y',{studentId:'y',classId:'homeroom',date:'2026-12-02',status:'unmarked'})];
 assert.equal(missingAttendance(roster,marks,'homeroom','2026-12-02'),1);
 const db={get:async p=>p.startsWith('attendance_teacher_links')?{data:link}:null,
 batchGet:async()=>new Map([['classes/homeroom',{active:true}],['attendance_class_assignments/homeroom',link]]),
 query:async(c,o)=>{if(c==='academic_years')return [row('year',{start:'2026-01-01',end:'2026-12-31'})];
 if(c==='closures')return [];
 if(c==='timetable')return [row('p',period)];
 if(c==='students'){assert.equal(o.parent,'class_rosters/homeroom');return roster.filter(r=>r.data.active);}
 if(c==='marks'){assert.equal(o.parent,'attendance_days/homeroom_20261202');return marks;}throw Error(c);}};
 const n=await reminders(db,{absence:true});
 assert.equal(n.length,1);assert.match(n[0].detail,/Grade 2.*2026-12-02.*1 of 2/);
 marks[1].data.status='leave';assert.deepEqual(await reminders(db,{absence:true}),[]);
 assert.deepEqual(await reminders(db,{absence:true},{...u,permissions:{teacher_attendance:false}}),[]);
});
test('timetable preview includes only current assigned periods, not another teacher or subject',async()=>{
 const p={...owned,weekday:4,startMinute:540,endMinute:600,subject:'Maths',className:'Grade 5'};
 const db={get:async()=>null,query:async c=>c==='academic_years'?[row('year',{start:'2026-01-01',end:'2026-12-31'})]:c==='closures'?[]:
  [row('p',p),row('foreign',{...p,staffId:'other',subject:'Foreign'}),row('wrong',{...p,subjectId:'science',subject:'Science'})]};
 const n=await reminders(db,{syllabusDeadline:true});
 assert.equal(n.length,1);assert.match(n[0].detail,/09:00–10:00.*Grade 5.*Maths/);assert.doesNotMatch(n[0].detail,/Foreign|Science/);
});
test('salary generated, partial and paid details are staff-scoped and permission checked',async()=>{
 const now='2026-12-03T08:00:00Z';
 const base={staffId:'t',month:'2026-12',amountMinor:5000000,paidMinor:2000000,status:'partial',createdAt:now,updatedAt:now};
 const db={get:async()=>({data:{active:true,roleType:'teacher'}}),query:async c=>c==='teacher_assignments'?[a]:
  [row('partial',base),row('full',{...base,paidMinor:5000000,status:'paid'}),row('foreign',{...base,staffId:'other',title:'Other staff'})]};
 const n=await collect(db,{id:'teacher',data:u},'owner',config({salaryGenerated:true,salaryPaid:true}),today);
 assert.deepEqual(n.map(x=>x.category).sort(),['salaryGenerated','salaryGenerated','salaryPaid','salaryPartial']);
 assert.match(n.find(x=>x.category==='salaryPartial').detail,/20000.00.*30000.00/);assert.doesNotMatch(JSON.stringify(n),/Other staff/);
 assert.deepEqual(await collect(db,{id:'teacher',data:{...u,permissions:{teacher_payroll:false}}},'owner',config({salaryGenerated:true,salaryPaid:true}),today),[]);
});
