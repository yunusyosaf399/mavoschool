// Read-only reminders from the same assignment, roster and timetable records
// used by the teacher portal. Existing owner category switches control them.
const S=stringValue=>({stringValue}),B=booleanValue=>({booleanValue});
const F=(fieldPath,op,value)=>({fieldFilter:{field:{fieldPath},op,value}});
const dayMs=86400000;
const day=(date,n)=>new Date(Date.parse(date+'T00:00:00Z')+n*dayMs).toISOString().slice(0,10);
const validId=v=>typeof v==='string'&&v.length>0&&v.length<=250&&!v.includes('/')&&v!=='.'&&v!=='..';
const validDate=v=>typeof v==='string'&&/^\d{4}-\d{2}-\d{2}$/.test(v)&&Number.isFinite(Date.parse(v))&&day(v,0)===v;
const allowed=(u,key)=>u.permissions?.[key]!==false;
const label=(...parts)=>parts.filter(x=>typeof x==='string'&&x.trim()).map(x=>x.trim()).join(' · ');
const clock=n=>String(Math.floor(n/60)).padStart(2,'0')+':'+String(n%60).padStart(2,'0');
const weekday=d=>new Date(d+'T00:00:00Z').getUTCDay()||7;
export function isClosure(date,closures){return closures.some(r=>validDate(r.data.startDate)&&validDate(r.data.endDate)&&r.data.startDate<=date&&date<=r.data.endDate);}
export function periodsOn(rows,schedule,date){
 const w=weekday(date);
 return rows.filter(r=>{
  const d=r.data;
  if(!Number.isInteger(d.startMinute)||!Number.isInteger(d.endMinute)||d.startMinute<0||d.endMinute>1440||d.endMinute<=d.startMinute)return false;
  if(schedule.mode==='daily')return d.weekday===1&&Array.isArray(schedule.days)&&schedule.days.includes(w)&&
    !(w===5&&schedule.fridayEnd>0&&d.endMinute>schedule.fridayEnd);
  return schedule.mode==='weekly'&&d.weekday===w;
 }).sort((a,b)=>a.data.startMinute-b.data.startMinute);
}
export function missingAttendance(roster,marks,classId,date){
 const marked=new Set(marks.filter(r=>r.data.classId===classId&&r.data.date===date&&r.data.studentId===r.id&&
   ['present','absent','late','leave'].includes(r.data.status)).map(r=>r.id));
 const expected=new Set(roster.filter(r=>r.data.active===true).map(r=>r.id));
 return [...expected].filter(id=>!marked.has(id)).length;
}
export function examDraftDetail(p){
 const d=p.data,expected=Array.isArray(d.expectedStudentIds)?new Set(d.expectedStudentIds.filter(validId)):null;
 const marked=new Set(Array.isArray(d.markedStudentIds)?d.markedStudentIds:[]);
 const missing=expected&&expected.size?[...expected].filter(id=>!marked.has(id)).length:null;
 return label(d.title||'Examination',d.subject,d.className||d.classId,d.examDate,
  missing===null?'Draft marks have not been submitted':missing>0?missing+' of '+expected.size+' student marks pending':'All expected marks recorded; submit results for review');
}
export async function scheduleFor(db,year){
 const root='academic_years/'+year.id;
 const pointer=await db.get(root+'/timetable_state/current');
 if(!pointer)return {root,collection:'timetable',parent:root,mode:'weekly'};
 const id=pointer.data.activeId;
 if(!validId(id))return null;
 const parent=root+'/timetable_schedules/'+id,meta=await db.get(parent);
 if(meta?.data.status!=='active'||!['weekly','daily'].includes(meta.data.mode))return null;
 return {...meta.data,root,collection:'periods',parent};
}
export async function collectTeacherTasks(db,u,staffId,assignments,settings,today,add){
 const enabled=k=>settings.categories[k]===true;
 const assignmentsById=new Map(assignments.filter(a=>a.data.active===true&&a.data.staffId===staffId&&validId(a.data.classId)).map(a=>[a.id,a.data]));
 const owns=d=>{const a=assignmentsById.get(d.assignmentId);return d.staffId===staffId&&a?.classId===d.classId&&(!d.subjectId||!a.subjectId||d.subjectId===a.subjectId);};
 const dueStart=day(today,-7),tomorrow=day(today,1);
 // Draft results from papers that ended on a previous date. Never assume
 // a submission is late before the exam is over or a formal term is active.
 if(enabled('examReminder')&&allowed(u,'teacher_academics')&&assignmentsById.size){
  const papers=(await db.query('examinations',{filters:[F('staffId','EQUAL',S(staffId)),F('examDate','GREATER_THAN_OR_EQUAL',S(day(today,-30))),F('examDate','LESS_THAN',S(today))],
   fields:['staffId','assignmentId','classId','className','subject','subjectId','title','examDate','active','resultStatus','cycleId','expectedStudentIds','markedStudentIds'],orderField:'examDate'}))
   .filter(p=>owns(p.data)&&p.data.active===true&&(p.data.resultStatus??'draft')==='draft'&&validDate(p.data.examDate)&&p.data.examDate<today&&p.data.examDate>=day(today,-30));
  const terms=await db.batchGet([...new Set(papers.filter(p=>validId(p.data.cycleId)).map(p=>'exam_term_cycles/'+p.data.cycleId))]);
  const pending=papers.filter(p=>{const id=p.data.cycleId;if(id==null||id==='')return true;
   const c=terms.get('exam_term_cycles/'+id);return c?.status==='active'&&!Object.hasOwn(c.excludedDates||{},p.data.examDate);});
  // One daily summary, up to 4 papers in the preview, to avoid
  // flooding the tray. No student names or individual scores.
  if(pending.length){
   pending.sort((a,b)=>a.data.examDate.localeCompare(b.data.examDate)||a.id.localeCompare(b.id));
   const parts=pending.slice(0,4).map(examDraftDetail);
   add('marksReminder',today,'examReminder','marksReminder',parts.join(' | ')+(pending.length>4?' | '+(pending.length-4)+' more draft papers':''));
  }
 }
 if(enabled('classwork')&&allowed(u,'teacher_classwork')&&assignmentsById.size){
  // Reuse the existing classId/dueDate composite index. The date window
  // avoids a historical scan, while the exact staff/assignment checks
  // exclude every other teacher's classwork from the notice.
  const work=new Map();
  for(const classId of new Set([...assignmentsById.values()].map(a=>a.classId))){
   for(const row of await db.query('classwork',{filters:[F('classId','EQUAL',S(classId)),F('dueDate','GREATER_THAN_OR_EQUAL',S(dueStart)),F('dueDate','LESS_THAN_OR_EQUAL',S(tomorrow))],
    fields:['staffId','assignmentId','classId','className','subjectId','subject','kind','title','dueDate','active'],orderField:'dueDate'})){
     if(row.data.classId===classId)work.set(row.id,row);
   }
  }
  const due=[...work.values()].filter(r=>owns(r.data)&&r.data.active===true&&['homework','assignment'].includes(r.data.kind)&&
    validDate(r.data.dueDate)&&r.data.dueDate>=dueStart&&r.data.dueDate<=tomorrow);
  for(const kind of ['homework','assignment']){
   const rows=due.filter(r=>r.data.kind===kind);
   const upcoming=rows.filter(r=>r.data.dueDate>=today);
   const elapsed=rows.filter(r=>r.data.dueDate<today);
   if(upcoming.length)add(kind==='homework'?'teacherHomeworkDue':'teacherAssignmentDue',today,'classwork',kind+'TeacherDue',
     upcoming.slice(0,4).map(r=>label(r.data.title,r.data.className||r.data.classId,r.data.subject,'Due '+r.data.dueDate)).join(' | ')+(upcoming.length>4?' | '+(upcoming.length-4)+' more':''));
   // No classwork submission/completion state exists in this model. Do not
   // call elapsed work "ungraded" or "missing"; prompt review once per due date.
   if(elapsed.length)add(kind==='homework'?'teacherHomeworkReview':'teacherAssignmentReview',JSON.stringify(elapsed.map(r=>[r.id,r.data.dueDate]).sort()),'classwork',kind+'TeacherReview',
     elapsed.slice(0,4).map(r=>label(r.data.title,r.data.className||r.data.classId,r.data.subject,'Due date passed '+r.data.dueDate)).join(' | ')+(elapsed.length>4?' | '+(elapsed.length-4)+' more':''));
  }
 }
 const attendance=enabled('absence')&&allowed(u,'teacher_attendance');
 const timetable=enabled('syllabusDeadline')&&allowed(u,'teacher_syllabus');
 if(!attendance&&!timetable)return;
 const years=(await db.query('academic_years',{filters:[F('status','EQUAL',S('active'))],fields:['start','end']})).filter(y=>y.data.start<=today&&today<=y.data.end);
 if(years.length!==1)return;
 const year=years[0],schedule=await scheduleFor(db,year);
 if(!schedule)return;
 const closures=await db.query('closures',{parent:schedule.root,fields:['startDate','endDate']});
 const fields=['staffId','classId','className','subjectId','subject','weekday','startMinute','endMinute'];
 if(timetable&&assignmentsById.size&&!isClosure(today,closures)){
  const permittedPairs=new Set([...assignmentsById.values()].map(a=>JSON.stringify([a.classId,a.subjectId||a.subject])));
  const rows=(await db.query(schedule.collection,{parent:schedule.parent,filters:[F('staffId','EQUAL',S(staffId))],fields})).filter(r=>r.data.staffId===staffId&&permittedPairs.has(JSON.stringify([r.data.classId,r.data.subjectId||r.data.subject])));
  const periods=periodsOn(rows,schedule,today);
  if(periods.length)add('teacherTimetable',today,'syllabusDeadline','teacherTimetable',label(today,
   periods.slice(0,5).map(r=>label(clock(r.data.startMinute)+'–'+clock(r.data.endMinute),r.data.className||r.data.classId,r.data.subject)).join(' | '),periods.length>5?'+'+(periods.length-5)+' more periods':''));
 }
 if(attendance){
  const link=(await db.get('attendance_teacher_links/'+staffId))?.data;
  if(link?.active!==true||link.staffId!==staffId||!validId(link.classId))return;
  const classId=link.classId;
  const related=await db.batchGet(['classes/'+classId,'attendance_class_assignments/'+classId]);
  const klass=related.get('classes/'+classId),assigned=related.get('attendance_class_assignments/'+classId);
  if(klass?.active!==true||assigned?.active!==true||assigned.staffId!==staffId||assigned.classId!==classId)return;
  // Only past days confirmed as teaching days in the published timetable.
  // Never remind for today's register before the school day has ended.
  const periods=await db.query(schedule.collection,{parent:schedule.parent,filters:[F('classId','EQUAL',S(classId))],fields});
  let previous=null;
  for(let offset=1;offset<=7;offset++){
   const date=day(today,-offset);
   if(date<year.data.start)break;
   if(!isClosure(date,closures)&&periodsOn(periods.filter(r=>r.data.classId===classId),schedule,date).length){previous=date;break;}
  }
  if(!previous)return;
  const roster=await db.query('students',{parent:'class_rosters/'+classId,filters:[F('active','EQUAL',B(true))],fields:['active']});
  if(!roster.length)return;
  const marks=await db.query('marks',{parent:'attendance_days/'+classId+'_'+previous.replaceAll('-',''),fields:['studentId','classId','date','status']});
  const missing=missingAttendance(roster,marks,classId,previous);
  if(missing)add('attendanceReminder',classId+'|'+previous,'absence','attendanceReminder',label(link.className||classId,previous,missing+' of '+roster.length+' attendance records unmarked'));
 }
}
