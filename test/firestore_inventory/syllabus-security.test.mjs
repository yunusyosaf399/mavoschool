import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test, before, beforeEach, after } from 'node:test';
import { initializeTestEnvironment, assertFails, assertSucceeds } from '@firebase/rules-unit-testing';
import { doc, setDoc, updateDoc, deleteDoc, getDoc, getDocs, collection, query, where, serverTimestamp, Timestamp, writeBatch } from 'firebase/firestore';
const ownerId='tQt6vca2zuagZipvknBwcmSRcrc2', teacherId='teacher-test', parentId='parent-test', otherId='other-teacher';
let env;
const db=uid=>env.authenticatedContext(uid).firestore();
const yearId='year-test', c='grade-4-a', s='math';
const planPath='syllabus_classes/'+c+'/years/'+yearId+'/plans/'+s;
const year={title:'2026–2027',start:'2026-04-01',end:'2027-03-31',terms:['First Term','Mid Term','Final Term'],status:'active'};
const topic={id:'topic-a',chapter:'Numbers',topic:'Addition',periods:10,due:'2026-05-01',term:'First Term',pages:'1–5',objective:'Add numbers'};
before(async()=>{env=await initializeTestEnvironment({projectId:'demo-suffah-academic',firestore:{host:'127.0.0.1',port:8080,rules:readFileSync('../../firestore.rules','utf8')}});});
after(async()=>{if(env)await env.cleanup();});
beforeEach(async()=>{
  await env.clearFirestore();
  await env.withSecurityRulesDisabled(async context=>{
    const d=context.firestore();
    for(const [uid,staffId] of [[teacherId,'staff-a'],[otherId,'staff-b']]){
      await setDoc(doc(d,'users',uid),{role:'teacher',staffId,active:true,permissions:{teacher_syllabus:true}});
      await setDoc(doc(d,'staff',staffId),{roleType:'teacher',active:true});
    }
    await setDoc(doc(d,'users',parentId),{role:'parent',active:true,linkedStudentIds:['child-a'],permissions:{parent_syllabus:true}});
    await setDoc(doc(d,'students','child-a'),{classId:c,status:'admitted',active:true});
    await setDoc(doc(d,'classes',c),{active:true});
    await setDoc(doc(d,'classes',c,'subjects',s),{active:true,name:'Mathematics'});
    await setDoc(doc(d,'teacher_assignments','staff-a__'+c+'__'+s),{staffId:'staff-a',classId:c,subjectId:s,subject:'Mathematics',active:true});
    await setDoc(doc(d,'academic_years',yearId),{...year,updatedAt:Timestamp.now()});
    await setDoc(doc(d,planPath),{classId:c,yearId,subjectId:s,subject:'Mathematics',className:'Grade 4 A',book:'Math',topics:[topic],published:true,updatedAt:Timestamp.now()});
  });
});
test('academic-year updates require atomic calendar version',async()=>{
  const d=db(ownerId),ref=doc(d,'academic_years','next');
  const value={title:'2027–2028',start:'2027-04-01',end:'2028-03-31',terms:['First Term'],status:'planning',updatedAt:serverTimestamp()};
  await assertFails(setDoc(ref,value));
  const batch=writeBatch(d);
  batch.set(ref,value);
  batch.set(doc(d,'academic_year_control','current'),{revision:1,yearId:'next',updatedAt:serverTimestamp()});
  await assertSucceeds(batch.commit());
  await assertFails(updateDoc(ref,{title:'Changed year',updatedAt:serverTimestamp()}));
});
test('assigned teacher reads curriculum, unrelated teacher cannot',async()=>{
  await assertSucceeds(getDoc(doc(db(teacherId),planPath)));
  await assertFails(getDoc(doc(db(otherId),planPath)));
});
test('parent can read published plans with verified current-class grant, not progress history',async()=>{
  const d=db(parentId);
  await assertSucceeds(setDoc(doc(d,'syllabus_parent_grants',parentId,'classes',c),{studentId:'child-a'}));
  await assertSucceeds(getDocs(query(collection(d,'syllabus_classes',c,'years',yearId,'plans'),where('published','==',true))));
  await assertFails(getDoc(doc(d,planPath+'/progress/current')));
  await assertFails(getDocs(collection(d,planPath+'/progress_history')));
});
test('progress update requires matching immutable history record',async()=>{
  const d=db(teacherId),ref=doc(d,planPath+'/progress/current');
  const next={completed:[],partial:{'topic-a':50},note:'Half taught',updatedBy:teacherId,updatedAt:serverTimestamp(),historyId:'h1'};
  await assertFails(setDoc(ref,next));
  const batch=writeBatch(d);
  batch.set(ref,next);
  batch.set(doc(d,planPath+'/progress_history/h1'),{before:{},after:next,createdBy:teacherId,createdAt:serverTimestamp()});
  await assertSucceeds(batch.commit());
  await assertFails(updateDoc(doc(d,planPath+'/progress_history/h1'),{createdBy:otherId}));
});
test('legacy reservation data is owner-only and immutable',async()=>{
  const d=db(ownerId),ref=doc(d,'assessment_legacy_keys','unique__example');
  await assertSucceeds(setDoc(ref,{kind:'test',sourceIds:['old-test'],sourceCount:1,duplicate:false,createdBy:ownerId,createdAt:serverTimestamp()}));
  await assertFails(getDoc(doc(db(teacherId),'assessment_legacy_keys','unique__example')));
  await assertFails(updateDoc(ref,{sourceCount:2}));
});

