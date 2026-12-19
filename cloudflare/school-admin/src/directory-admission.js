import {fail,safeId} from './policy.js';
import {directoryMutationWrites} from './directory-feed.js';

const map=v=>v&&typeof v==='object'&&!Array.isArray(v)?v:{};
const sections=['student','contact','guardian','academic','health'];
const kinds=['birth_certificate','transfer_certificate','previous_school_certificate','medical_report','other'];
const name=d=>['firstName','middleName','lastName'].map(k=>(d[k]??'').trim()).filter(Boolean).join(' ');
const email=/^[^@\s]+@[^@\s]+\.[^@\s]+$/;
const datePattern=/^\d{4}-\d{2}-\d{2}$/;
function timestampKey(value){
  if(value==null)return null;
  if(typeof value!=='string')fail(409,'Invalid admission version. Reload the record.');
  const m=/^(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2})(?:\.(\d{1,9}))?Z$/.exec(value);
  if(!m)fail(409,'Invalid admission version. Reload the record.');
  return m[1]+'.'+(m[2]??'').padEnd(9,'0')+'Z';
}

const pick=(d,keys)=>Object.fromEntries(keys.filter(k=>Object.hasOwn(d,k)).map(k=>[k,d[k]]));
function detailsInput(raw){
  if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.keys(raw).some(k=>!sections.includes(k)))fail(400,'Invalid admission details.');
  const result={};
  for(const section of sections){
    const fields=raw[section]??{};
    if(!fields||typeof fields!=='object'||Array.isArray(fields)||Object.keys(fields).length>50)fail(400,'Invalid admission section.');
    for(const [key,value] of Object.entries(fields)){
      if(!/^[A-Za-z][A-Za-z0-9_]{0,79}$/.test(key)||typeof value!=='string'||value.length>2000)fail(400,'Invalid admission field.');
    }
    result[section]=Object.fromEntries(Object.entries(fields));
  }
  return result;
}
function verifyComplete(d){
  const s=d.student,g=d.guardian,a=d.academic;
  if(!s.firstName?.trim()||!s.lastName?.trim()||!s.dateOfBirth?.trim()||
     !a.classId?.trim()||!a.campus?.trim()||!g.firstName?.trim()||!g.lastName?.trim()||
     !g.relationship?.trim()||!g.phone?.trim())fail(400,'Complete the required admission fields.');
  for(const value of [d.contact.email,g.email])if(value?.trim()&&!email.test(value.trim()))fail(400,'Invalid admission email.');
}
function fileInput(id,body,current){
  const patch={};
  if(Object.hasOwn(body,'photoPath')){
    const path=body.photoPath;
    if(typeof path!=='string'||path.length>500||
       (path!==''&&path!==current.photoPath&&(!path.startsWith('student-photos/'+id+'/')||!/^([a-f0-9-]{36})\.webp$/.test(path.split('/').at(-1))||path.split('/').length!==3)))fail(400,'Invalid student photo path.');
    patch.photoPath=path;
  }
  if(Object.hasOwn(body,'attachments')){
    const raw=body.attachments;
    if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.keys(raw).some(k=>!kinds.includes(k)))fail(400,'Invalid student attachments.');
    const files={};
    for(const [kind,v] of Object.entries(raw)){
      const old=map(current.attachments)[kind];
      if(old&&JSON.stringify(old)===JSON.stringify(v)){files[kind]=old;continue;}
      if(!v||typeof v!=='object'||Array.isArray(v)||Object.keys(v).some(k=>!['path','name','bytes','contentType','kind'].includes(k))||
         v.kind!==kind||typeof v.path!=='string'||v.path.length>500||
         !v.path.startsWith('student-documents/'+id+'/'+kind+'/')||v.path.split('/').length!==4||
         !/^[a-f0-9-]{36}\.(pdf|jpg|png|webp)$/.test(v.path.split('/').at(-1))||
         typeof v.name!=='string'||v.name.length>500||
         !Number.isSafeInteger(v.bytes)||v.bytes<1||v.bytes>5*1024*1024||
         !['application/pdf','image/jpeg','image/png','image/webp'].includes(v.contentType))fail(400,'Invalid student attachment.');
      files[kind]=pick(v,['path','name','bytes','contentType','kind']);
    }
    patch.attachments=files;
  }
  return patch;
}
async function upsert(db,tx,path,row,{merge=false,stamp=[]}={}){
  const old=await db.get(path,tx);
  return db.write(path,row,old?.version,merge&&old?Object.keys(row):undefined,stamp);
}
export const admissionActions=['directoryStartAdmission','directorySaveAdmission'];
// Authorization is checked in directoryManagement inside the same transaction.
export async function admissionMutation(db,tx,body){
  if(body.action==='directoryStartAdmission'){
    const date=body.date,year=body.year,now=new Date();
    if(!Number.isInteger(year)||year<2000||year>9999||Math.abs(year-now.getUTCFullYear())>1||
       typeof date!=='string'||!datePattern.test(date)||!date.startsWith(String(year)+'-')||
       !Number.isFinite(Date.parse(date))||Math.abs(Date.parse(date)-now.getTime())>3*86400000)fail(400,'Invalid admission date.');
    const regPath='counters/student_registration_'+year,rollPath='counters/student_roll_global';
    const reg=await db.get(regPath,tx),roll=await db.get(rollPath,tx);
    const regLast=reg?.data.last??0,rollLast=roll?.data.last??9999;
    if(!Number.isSafeInteger(regLast)||regLast<0||regLast>=9999||!Number.isSafeInteger(rollLast)||rollLast<9999||rollLast>=99999)fail(409,'Admission counter exhausted or invalid.');
    const registrationNo='ST-'+year+'-'+String(regLast+1).padStart(4,'0'),rollNo=String(rollLast+1),path='students/'+registrationNo;
    if(await db.get(path,tx))fail(409,'Registration number already exists.');
    const row={admissionNo:registrationNo,rollNo,fullName:'Draft – '+registrationNo,searchName:'',guardianName:'',guardianPhone:'',classId:'',status:'draft',currentStep:0,active:false,parentUids:[],
      details:{student:{},contact:{},guardian:{},academic:{admissionDate:date,campus:'Main'},health:{}},attachments:{},photoPath:''};
    const feed=await directoryMutationWrites(db,tx,path,null,row);
    return {writes:[
      db.write(regPath,{last:regLast+1},reg?.version,reg?['last']:undefined,['updatedAt']),
      db.write(rollPath,{last:rollLast+1},roll?.version,roll?['last']:undefined,['updatedAt']),
      db.write(path,row,undefined,undefined,['createdAt','updatedAt']),...feed],
      result:{id:registrationNo,record:row},returnTimestampAt:2};
  }
  if(body.action!=='directorySaveAdmission'||!safeId(body.id)||typeof body.complete!=='boolean'||!Number.isInteger(body.currentStep))fail(400,'Invalid admission save.');
  const id=body.id,path='students/'+id,current=await db.get(path,tx);
  if(!current)fail(404,'Admission no longer exists.');
  const old=current.data,oldStatus=old.status??'admitted',oldClass=old.classId??'';
  if(!['admitted','draft'].includes(oldStatus)||body.expectedStatus!==oldStatus||body.expectedClass!==oldClass||
      body.expectedActive!==(old.active!==false))fail(409,'Student status or placement changed. Reload before saving.');
  if(timestampKey(body.expectedUpdatedAt)!==timestampKey(old.updatedAt))fail(409,'Admission changed on another device. Reload before saving.');
  const details=detailsInput(body.details),s=details.student,g=details.guardian,a=details.academic;
  const admitted=oldStatus==='admitted'||body.complete;
  if(admitted)verifyComplete(details);
  const classId=(a.classId??'').trim();
  if(classId&&!safeId(classId))fail(400,'Invalid class.');
  if(oldStatus==='admitted'&&classId!==oldClass)fail(409,'Use Students → Promotion to change class placement.');
  let klass=null;
  if(admitted){
    klass=await db.get('classes/'+classId,tx);
    if(!klass||(oldStatus==='draft'&&klass.data.active!==true))fail(409,'Choose an existing active class.');
  }
  const fullName=name(s),guardianName=name(g);
  const patch={details,currentStep:Math.max(0,Math.min(6,body.currentStep)),fullName:fullName||'Draft – '+(old.admissionNo??id),
    searchName:fullName.toLowerCase(),guardianName,guardianPhone:(g.phone??'').trim(),classId,gender:(s.gender??'').trim(),
    status:admitted?'admitted':'draft',active:oldStatus==='admitted'?old.active!==false:body.complete,
    ...fileInput(id,body,old)};
  const next={...old,...patch},stamps=['updatedAt'];
  if(oldStatus==='draft'&&body.complete)stamps.push('admittedAt','enrollmentStartedAt');
  const writes=[db.write(path,patch,current.version,Object.keys(patch),stamps)];
  if(admitted){
    const childPath='parent_children/'+id,child=await db.get(childPath,tx);
    const history=Array.isArray(child?.data.historyClassIds)?child.data.historyClassIds.filter(safeId):[];
    if(oldClass&&!history.includes(oldClass))history.push(oldClass);
    const className=[klass.data.name,klass.data.section].filter(v=>typeof v==='string'&&v).join(' – ')||classId;
    const childRow={fullName:next.fullName,guardianName,classId,className,academicYear:a.academicYear??'',historyClassIds:history};
    writes.push(db.write(childPath,childRow,child?.version,child?Object.keys(childRow):undefined));
    const profile={...pick(next,['fullName','admissionNo','rollNo','gender','status','active']),...pick(s,['dateOfBirth','gender','nationality']),classId};
    if(a.admissionDate!=null)profile.admissionDate=a.admissionDate;
    else if(typeof old.admittedAt==='string')profile.admissionDate=old.admittedAt.slice(0,10);
    writes.push(await upsert(db,tx,'parent_profiles/'+id,profile));
    writes.push(await upsert(db,tx,'parent_documents/'+id,{photoPath:next.photoPath??'',attachments:map(next.attachments)}));
    const roster=classId=>({studentId:id,fullName:next.fullName,guardianName,rollNo:next.rollNo??'',classId,active:classId===next.classId&&next.active});
    for(const cid of new Set([oldClass,classId].filter(Boolean))){
      if(!safeId(cid))fail(409,'Invalid previous class.');
      writes.push(await upsert(db,tx,'class_rosters/'+cid+'/students/'+id,roster(cid),{merge:true,stamp:['updatedAt']}));
    }
    writes.push(await upsert(db,tx,'inventory_student_directory/'+id,roster(classId),{stamp:['updatedAt']}));
  }
  writes.push(await upsert(db,tx,'student_photo_directory/'+id,{photoPath:next.photoPath??''}));
  writes.push(...await directoryMutationWrites(db,tx,path,old,next));
  return {writes,result:{id,status:next.status,active:next.active,classId},returnTimestampAt:0};
}
