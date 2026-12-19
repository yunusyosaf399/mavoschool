import {active,OWNER,safeId,fail} from './policy.js';
import {directoryMutationWrites} from './directory-feed.js';
import {admissionActions,admissionMutation} from './directory-admission.js';
import {promotionMutation} from './directory-promotion.js';
import {studentStatusMutation,requireStudentFinancialClearance} from './student-status.js';

const staffFields=['firstName','middleName','lastName','fullName','searchName','roleType','designation','phone','email','alternateEmail','whatsapp','joinDate','qualification','highestQualification','address','guardianName','dateOfBirth','gender','nationality','emergencyContactName','emergencyContactPhone','presentAddress','permanentAddress','city','postalCode','country','educationDetails','subjectSpecialization','experienceYears','previousEmployer'];
function staffInput(raw){
  if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.keys(raw).length!==staffFields.length||staffFields.some(k=>typeof raw[k]!=='string'||raw[k].length>2000))fail(400,'Invalid staff details.');
  const fields=Object.fromEntries(staffFields.map(k=>[k,raw[k].trim()]));
  fields.fullName=[fields.firstName,fields.middleName,fields.lastName].filter(Boolean).join(' ');
  fields.searchName=fields.fullName.toLowerCase();
  if(!fields.firstName||!fields.lastName||!fields.designation||!fields.phone||!['teacher','administration','office','support'].includes(fields.roleType))fail(400,'Complete required staff details.');
  for(const key of ['email','alternateEmail']){
    if(fields[key]&&!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(fields[key]))fail(400,'Invalid email.');
    fields[key]=fields[key].toLowerCase();
  }
  const joined=Date.parse(fields.joinDate);
  if(!Number.isFinite(joined)||new Date(joined).getUTCFullYear()<1950||joined>Date.now()+86400000)fail(400,'Invalid joining date.');
  return fields;
}
export const directoryActions=['directoryCreateClass','directorySetClassActive','directoryCreateStaff','directoryUpdateStaff','directorySetStaffActive','directorySetStudentActive','directorySetStudentStatus',...admissionActions,'directoryPromoteStudent','directoryUpdateLegacyStudent'];