test('AI cloud vault is owner-only, requires encrypted envelope and monotonic revision',async()=>{
  const d=db(ownerId),ref=doc(d,'ai_credentials','vault');
  const record={version:1,salt:'AAAAAAAAAAAAAAAAAAAAAA==',nonce:'AAAAAAAAAAAAAAAA',ciphertext:'dGVzdA==',mac:'AAAAAAAAAAAAAAAAAAAAAA==',revision:1,updatedAt:serverTimestamp()};
  await assertFails(setDoc(ref,{apiKey:'fake-plaintext-key',updatedAt:serverTimestamp()}));
  await assertFails(setDoc(doc(db(teacherId),'ai_credentials','vault'),record));
  await assertSucceeds(setDoc(ref,record));
  await assertSucceeds(getDoc(ref));
  for(const uid of [teacherId,parentId,otherId]){
    await assertFails(getDoc(doc(db(uid),'ai_credentials','vault')));
  }
  await assertFails(getDocs(collection(d,'ai_credentials')));
  await assertFails(setDoc(ref,{...record,revision:1,updatedAt:serverTimestamp()}));
  await assertSucceeds(setDoc(ref,{...record,revision:2,updatedAt:serverTimestamp()}));
  await assertFails(updateDoc(ref,{apiKey:'fake-plaintext-key',revision:3,updatedAt:serverTimestamp()}));
});


test('weekly timetable reads are scoped to assigned teacher or verified child class',async()=>{
  const col='academic_years/'+yearId+'/timetable';
  const otherClass='grade-5-a';
  await env.withSecurityRulesDisabled(async context=>{
    const d=context.firestore();
    for(const [id,staffId,classId,day] of [['own','staff-a',c,1],['classmate','staff-b',c,2],['other','staff-b',otherClass,5]]){
      await setDoc(doc(d,col,id),{staffId,classId,subjectId:s,subject:'Mathematics',className:classId,weekday:day,startMinute:480,endMinute:520,updatedAt:Timestamp.now()});
    }
  });
  const teacher=db(teacherId),parent=db(parentId);
  const own=await assertSucceeds(getDocs(query(collection(teacher,col),where('staffId','==','staff-a'))));
  assert.deepEqual(own.docs.map(d=>d.id),['own']);
  await assertFails(getDoc(doc(teacher,col,'classmate')));
  await assertFails(getDocs(collection(teacher,col)));
  await assertFails(getDocs(query(collection(teacher,col),where('staffId','==','staff-b'))));
  await assertSucceeds(setDoc(doc(parent,'syllabus_parent_grants',parentId,'classes',c),{studentId:'child-a'}));
  const child=await assertSucceeds(getDocs(query(collection(parent,col),where('classId','==',c))));
  assert.deepEqual(child.docs.map(d=>d.id).sort(),['classmate','own']);
  await assertFails(getDoc(doc(parent,col,'other')));
  await assertFails(getDocs(query(collection(parent,col),where('classId','==',otherClass))));
  await assertFails(getDocs(collection(parent,col)));
  await env.withSecurityRulesDisabled(async context=>{
    await updateDoc(doc(context.firestore(),'students','child-a'),{classId:otherClass});
  });
  await assertFails(getDocs(query(collection(parent,col),where('classId','==',c))));
});


