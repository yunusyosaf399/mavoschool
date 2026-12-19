import {sourceSession,targetSession,verifyClosingStudent} from './academic-year-closing.js';
import {OWNER,fail,safeId} from './policy.js';
import {directoryMutationWrites} from './directory-feed.js';

const map=v=>v&&typeof v==='object'&&!Array.isArray(v)?v:{};
const pick=(d,keys)=>Object.fromEntries(keys.filter(k=>Object.hasOwn(d,k)).map(k=>[k,d[k]]));
const label=(d,id)=>[d.name,d.section].filter(v=>typeof v==='string'&&v).join(' – ')||id;
const yearKey=v=>String(v??'').trim().replaceAll('–','-').replace(/\s+/g,'');
function day(v){
  if(typeof v!=='string'||!/^\d{4}-\d{2}-\d{2}T/.test(v))return '';
  const time=Date.parse(v);
  return Number.isFinite(time)?new Date(time+5*3600000).toISOString().slice(0,10):'';
}
const within=(date,start,end)=>!date||(!start||date>=start)&&date<=end;
const idOf=row=>row.path.split('/').at(-1);
const parentPath=row=>row.path.split('/').slice(0,2).join('/');
const workFields=['title','subject','instructions','syllabusCoverage','dueDate','kind','classId','active'];
const bytes=v=>new TextEncoder().encode(JSON.stringify(v)).length;