// Narrow domain endpoint: never accept arbitrary collection paths or field maps.
export async function directoryManagement(db,uid,body){
  const action=body.action;
  if(!directoryActions.includes(action))fail(400,'Unsupported directory operation.');
  return db.transaction(async tx=>{
    const account=active(uid,(await db.get('users/'+uid,tx))?.data);
    if(uid!==OWNER&&account.role!=='principal'){
      const mode=await db.get('school_admin_control/mode',tx);
      if(account.role!=='it_admin'||mode?.data?.mode!=='development')fail(403,'Directory management permission required.');
    }
    if(action==='directorySetStudentStatus')return studentStatusMutation(db,tx,uid,account,body);
    if(action==='directoryPromoteStudent')return promotionMutation(db,tx,uid,body);
    if(admissionActions.includes(action))return admissionMutation(db,tx,body);
    if(action==='directoryCreateClass'){
      if(typeof body.name!=='string'||typeof body.section!=='string')fail(400,'Invalid class name.');
      const name=body.name.trim(),section=body.section.trim().toUpperCase();
      const id=[name,section].filter(Boolean).join('-').toLowerCase().replace(/[^a-z0-9]+/g,'-').replace(/^-+|-+$/g,'');
      if(!name||name.length>200||section.length>80||!safeId(id))fail(400,'Enter a valid class name.');
      const path='classes/'+id;
      if(await db.get(path,tx))fail(409,'This class and section already exist.');
      const row={name,section,sortKey:[name,section].join(' ').toLowerCase(),active:true};
      const feed=await directoryMutationWrites(db,tx,path,null,row);
      return {writes:[db.write(path,row,undefined,undefined,['createdAt','updatedAt']),...feed],result:{id}};
    }
    if(action==='directoryCreateStaff'){
      const fields=staffInput(body.fields),year=body.year;
      const currentYear=new Date().getUTCFullYear();
      if(!Number.isInteger(year)||year<2000||year>2200||Math.abs(year-currentYear)>1)fail(400,'Invalid registration year.');
      const counterPath='counters/staff_registration_'+year,counter=await db.get(counterPath,tx);
      const last=counter?.data.last??0;
      if(!Number.isSafeInteger(last)||last<0||last>=9999)fail(409,'Staff registration counter exhausted or invalid.');
      const sequence=last+1,id='EMP-'+year+'-'+String(sequence).padStart(4,'0'),path='staff/'+id;
      if(await db.get(path,tx))fail(409,'Staff number already exists.');
      const row={...fields,staffNo:id,active:true};
      const feed=await directoryMutationWrites(db,tx,path,null,row);
      return {writes:[
        db.write(counterPath,{last:sequence},counter?.version,counter?['last']:undefined,['updatedAt']),
        db.write(path,row,undefined,undefined,['createdAt','updatedAt']),...feed],result:{id}};
    }
    if(action==='directoryUpdateStaff'||action==='directorySetStaffActive'){
      if(!safeId(body.id))fail(400,'Invalid staff ID.');
      const path='staff/'+body.id,current=await db.get(path,tx);
      if(!current)fail(404,'Staff record no longer exists.');
      const patch=action==='directoryUpdateStaff'?staffInput(body.fields):{active:body.active};
      if(typeof (patch.active??current.data.active)!=='boolean'||action==='directorySetStaffActive'&&typeof body.active!=='boolean')fail(400,'Invalid staff status.');
      const feed=await directoryMutationWrites(db,tx,path,current.data,{...current.data,...patch});
      return {writes:[db.write(path,patch,current.version,Object.keys(patch),['updatedAt']),...feed],result:{id:body.id}};
    }
    if(action==='directoryUpdateLegacyStudent'){
      const id=body.id;
      const allowed=['admissionNo','fullName','classId','guardianName','guardianPhone','gender','rollNo'];
      const fields=body.fields;
      if(!safeId(id)||!fields||typeof fields!=='object'||Array.isArray(fields)||
         Object.keys(fields).length!==allowed.length||allowed.some(k=>typeof fields[k]!=='string'||fields[k].length>2000))fail(400,'Invalid student details.');
      const path='students/'+id,current=await db.get(path,tx);
      if(!current)fail(404,'Student record no longer exists.');
      const d=current.data,fullName=fields.fullName.trim(),classId=fields.classId;
      if(!fullName||!safeId(classId)||d.status==='draft')fail(400,'Select an admitted student and valid class.');
      if(fields.admissionNo!==(d.admissionNo??id)||fields.rollNo.trim()!==(d.rollNo??''))fail(409,'Registration and roll numbers cannot be changed.');
      if(d.classId!==classId)fail(409,'Use Students → Promotion to change class placement.');
      const klass=await db.get('classes/'+classId,tx);
      if(!klass)fail(409,'Class no longer exists.');
      const patch={fullName,searchName:fullName.toLowerCase(),guardianName:fields.guardianName.trim(),guardianPhone:fields.guardianPhone.trim(),gender:fields.gender};
      const next={...d,...patch},rosterPath='class_rosters/'+classId+'/students/'+id,inventoryPath='inventory_student_directory/'+id,childPath='parent_children/'+id,profilePath='parent_profiles/'+id;
      const roster={studentId:id,fullName,guardianName:patch.guardianName,rollNo:d.rollNo??'',classId,active:d.active!==false};
      const child={fullName,guardianName:patch.guardianName,classId,className:[klass.data.name,klass.data.section].filter(v=>typeof v==='string'&&v).join(' – ')||classId};
      const profile={fullName,admissionNo:d.admissionNo??id,rollNo:d.rollNo??'',gender:patch.gender,status:d.status??'admitted',active:d.active!==false,classId};
      const studentDetails=d.details?.student,academic=d.details?.academic;
      for(const k of ['dateOfBirth','nationality'])if(typeof studentDetails?.[k]==='string')profile[k]=studentDetails[k];
      if(typeof academic?.admissionDate==='string')profile.admissionDate=academic.admissionDate;
      else if(typeof d.admittedAt==='string')profile.admissionDate=d.admittedAt.slice(0,10);
      const writes=[db.write(path,patch,current.version,Object.keys(patch),['updatedAt'])];
      for(const [p,row,merge,stamp] of [[rosterPath,roster,true,['updatedAt']],[inventoryPath,roster,false,['updatedAt']],[childPath,child,true,[]],[profilePath,profile,false,[]]]){
        const old=await db.get(p,tx);
        writes.push(db.write(p,row,old?.version,old&&merge?Object.keys(row):undefined,stamp));
      }
      writes.push(...await directoryMutationWrites(db,tx,path,d,next));
      return {writes,result:{id}};
    }
    if(action==='directorySetStudentActive'){
      if(!safeId(body.id)||typeof body.active!=='boolean')fail(400,'Invalid student status.');
      const path='students/'+body.id,current=await db.get(path,tx);
      if(!current)fail(404,'Student record no longer exists.');
      const d=current.data;
      if(d.enrollmentStatus!=null||d.status==='draft')fail(409,'Use the new student status workflow.');
      await requireStudentFinancialClearance(db,tx,body.id);
      if(!body.active)fail(409,'Complete Student exit clearance before archiving a student.');
      const patch={active:body.active},writes=[db.write(path,patch,current.version,['active'],['updatedAt'])];
      if(d.classId){
        if(!safeId(d.classId))fail(409,'Invalid class placement.');
        const rosterPath='class_rosters/'+d.classId+'/students/'+body.id,old=await db.get(rosterPath,tx);
        const row={studentId:body.id,fullName:d.fullName??'',guardianName:d.guardianName??'',rollNo:d.rollNo??'',classId:d.classId,active:body.active};
        writes.push(db.write(rosterPath,row,old?.version,old?Object.keys(row):undefined,['updatedAt']));
      }
      writes.push(...await directoryMutationWrites(db,tx,path,d,{...d,...patch}));
      return {writes,result:{id:body.id,active:body.active}};
    }
    if(!safeId(body.id)||typeof body.active!=='boolean')fail(400,'Invalid class status.');
    const path='classes/'+body.id,current=await db.get(path,tx);
    if(!current)fail(404,'Class no longer exists.');
    const patch={active:body.active};
    const feed=await directoryMutationWrites(db,tx,path,current.data,{...current.data,...patch});
    return {writes:[db.write(path,patch,current.version,['active'],['updatedAt']),...feed],result:{id:body.id,active:body.active}};
  },{retryAborted:true});
}