test('only one active daily or weekly timetable; archive hides periods and permits scoped deletion',async()=>{
  const owner=db(ownerId),teacher=db(teacherId),parent=db(parentId);
  const root='academic_years/'+yearId;
  const state=doc(owner,root+'/timetable_state/current');
  const legacy=doc(owner,root+'/timetable_schedules/legacy');
  const id='ABCDEFGHIJKLMNOPQRST',other='QRSTUVWXYZABCDEFGHIJ';
  const meta=doc(owner,root+'/timetable_schedules/'+id),next=doc(owner,root+'/timetable_schedules/'+other);
  const fields=(mode,status)=>({mode,status,days:[1,2,3,4,5,6],fridayEnd:720,updatedAt:serverTimestamp()});
  await assertSucceeds(getDoc(doc(teacher,state.path)));
  await assertFails(setDoc(meta,fields('daily','active')));
  const init=writeBatch(owner);init.set(legacy,fields('weekly','archived'));init.set(state,{activeId:'',updatedAt:serverTimestamp()});
  await assertSucceeds(init.commit());
  const create=writeBatch(owner);create.set(meta,fields('daily','active'));create.update(state,{activeId:id,updatedAt:serverTimestamp()});
  await assertSucceeds(create.commit());
  await assertFails(setDoc(next,fields('weekly','active')));
  const replace=writeBatch(owner);replace.set(next,fields('weekly','active'));replace.update(state,{activeId:other,updatedAt:serverTimestamp()});
  await assertFails(replace.commit());
  const col=root+'/timetable_schedules/'+id+'/periods';
  const lock=doc(owner,root+'/timetable_schedules/'+id+'/control/current');
  const row=doc(owner,col,'period-a');
  const value={assignmentId:'staff-a__'+c+'__'+s,staffId:'staff-a',classId:c,className:'Grade 4 A',subjectId:s,subject:'Mathematics',weekday:1,startMinute:480,endMinute:520,updatedAt:serverTimestamp()};
  await assertFails(setDoc(row,value));
  const invalid=writeBatch(owner);invalid.set(row,{...value,weekday:2});invalid.set(lock,{revision:1,entryId:'period-a',updatedAt:serverTimestamp()});
  await assertFails(invalid.commit());
  const publish=writeBatch(owner);publish.set(row,value);publish.set(lock,{revision:1,entryId:'period-a',updatedAt:serverTimestamp()});
  await assertSucceeds(publish.commit());
  await assertSucceeds(getDocs(query(collection(teacher,col),where('staffId','==','staff-a'))));
  await assertFails(getDocs(collection(teacher,col)));
  await assertSucceeds(setDoc(doc(parent,'syllabus_parent_grants',parentId,'classes',c),{studentId:'child-a'}));
  await assertSucceeds(getDocs(query(collection(parent,col),where('classId','==',c))));
  await assertFails(deleteDoc(doc(teacher,row.path)));
  await assertFails(deleteDoc(row));
  await assertFails(updateDoc(meta,{status:'archived',updatedAt:serverTimestamp()}));
  const archive=writeBatch(owner);archive.update(meta,{status:'archived',updatedAt:serverTimestamp()});archive.update(state,{activeId:'',updatedAt:serverTimestamp()});
  await assertSucceeds(archive.commit());
  await assertFails(getDoc(doc(teacher,row.path)));
  await assertFails(getDoc(doc(parent,row.path)));
  await assertSucceeds(getDoc(row));
  await assertSucceeds(deleteDoc(row));
  await assertSucceeds(updateDoc(meta,{status:'deleted',updatedAt:serverTimestamp()}));
  const newSchedule=writeBatch(owner);newSchedule.set(next,fields('weekly','active'));newSchedule.update(state,{activeId:other,updatedAt:serverTimestamp()});
  await assertSucceeds(newSchedule.commit());
  await assertFails(updateDoc(meta,{status:'active',updatedAt:serverTimestamp()}));
});


