'use strict';
const {createHash}=require('node:crypto');

function schoolDate(now){
  return new Date(now.getTime()+5*60*60*1000).toISOString().slice(0,10);
}
function deadlineState(due,today){
  if(typeof due!=='string'||!/^\d{4}-\d{2}-\d{2}$/.test(due))return null;
  const days=(Date.parse(due+'T00:00:00Z')-Date.parse(today+'T00:00:00Z'))/86400000;
  return days<0?'overdue':days<=7?'upcoming':null;
}
function alertId(parts){return createHash('sha256').update(JSON.stringify(parts)).digest('hex');}
function active(u,permission){return u.active===true&&u.removed!==true&&u.permissions?.[permission]!==false;}

// Run once daily; deterministic notice IDs make retries idempotent.
// Parent notices contain curriculum changes only, not teacher progress or marks.
async function runAcademicNotices(db,now,serverTimestamp,ownerId){
  const today=schoolDate(now);
  const [years,classes,users,assignments,students,staffProfiles]=await Promise.all([
    db.collection('academic_years').where('status','==','active').get(),
    db.collection('classes').where('active','==',true).get(),
    db.collection('users').where('active','==',true).get(),
    db.collection('teacher_assignments').where('active','==',true).get(),
    db.collection('students').get(),
    db.collection('staff').where('active','==',true).get(),
  ]);
  const children=new Map(students.docs.map(d=>[d.id,d.data()]));
  const teachers=new Map(),parents=new Map(),admins=new Set([ownerId]);
  const activeTeachers=new Set(staffProfiles.docs.filter(d=>d.data().roleType==='teacher').map(d=>d.id));
  const userList=users.docs.map(d=>({...d.data(),id:d.id}));
  for(const u of userList){
    if(u.role==='principal'&&active(u,'principal_syllabus'))admins.add(u.id);
    if(u.role==='teacher'&&active(u,'teacher_syllabus')&&typeof u.staffId==='string'&&activeTeachers.has(u.staffId)){
      if(!teachers.has(u.staffId))teachers.set(u.staffId,new Set());
      teachers.get(u.staffId).add(u.id);
    }
    if(u.role==='parent'&&active(u,'parent_syllabus')){
      for(const id of Array.isArray(u.linkedStudentIds)?u.linkedStudentIds:[]){
        const child=children.get(id);
        if(!child||child.active===false||(child.status??'admitted')!=='admitted'||typeof child.classId!=='string')continue;
        if(!parents.has(child.classId))parents.set(child.classId,new Set());
        parents.get(child.classId).add(u.id);
      }
    }
  }
  const assigned=new Map();
  for(const doc of assignments.docs){
    const d=doc.data(),key=d.classId+'|'+d.subjectId;
    if(!assigned.has(key))assigned.set(key,new Set());
    for(const uid of teachers.get(d.staffId)||[])assigned.get(key).add(uid);
  }
  let created=0,existing=0;
  const writer=db.bulkWriter();
  const pending=[],errors=[];
  function emit(uid,key,fields){
    const ref=db.collection('academic_inboxes').doc(uid).collection('academic_notices').doc(alertId(key));
    pending.push(writer.create(ref,{...fields,createdAt:serverTimestamp(),read:false}).then(()=>{created++;},e=>{
      if(e.code===6||e.code==='already-exists'){existing++;return;}
      errors.push(e);
    }));
  }
  writer.onWriteError(e=>e.code!==6&&e.failedAttempts<3);
  try{
    for(const year of years.docs){
      const y=year.data();
      if(today<y.start||today>y.end)continue;
      for(const klass of classes.docs){
        const plans=await db.collection('syllabus_classes').doc(klass.id).collection('years').doc(year.id).collection('plans').where('published','==',true).get();
        for(const plan of plans.docs){
          const d=plan.data(),staff=assigned.get(klass.id+'|'+plan.id)||new Set();
          const common={yearId:year.id,classId:klass.id,subjectId:plan.id,subject:String(d.subject||''),className:String(d.className||klass.id)};
          if(typeof d.lastRevisionId==='string'&&d.lastRevisionId){
            for(const uid of new Set([...staff,...(parents.get(klass.id)||[]),...admins])){
              emit(uid,[plan.ref.path,'revision',d.lastRevisionId],{...common,kind:'revision',title:'Curriculum updated',detail:'An approved revision is available in the published syllabus.'});
            }
          }
          const progress=(await plan.ref.collection('progress').doc('current').get()).data()||{};
          const completed=new Set(Array.isArray(progress.completed)?progress.completed:[]);
          const topics=Array.isArray(d.topics)?d.topics:[];
          for(const t of topics){
            if(!t||typeof t.id!=='string'||completed.has(t.id)||Number(progress.partial?.[t.id]||0)>=100)continue;
            const state=deadlineState(t.due,today);
            if(!state)continue;
            for(const uid of new Set([...staff,...admins])){
              emit(uid,[plan.ref.path,t.id,t.due,state],{...common,kind:state,title:state==='overdue'?'Teaching deadline overdue':'Teaching deadline approaching',detail:String(t.topic||'Topic').slice(0,500),due:t.due});
            }
          }
          // Flush regularly rather than retaining an unbounded number of writes.
          if(pending.length>=400){await writer.flush();await Promise.all(pending.splice(0));}
        }
      }
    }
    await writer.flush();
    await Promise.all(pending);
    if(errors.length)throw Error('Academic notice writes failed: '+errors.length);
  }finally{await writer.close();}
  return {created,existing};
}
module.exports={schoolDate,deadlineState,alertId,runAcademicNotices};