export async function promotionMutation(db,tx,uid,body){
  if(uid!==OWNER)fail(403,'Only the owner can promote students.');
  const {studentId,fromClass,toClass,academicYear,term,operationId,sourceYearId,targetYearId}=body;
  const closing=sourceYearId!==undefined||targetYearId!==undefined;
  const year=typeof academicYear==='string'?/^(\d{4})[-–](\d{4})$/.exec(academicYear):null;
  if(![studentId,fromClass,toClass,operationId].every(safeId)||(!closing&&fromClass===toClass)||
     !year||Number(year[2])!==Number(year[1])+1||!['Annual','Term 1','Term 2','Term 3'].includes(term))fail(400,'Invalid promotion details.');
  const historyId=operationId+'_'+studentId;
  if(!safeId(historyId))fail(400,'Invalid promotion operation ID.');
  const historyPath='student_enrollment_history/'+historyId,studentPath='students/'+studentId;
  const existing=await db.get(historyPath,tx);
  if(existing){
    const h=existing.data;
    if(h.studentId!==studentId||h.fromClassId!==fromClass||h.toClassId!==toClass||h.academicYear!==academicYear||h.term!==term||(h.closingSourceId??null)!==(sourceYearId??null)||(h.closingTargetId??null)!==(targetYearId??null))fail(409,'Operation ID is already used.');
    return {writes:[],result:{id:historyId,alreadyCompleted:true}};
  }
  const current=await db.get(studentPath,tx),d=current?.data;
  if(!d||d.classId!==fromClass||d.active===false||d.status==='draft')fail(409,'Student placement changed. Reload the list.');
  let source=null;
  if(closing){
    if(term!=='Annual')fail(400,'Year closing uses the Annual placement decision.');
    source=await sourceSession(db,tx,sourceYearId);
    const target=await targetSession(db,tx,source,targetYearId);
    if(target.key!==yearKey(academicYear))fail(409,'Destination year changed. Refresh.');
    const exit=await db.get('student_exit_clearances/'+studentId,tx);
    if(exit?.data.state==='pending')fail(409,'Resolve pending student exit clearance before placement.');
  }
  const classes=await db.batchGet(['classes/'+fromClass,'classes/'+toClass],tx);
  const from=classes.get('classes/'+fromClass)?.data,to=classes.get('classes/'+toClass)?.data;
  if(!from||!to||to.active!==true)fail(409,'Destination class is no longer active.');
  const details=map(d.details),previousAcademic=map(details.academic),oldYear=yearKey(previousAcademic.academicYear);
  const started=day(d.enrollmentStartedAt),end=day(new Date().toISOString());
  if(d.enrollmentStartedAt!=null&&!started)fail(409,'Invalid enrollment start timestamp. Reconcile before promoting.');
  const marks=await db.promotionQuery('marks',tx,{group:true,field:'studentId',value:studentId,limit:4000});
  const fees=await db.promotionQuery('finance_fee_bills',tx,{field:'studentId',value:studentId});
  const receipts=await db.promotionQuery('finance_ledger',tx,{field:'studentId',value:studentId});
  const papers=await db.promotionQuery('examinations',tx,{field:'classId',value:fromClass});
  if(source)await verifyClosingStudent(db,tx,source,studentId,d,papers);
  const work=await db.promotionQuery('classwork',tx,{field:'classId',value:fromClass,limit:2000});
  const years=oldYear?(await db.promotionQuery('academic_years',tx,{limit:100})).filter(r=>yearKey(r.data.title)===oldYear):[];
  const yearId=years.length===1?idOf(years[0]):'';
  if(yearId&&!safeId(yearId))fail(409,'Invalid academic year.');
  const plans=yearId?(await db.promotionQuery('plans',tx,{parent:'syllabus_classes/'+fromClass+'/years/'+yearId,field:'published',value:true,limit:220})):[];
  const paths={attendance:[],exams:[],papers:[],fees:[],receipts:[]},verifiedDays=new Set();
  const oldMarks=marks.filter(r=>{
    const p=r.path.split('/');
    return p.length===4&&p[2]==='marks'&&p[3]===studentId&&r.data.studentId===studentId&&r.data.classId===fromClass;
  });
  const examParents=[...new Set(oldMarks.filter(r=>r.path.startsWith('examinations/')).map(parentPath))];
  // Reuse class examination results, fetch only missing parents.
  const paperMap=new Map(papers.map(r=>[r.path,r]));
  const missing=examParents.filter(p=>!paperMap.has(p));
  if(missing.length>2000)fail(409,'Too many historic examinations.');
  for(const [path,row] of await db.batchGet(missing,tx))paperMap.set(path,row);
  for(const r of oldMarks){
    if(r.path.startsWith('attendance_days/')){
      const date=String(r.data.date??'');
      if(within(date,started,end))paths.attendance.push(r.path);
      if(['present','late','absent','leave'].includes(r.data.status))verifiedDays.add(date);
    }else if(r.path.startsWith('examinations/')){
      const paper=paperMap.get(parentPath(r))?.data;
      if(paper&&paper.classId===fromClass&&within(String(paper.examDate??''),started,end))paths.exams.push(r.path);
    }
  }
  for(const r of papers){
    if(r.data.classId===fromClass&&Object.hasOwn(map(r.data.rosterSnapshot),studentId)&&within(String(r.data.examDate??''),started,end))paths.papers.push(r.path);
  }
  const billIds=new Set();
  for(const r of fees){
    if(r.data.studentId===studentId&&r.data.classId===fromClass&&within(day(r.data.createdAt),started,end)){
      billIds.add(idOf(r));paths.fees.push(r.path);
    }
  }
  for(const r of receipts){
    if(r.data.studentId===studentId&&r.data.sourceType==='fee'&&billIds.has(r.data.sourceId))paths.receipts.push(r.path);
  }
  const selectedWork=work.filter(r=>r.data.classId===fromClass&&within(day(r.data.createdAt),started,end));
  if(selectedWork.length>220||selectedWork.length*2+plans.length+13>490||bytes(paths)>600000)fail(409,'Enrollment exceeds safe transaction size. No records changed.');
  const academic={...previousAcademic,classId:toClass,academicYear,term};
  const next={...d,classId:toClass,details:{...details,academic}};
  const history={studentId,admissionNo:d.admissionNo??studentId,fullName:d.fullName??'',guardianName:d.guardianName??'',rollNo:d.rollNo??'',
    fromClassId:fromClass,fromClassName:label(from,fromClass),toClassId:toClass,toClassName:label(to,toClass),
    previousAcademic,academicYear,term,...(closing?{closingSourceId:sourceYearId,closingTargetId:targetYearId,decision:fromClass===toClass?'repeat':'promote'}:{}),startedAt:d.enrollmentStartedAt??null,promotedBy:uid,records:paths,
    classworkCount:selectedWork.length,legacyStartUnknown:!started,syllabusCount:plans.length,syllabusYearId:yearId,
    syllabusMatch:years.length===1?'matched':years.length===0?'not recorded / no matching year':'ambiguous year'};
  const writes=[db.write(historyPath,history,undefined,undefined,['closedAt'],['startedAt']),
    db.write(studentPath,{classId:toClass,details:next.details,lastEnrollmentHistoryId:historyId},current.version,['classId','details','lastEnrollmentHistoryId'],['enrollmentStartedAt','updatedAt'])];
  const childPath='parent_children/'+studentId,profilePath='parent_profiles/'+studentId,documentsPath='parent_documents/'+studentId,inventoryPath='inventory_student_directory/'+studentId;
  const oldRoster='class_rosters/'+fromClass+'/students/'+studentId,newRoster='class_rosters/'+toClass+'/students/'+studentId;
  const workPaths=selectedWork.map(r=>'parent_classwork_history/'+studentId+'/items/'+idOf(r));
  const projections=await db.batchGet([childPath,profilePath,documentsPath,inventoryPath,oldRoster,newRoster,...workPaths],tx);
  function upsert(path,row,merge=false,stamps=[]){
    const old=projections.get(path);
    writes.push(db.write(path,row,old?.version,old&&merge?Object.keys(row):undefined,stamps));
  }
  const roster=(classId,active)=>({studentId,classId,fullName:d.fullName??'',guardianName:d.guardianName??'',rollNo:d.rollNo??'',active});
  if(fromClass!==toClass)upsert(oldRoster,roster(fromClass,false),true,['updatedAt']);
  upsert(newRoster,roster(toClass,true),true,['updatedAt']);
  const child=projections.get(childPath)?.data;
  const historyClasses=Array.isArray(child?.historyClassIds)?child.historyClassIds.filter(safeId):[];
  if(fromClass!==toClass&&!historyClasses.includes(fromClass))historyClasses.push(fromClass);
  upsert(childPath,{fullName:d.fullName??'Student',guardianName:d.guardianName??'',classId:toClass,className:label(to,toClass),academicYear,historyClassIds:historyClasses},true);
  const profile={...pick(d,['fullName','admissionNo','rollNo','gender','status','active']),...pick(map(details.student),['dateOfBirth','gender','nationality']),classId:toClass};
  if(academic.admissionDate!=null)profile.admissionDate=academic.admissionDate;
  else if(typeof d.admittedAt==='string')profile.admissionDate=d.admittedAt.slice(0,10);
  upsert(profilePath,profile);
  upsert(documentsPath,{photoPath:d.photoPath??'',attachments:map(d.attachments)});
  upsert(inventoryPath,roster(toClass,true),false,['updatedAt']);
  for(const r of plans){
    const subjectId=idOf(r),p=r.data;
    if(!safeId(subjectId)||p.published!==true||!Array.isArray(p.topics)||p.topics.length>100)fail(409,'Invalid published syllabus.');
    writes.push(db.write('parent_syllabus_history/'+studentId+'/items/'+historyId+'_'+subjectId,
      {historyId,classId:fromClass,className:label(from,fromClass),yearId,yearTitle:years[0].data.title,subject:p.subject??'',subjectId,book:p.book??'',topics:p.topics},undefined,undefined,['capturedAt']));
  }
  for(const r of selectedWork){
    const id=idOf(r),safe=pick(r.data,workFields),created=day(r.data.createdAt);
    if(!safeId(id))fail(409,'Invalid classwork ID.');
    const verified=!!created&&(started?within(created,started,end):verifiedDays.has(created));
    writes.push(db.write(historyPath+'/enrollment_work/'+id,{...safe,membershipVerified:verified,createdDate:created}));
    if(verified)upsert('parent_classwork_history/'+studentId+'/items/'+id,safe);
  }
  writes.push(...await directoryMutationWrites(db,tx,studentPath,d,next));
  if(writes.length>490||bytes(writes)>5000000)fail(409,'Promotion exceeds safe commit size. No records changed.');
  return {writes,result:{id:historyId,alreadyCompleted:false}};
}