test('production blocks direct teacher correction and all client approval writes',async()=>{
  const owner=db(ownerId),teacher=db(teacherId);
  await env.withSecurityRulesDisabled(async context=>{
    const d=context.firestore();
    await setDoc(doc(d,'school_admin_control','mode'),{mode:'production'});
    await setDoc(doc(d,'users','it-production'),{role:'it_admin',active:true,permissions:{it_reset:true}});
    await setDoc(doc(d,'classwork','work-a'),{staffId:'staff-a',classId:c,subject:'Mathematics',teacherUid:teacherId,kind:'assignment',title:'Work',instructions:'Original',dueDate:'2026-12-02',active:true});
  });
  await assertSucceeds(getDoc(doc(teacher,'school_admin_control','mode')));
  await assertFails(updateDoc(doc(teacher,'classwork','work-a'),{instructions:'Changed',updatedAt:serverTimestamp()}));
  await assertFails(setDoc(doc(teacher,'school_change_requests','forged'),{status:'applied'}));
  await assertFails(setDoc(doc(owner,'school_change_requests','forged'),{status:'applied'}));
  await assertFails(updateDoc(doc(owner,'school_admin_control','mode'),{mode:'development',updatedBy:ownerId,updatedAt:serverTimestamp()}));
  await assertFails(getDoc(doc(db('it-production'),'students','child-a')));
  await assertFails(deleteDoc(doc(db('it-production'),'students','child-a')));
});


test('grade policy validates weights, one mapping per class, teacher read scope',async()=>{
  const owner=db(ownerId),teacher=db(teacherId),other=db(otherId);
  await env.withSecurityRulesDisabled(async context=>{
    await setDoc(doc(context.firestore(),'teacher_class_links','staff-a__'+c),{staffId:'staff-a',classId:c,active:true});
  });
  const policy={name:'Term grading',weights:{term:70,first:0,mid:0,final:0,tests:10,homework:5,assignment:5,attendance:5,activities:5},thresholds:[90,80,70,60,50,0]};
  const ref=doc(owner,'grade_policies','p1');
  const template={policy,createdBy:ownerId,createdAt:serverTimestamp()};
  await assertFails(setDoc(ref,{...template,policy:{...policy,weights:{...policy.weights,term:71}}}));
  await assertFails(setDoc(doc(teacher,'grade_policies','p1'),{...template,createdBy:teacherId}));
  await assertSucceeds(setDoc(ref,template));
  const classRef=doc(owner,'grade_class_policies',c);
  const assigned={policyId:'p1',policy,assignedBy:ownerId,assignedAt:serverTimestamp()};
  await assertFails(setDoc(classRef,{...assigned,policy:{...policy,name:'Tampered'}}));
  await assertSucceeds(setDoc(classRef,assigned));
  await assertSucceeds(getDoc(doc(teacher,'grade_class_policies',c)));
  await assertFails(getDoc(doc(other,'grade_class_policies',c)));
  await assertFails(getDocs(collection(teacher,'grade_class_policies')));
  await assertFails(updateDoc(doc(teacher,'grade_class_policies',c),{assignedBy:teacherId}));
  await assertFails(updateDoc(ref,{'policy.name':'Changed'}));
});
test('issued DMC serial and snapshot cannot be replaced or deleted; inputs locked',async()=>{
  const owner=db(ownerId),teacher=db(teacherId);
  const cycle='2026_first',id=cycle+'__'+c+'__child-a';
  const policy={name:'Term grading',weights:{term:100,first:0,mid:0,final:0,tests:0,homework:0,assignment:0,attendance:0,activities:0},thresholds:[90,80,70,60,50,0]};
  await env.withSecurityRulesDisabled(async context=>{
    const d=context.firestore();
    await setDoc(doc(d,'exam_term_cycles',cycle),{status:'closed',classIds:[c]});
    await setDoc(doc(d,'grade_class_policies',c),{policyId:'p1',policy});
  });
  const card={serial:'DMC/'+cycle+'/'+c+'/child-a',cycleId:cycle,classId:c,className:'Grade 4 A',studentId:'child-a',
    studentName:'Student',guardianName:'Guardian',rollNo:'1',title:'First Term',academicYear:'2026–2027',policyId:'p1',policy,
    periodStart:'2026-04-01',periodEnd:'2026-06-30',subjects:[{subject:'Mathematics',actual:{obtained:80,maximum:100},calculated:80,grade:'A'}],
    actualTotal:80,actualMaximum:100,calculatedTotal:80,calculatedMaximum:100,percentage:80,grade:'A',issuedBy:ownerId,issueDate:'2026-07-01',issuedAt:serverTimestamp()};
  const ref=doc(owner,'dmc_cards',id);
  await assertFails(setDoc(ref,{...card,serial:'DMC/forged'}));
  await assertFails(setDoc(doc(teacher,'dmc_cards',id),{...card,issuedBy:teacherId}));
  await assertFails(setDoc(ref,card));
  await env.withSecurityRulesDisabled(async context=>{
    await setDoc(doc(context.firestore(),'dmc_cards',id),{...card,issuedAt:serverTimestamp()});
  });
  await assertFails(updateDoc(ref,{percentage:99}));
  await assertFails(deleteDoc(ref));
  await assertFails(getDoc(doc(teacher,'dmc_cards',id)));
  await assertFails(setDoc(doc(owner,'dmc_component_scores',id),{cycleId:cycle,classId:c,studentId:'child-a',scores:{},updatedBy:ownerId,updatedAt:serverTimestamp()}));
});

// A removed profile must not regain access merely because a stale active flag
// remains true. Owner is an intentionally pinned recovery identity.
test('removed active principal, examiner and teacher are denied protected data',async()=>{
  await env.withSecurityRulesDisabled(async context=>{
    const d=context.firestore();
    await setDoc(doc(d,'students','private-a'),{active:true,status:'admitted',classId:c});
    await setDoc(doc(d,'examinations','private-paper'),{active:true,resultStatus:'draft',classId:c,staffId:'staff-a'});
    await setDoc(doc(d,'users','removed-principal'),{role:'principal',active:true,removed:true});
    await setDoc(doc(d,'users','removed-examiner'),{role:'examiner',active:true,removed:true});
    await updateDoc(doc(d,'users',teacherId),{removed:true});
    await setDoc(doc(d,'users','active-principal'),{role:'principal',active:true});
  });
  await assertSucceeds(getDoc(doc(db('active-principal'),'students','private-a')));
  await assertFails(getDoc(doc(db('removed-principal'),'students','private-a')));
  await assertFails(getDoc(doc(db('removed-examiner'),'examinations','private-paper')));
  await assertFails(getDoc(doc(db(teacherId),'staff','staff-a')));
  await assertFails(getDoc(doc(db(teacherId),planPath)));
});

test('attendance transaction can check only a missing mark on its assigned roster',async()=>{
  await env.withSecurityRulesDisabled(async context=>{
    const d=context.firestore();
    await setDoc(doc(d,'attendance_teacher_links','staff-a'),{active:true,classId:c,staffId:'staff-a'});
    await setDoc(doc(d,'attendance_class_assignments',c),{active:true,staffId:'staff-a',classId:c});
    await setDoc(doc(d,'class_rosters',c,'students','child-a'),{active:true,studentId:'child-a'});
  });
  const d=db(teacherId),dayId=c+'_20261212',ref=doc(d,'attendance_days',dayId,'marks','child-a');
  const absent=await assertSucceeds(getDoc(ref));assert.equal(absent.exists(),false);
  await assertFails(getDoc(doc(d,'attendance_days','other_20261212','marks','child-a')));
  await assertFails(getDoc(doc(d,'attendance_days',dayId,'marks','foreign-student')));
  await assertFails(getDoc(doc(db(otherId),'attendance_days',dayId,'marks','child-a')));
  const batch=writeBatch(d);
  batch.set(doc(d,'attendance_days',dayId),{classId:c,date:'2026-12-12',lastEditedBy:teacherId,lastEditedAt:serverTimestamp()});
  batch.set(ref,{studentId:'child-a',classId:c,date:'2026-12-12',status:'present',updatedBy:teacherId,updatedAt:serverTimestamp()});
  batch.set(doc(d,'parent_attendance','child-a','days',dayId),{studentId:'child-a',classId:c,date:'2026-12-12',status:'present'});
  await assertSucceeds(batch.commit());
  assert.equal((await assertSucceeds(getDoc(ref))).data().status,'present');
});

test('private exam authoring drafts and banks are isolated and versioned',async()=>{
  const ref=doc(db(teacherId),'exam_authoring',teacherId,'records','draft_e');
  const value={kind:'draft',scope:'exam-e',payload:'{"version":1}',revision:1,updatedAt:serverTimestamp()};
  await assertSucceeds(setDoc(ref,value));
  await assertSucceeds(getDoc(ref));
  await assertFails(getDoc(doc(db(otherId),ref.path)));
  await assertFails(getDoc(doc(db(parentId),ref.path)));
  await assertFails(setDoc(doc(db(otherId),ref.path),value));
  await assertFails(updateDoc(ref,{payload:'changed',updatedAt:serverTimestamp()}));
  await assertSucceeds(updateDoc(ref,{payload:'changed',revision:2,updatedAt:serverTimestamp()}));
  await env.withSecurityRulesDisabled(async context=>updateDoc(doc(context.firestore(),'users',teacherId),{permissions:{teacher_academics:false}}));
  await assertFails(getDoc(ref));
});

test('substitution data remains owner-managed and assigned-teacher readable only',async()=>{
  const base='academic_years/'+yearId+'/substitution_assignments/2026-05-01_p1';
  const value={periodId:'p1',staffId:'staff-b',classId:c,className:'Grade 4 A',subject:'Math',
    startMinute:480,endMinute:520,substituteId:'staff-a',date:'2026-05-01',scheduleId:'legacy',timetableRevision:1,updatedAt:serverTimestamp()};
  await assertFails(setDoc(doc(db(teacherId),base),value));
  await assertSucceeds(setDoc(doc(db(ownerId),base),value));
  await assertSucceeds(getDoc(doc(db(teacherId),base)));
  await assertFails(getDoc(doc(db(otherId),base)));
  await assertFails(getDoc(doc(db(parentId),base)));
  await assertSucceeds(getDocs(query(collection(db(teacherId),'academic_years',yearId,'substitution_assignments'),where('substituteId','==','staff-a'))));
});

test('daily lesson plans are private to authorized staff and completion requires a teaching log',async()=>{
  const d=db(teacherId),ref=doc(d,planPath+'/daily_lesson_plans/p1');
  const value={date:'2026-05-01',topicId:'topic-a',topic:'Addition',objective:'Add numbers',activities:'Practice',homework:'Exercise',periods:1,status:'planned',createdBy:teacherId,createdAt:serverTimestamp(),updatedAt:serverTimestamp()};
  await assertSucceeds(setDoc(ref,value));
  await assertFails(getDoc(doc(db(parentId),ref.path)));
  await assertFails(getDoc(doc(db(otherId),ref.path)));
  await assertFails(updateDoc(ref,{status:'completed',finishedBy:teacherId,updatedAt:serverTimestamp()}));
  const batch=writeBatch(d);
  batch.update(ref,{status:'completed',finishedBy:teacherId,updatedAt:serverTimestamp()});
  batch.set(doc(d,planPath+'/lessons/p1'),{date:value.date,topicId:value.topicId,topic:value.topic,periods:1,notes:'Taught',createdBy:teacherId,createdAt:serverTimestamp()});
  await assertSucceeds(batch.commit());
  await assertFails(updateDoc(ref,{status:'cancelled',finishedBy:teacherId,updatedAt:serverTimestamp()}));
});

test('homework submission is linked-child only and teacher review does not modify marks',async()=>{
  const work='homework-test';
  await env.withSecurityRulesDisabled(async context=>{
    const d=context.firestore();
    await updateDoc(doc(d,'users',parentId),{permissions:{parent_exams:true}});
    await setDoc(doc(d,'classwork',work),{active:true,kind:'homework',classId:c,staffId:'staff-a',assignmentId:'staff-a__'+c+'__'+s,subject:'Mathematics'});
  });
  const ref='classwork/'+work+'/submissions/child-a';
  const value={studentId:'child-a',classId:c,answer:'My answer',status:'submitted',submittedBy:parentId,submittedAt:serverTimestamp()};
  await assertSucceeds(setDoc(doc(db(parentId),ref),value));
  await assertFails(setDoc(doc(db(parentId),'classwork/'+work+'/submissions/foreign'),{...value,studentId:'foreign'}));
  await assertFails(updateDoc(doc(db(parentId),ref),{answer:'Changed'}));
  await assertSucceeds(getDoc(doc(db(teacherId),ref)));
  await assertFails(getDoc(doc(db(otherId),ref)));
  await assertFails(updateDoc(doc(db(parentId),ref),{status:'reviewed',feedback:'Fake',reviewedBy:parentId,reviewedAt:serverTimestamp()}));
  await assertSucceeds(updateDoc(doc(db(teacherId),ref),{status:'reviewed',feedback:'Good work',reviewedBy:teacherId,reviewedAt:serverTimestamp()}));
  await assertSucceeds(getDoc(doc(db(parentId),ref)));
  await assertFails(updateDoc(doc(db(teacherId),ref),{feedback:'Changed'}));
});

test('staff leave and attendance writes are server-only; legacy reads stay scoped',async()=>{
  const day='teacher_leave_days/2027-01-05',path=day+'/requests/staff-a';
  const value={date:'2027-01-05',staffId:'staff-a',reason:'Private leave',status:'pending',requestedBy:teacherId};
  await env.withSecurityRulesDisabled(async context=>{
    await setDoc(doc(context.firestore(),path),value);
    await setDoc(doc(context.firestore(),day),{approvedStaffIds:['staff-a']});
  });
  await assertSucceeds(getDoc(doc(db(teacherId),path)));
  await assertFails(getDoc(doc(db(otherId),path)));
  await assertFails(getDoc(doc(db(parentId),path)));
  await assertFails(updateDoc(doc(db(teacherId),path),{status:'approved'}));
  await assertFails(updateDoc(doc(db(ownerId),path),{status:'approved'}));
  await assertFails(setDoc(doc(db(teacherId),day+'/requests/staff-b'),value));
  await assertSucceeds(getDoc(doc(db(ownerId),day)));
  await assertFails(getDoc(doc(db(teacherId),day)));
  await assertFails(setDoc(doc(db(ownerId),'staff_attendance_days/2027-01-05'),{marks:{}}));
});

test('only owner may reset an archived, active or planned syllabus; other years stay intact',async()=>{
  const owner=db(ownerId),teacher=db(teacherId),parent=db(parentId),principal=db('principal-reset');
  const children=['daily_lesson_plans','lessons','revisions','resources','resource_files','topic_results','progress_history','progress','assessments'];
  const lockPath='academic_years/'+yearId+'/syllabus_reset/current';
  const otherYear='untouched-year',otherPlan='syllabus_classes/'+c+'/years/'+otherYear+'/plans/'+s;
  await env.withSecurityRulesDisabled(async context=>{
    const d=context.firestore();
    await setDoc(doc(d,'users','principal-reset'),{role:'principal',active:true,permissions:{principal_syllabus:true}});
    await setDoc(doc(d,'academic_years',otherYear),{...year,status:'planning'});
    await setDoc(doc(d,otherPlan),{yearId:otherYear,published:true});
    for(const name of children)await setDoc(doc(d,planPath,name,'current'),{sample:true});
  });
  const lock=()=>({token:'ABCDEFGHIJKLMNOPQRST',startedAt:serverTimestamp()});
  await assertFails(deleteDoc(doc(owner,planPath)));
  for(const d of [teacher,parent,principal])await assertFails(setDoc(doc(d,lockPath),lock()));
  await assertSucceeds(setDoc(doc(owner,lockPath),lock()));
  for(const d of [teacher,parent,principal]){
    await assertFails(deleteDoc(doc(d,planPath)));
    await assertFails(deleteDoc(doc(d,planPath,'lessons','current')));
  }
  const lesson={date:'2026-05-01',topicId:'topic-a',topic:'Addition',periods:1,notes:'',createdBy:teacherId,createdAt:serverTimestamp()};
  await assertFails(setDoc(doc(teacher,planPath,'lessons','new'),lesson));
  await assertFails(deleteDoc(doc(owner,otherPlan)));
  await env.withSecurityRulesDisabled(async context=>{
    await updateDoc(doc(context.firestore(),'academic_years',yearId),{status:'archived'});
  });
  for(const name of children)await assertSucceeds(deleteDoc(doc(owner,planPath,name,'current')));
  await assertSucceeds(deleteDoc(doc(owner,planPath)));
  await assertSucceeds(deleteDoc(doc(owner,lockPath)));
  assert.equal((await getDoc(doc(owner,otherPlan))).exists(),true);
  assert.equal((await getDoc(doc(owner,'academic_years',yearId))).exists(),true);
  assert.equal((await getDoc(doc(owner,planPath))).exists(),false);
  // A planning year is also eligible, and its own reset does not affect others.
  const nextLock='academic_years/'+otherYear+'/syllabus_reset/current';
  await assertSucceeds(setDoc(doc(owner,nextLock),lock()));
  await assertSucceeds(deleteDoc(doc(owner,otherPlan)));
  await assertSucceeds(deleteDoc(doc(owner,nextLock)));
});

test('document studio library is private and metadata/content writes are atomic',async()=>{
  const owner=db(ownerId),principal=db('studio-principal'),teacher=db(teacherId);
  await env.withSecurityRulesDisabled(async context=>{
    await setDoc(doc(context.firestore(),'users','studio-principal'),{role:'principal',active:true});
  });
  const path='school_document_designs/'+ownerId+'/items/design-one';
  const meta=doc(owner,path),content=doc(owner,path+'/content/current');
  const record={name:'Letterhead',kind:'template',revision:1,updatedAt:serverTimestamp()};
  await assertFails(setDoc(meta,record));
  await assertFails(setDoc(content,{payload:'{}',revision:1}));
  const batch=writeBatch(owner);batch.set(meta,record);batch.set(content,{payload:'{}',revision:1});
  await assertSucceeds(batch.commit());
  await assertSucceeds(getDoc(meta));await assertSucceeds(getDoc(content));
  for(const d of [principal,teacher]){
    await assertFails(getDoc(doc(d,path)));
    await assertFails(getDoc(doc(d,path+'/content/current')));
    await assertFails(deleteDoc(doc(d,path)));
  }
  const own='school_document_designs/studio-principal/items/design-two';
  const principalBatch=writeBatch(principal);
  principalBatch.set(doc(principal,own),record);
  principalBatch.set(doc(principal,own+'/content/current'),{payload:'{}',revision:1});
  await assertSucceeds(principalBatch.commit());
  await assertFails(getDoc(doc(owner,own)));
  const teacherOwn='school_document_designs/'+teacherId+'/items/design-three';
  const teacherBatch=writeBatch(teacher);teacherBatch.set(doc(teacher,teacherOwn),record);
  teacherBatch.set(doc(teacher,teacherOwn+'/content/current'),{payload:'{}',revision:1});
  await assertFails(teacherBatch.commit());
  await assertFails(deleteDoc(meta));
  const remove=writeBatch(owner);remove.delete(content);remove.delete(meta);await assertSucceeds(remove.commit());
});
