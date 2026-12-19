import {libraryAction,libraryClearance} from '../src/library.js';
import {alumniAction} from '../src/alumni.js';
import {yearClosingAction} from '../src/academic-year-closing.js';
import {disciplineAction} from '../src/student-discipline.js';
import {studentExitAction} from '../src/student-exit.js';
import {directoryManagement} from '../src/directory-management.js';
import test from 'node:test';
import assert from 'node:assert/strict';
import {resetCommit,submit,decide,correctionRequests} from '../src/index.js';
import {OWNER} from '../src/policy.js';
function fixture(mode='production'){
  const docs=new Map();
  let revision=0,commits=0;
  const set=(path,data)=>docs.set(path,{path,version:'v'+(++revision),data:structuredClone(data)});
  set('school_admin_control/mode',{mode});
  set('users/'+OWNER,{role:'owner',active:true});
  set('users/it',{role:'it_admin',active:true,permissions:{it_reset:true}});
  set('users/p',{role:'principal',active:true});
  set('students/s1',{fullName:'Original',searchName:'original',classId:'c1',guardianName:'Parent'});
  set('parent_children/s1',{fullName:'Original',classId:'c1'});
  const db={
    get:async path=>docs.has(path)?structuredClone(docs.get(path)):null,
    query:async (collection,field,value)=>structuredClone([...docs.values()].filter(r=>r.path.split('/').length===2&&r.path.startsWith(collection+'/')&&r.data[field]===value).slice(0,100)),
    queryAll:async (collection,field,value,tx,limit=2000)=>{
      const rows=[...docs.values()].filter(r=>r.path.split('/').length===2&&r.path.startsWith(collection+'/')&&r.data[field]===value);
      if(rows.length>limit)throw Error('Too many records');
      return structuredClone(rows);
    },
    write:(path,data,version,mask,stamp=[],timestampFields=[])=>({path,data,version,mask,stamp,timestampFields}),
    batchGet:async paths=>new Map(paths.filter(p=>docs.has(p)).map(p=>[p,structuredClone(docs.get(p))])),
    promotionQuery:async (collection,tx,{parent='',group=false,field,value,limit=2000}={})=>{
      const rows=[...docs.values()].filter(row=>{
        const parts=row.path.split('/');
        const inCollection=group?parts.at(-2)===collection:parts.slice(0,-1).join('/')===(parent?parent+'/':'')+collection;
        return inCollection&&(!field||row.data[field]===value);
      });
      if(rows.length>limit)throw Error('Enrollment history exceeds safe promotion limits.');
      return structuredClone(rows);
    },
    remove:(path,version)=>({path,version,remove:true}),
    transaction:async fn=>{
      const {writes,result}=await fn('tx');
      for(const w of writes){
        if(w.version)assert.equal(docs.get(w.path)?.version,w.version);
        else assert.equal(docs.has(w.path),false);
      }
      for(const w of writes){
        if(w.remove){docs.delete(w.path);continue;}
        if(w.mask){
          const next={...docs.get(w.path).data};
          for(const field of w.mask){if(Object.hasOwn(w.data,field))next[field]=w.data[field];else delete next[field];}
          set(w.path,next);
        }else set(w.path,w.data);
      }
      commits++;
      return result;
    }
  };
  return {db,docs,set,get commits(){return commits;}};
}
async function approveDiscipline(f,id='s1',caseId='discipline-fixture'){
 const call=(action,extra={},uid=OWNER)=>disciplineAction(f.db,uid,{action:'discipline'+action,id:caseId,...extra});
 const date=new Date(Date.now()+5*3600000).toISOString().slice(0,10);
 await call('Create',{studentId:id,category:'conduct',incidentDate:date,report:'Fixture report',source:'Fixture witness'});
 let revision=0;
 for(const type of ['student_response','review_evidence','guardian_contact','corrective_action']){
   await call('AddEvent',{revision,eventId:'event-'+revision,type,date,note:'Fixture documentation'});
   revision++;
 }
 await call('Decide',{revision,outcome:'dismissal_approved',confirmed:true,note:'Reviewed fixture decision'});
 return caseId;
}
async function completeExit(f,request,requester=OWNER){
 const id=request.id,operationId=request.operationId;
 const disciplineId=request.status==='dismissed'?await approveDiscipline(f,id,'discipline-'+operationId):undefined;
 await studentExitAction(f.db,requester,{action:'studentExitCreate',id,operationId,target:request.status,disciplineId,expectedStatus:request.expectedStatus,expectedChangeId:request.expectedChangeId,reason:request.reason});
 let revision=0;
 for(const department of ['accounts','library','property','academic']){
  await studentExitAction(f.db,OWNER,{action:'studentExitReview',id,operationId,revision:revision++,department,cleared:true,note:'Verified fixture'});
 }
 return studentExitAction(f.db,OWNER,{action:'studentExitFinalize',id,operationId,revision,confirmed:true,note:'Owner verified'});
}
const correction={path:'students/s1',field:'fullName',operation:'update',value:'Corrected',expectedBefore:'Original',reason:'Correct spelling'};
test('request is pending until owner approves; applies one business field and projections atomically',async()=>{
  const f=fixture();
  const r=await submit(f.db,'it',correction);
  assert.equal(f.docs.get('students/s1').data.fullName,'Original');
  await assert.rejects(decide(f.db,'p',{id:r.id,decision:'approve'}));
  await assert.rejects(decide(f.db,'it',{id:r.id,decision:'approve'}));
  const applied=await decide(f.db,OWNER,{id:r.id,decision:'approve'});
  assert.equal(applied.status,'applied');
  assert.equal(f.docs.get('students/s1').data.fullName,'Corrected');
  assert.equal(f.docs.get('students/s1').data.guardianName,'Parent');
  assert.equal(f.docs.get('parent_children/s1').data.fullName,'Corrected');
  assert.equal(f.docs.get('school_change_requests/'+r.id).data.status,'applied');
  await assert.rejects(decide(f.db,OWNER,{id:r.id,decision:'approve'}));
});
test('changed record prevents approval and never overwrites newer data',async()=>{
  const f=fixture();
  const r=await submit(f.db,'it',correction);
  f.set('students/s1',{fullName:'Newer',classId:'c1'});
  assert.equal((await decide(f.db,OWNER,{id:r.id,decision:'approve'})).status,'conflict');
  assert.equal(f.docs.get('students/s1').data.fullName,'Newer');
});
test('production blocks old reset previews, even if created before mode changed',async()=>{
  const f=fixture('development');
  f.set('development_reset_operations/preview',{uid:'it',root:'students',rows:[{path:'students/s1',version:f.docs.get('students/s1').version}],status:'preview',expires:Date.now()+10000});
  f.set('school_admin_control/mode',{mode:'production'});
  await assert.rejects(resetCommit(f.db,'it',{operationId:'preview',confirmation:'DELETE DEVELOPMENT DATA',backupConfirmed:true}));
  assert.equal(f.docs.has('students/s1'),true);
  assert.equal(f.commits,0);
});
test('a suspended requester cannot have a pending change applied',async()=>{
  const f=fixture();
  const r=await submit(f.db,'it',correction);
  f.set('users/it',{role:'it_admin',active:false});
  await assert.rejects(decide(f.db,OWNER,{id:r.id,decision:'approve'}));
  assert.equal(f.docs.get('students/s1').data.fullName,'Original');
});

const feed='school_sync_feeds/students';
const shard=feed+'/snapshot/14'; // bucket('s1') = (115*31+49)%16 = 14
function seedFeed(f,{active=true,name='Original',dirty=false}={}){
  f.set(feed,{schemaVersion:1,category:'Students',enabled:active,mode:active?'atomic_v1':'staging_snapshot',generation:'g1',revision:1,floor:1,rowCount:1,dirty});
  f.set(shard,{generation:'g1',index:14,rows:[{id:'s1',fullName:name,classId:'c1'}]});
}
test('approved name correction commits source, shard, journal and head together',async()=>{
  const f=fixture();seedFeed(f);
  const r=await submit(f.db,'it',correction);
  await decide(f.db,OWNER,{id:r.id,decision:'approve'});
  assert.equal(f.docs.get('students/s1').data.fullName,'Corrected');
  assert.equal(f.docs.get(shard).data.rows[0].fullName,'Corrected');
  assert.equal(f.docs.get(feed).data.revision,2);
  assert.deepEqual(f.docs.get(feed+'/changes/0000000000000002').data,{
    generation:'g1',revision:2,recordId:'s1',operation:'upsert',row:{fullName:'Corrected',classId:'c1'}
  });
});
test('diverged or dirty active feed rejects correction without changing source',async()=>{
  for(const options of [{name:'Stale'},{dirty:true}]){
    const f=fixture();seedFeed(f,options);
    const r=await submit(f.db,'it',correction);
    await assert.rejects(decide(f.db,OWNER,{id:r.id,decision:'approve'}),/reconciliation/);
    assert.equal(f.docs.get('students/s1').data.fullName,'Original');
    assert.equal(f.docs.get('school_change_requests/'+r.id).data.status,'pending');
    assert.equal(f.docs.get(feed).data.revision,1);
  }
});
test('staged feed is marked dirty without enabling it on approval',async()=>{
  const f=fixture();seedFeed(f,{active:false});
  const r=await submit(f.db,'it',correction);
  await decide(f.db,OWNER,{id:r.id,decision:'approve'});
  assert.equal(f.docs.get(feed).data.dirty,true);
  assert.equal(f.docs.get(feed).data.enabled,false);
  assert.equal(f.docs.get(feed).data.revision,1);
});
test('legacy development flag cannot unlock production resets',async()=>{
  const f=fixture('development');seedFeed(f);
  f.set('development_reset_operations/preview',{uid:'it',root:'students',rows:[{path:'students/s1',version:f.docs.get('students/s1').version}],status:'preview',expires:Date.now()+10000});
  await assert.rejects(resetCommit(f.db,'it',{operationId:'preview',confirmation:'DELETE DEVELOPMENT DATA',backupConfirmed:true}));
  assert.equal(f.docs.has('students/s1'),true);
  assert.equal(f.commits,0);
});

test('trusted class creation and activation preserve staging dirty state',async()=>{
  const f=fixture();
  f.set('school_sync_feeds/classes',{schemaVersion:1,category:'Classes',enabled:false,mode:'staging_snapshot',generation:'g1',revision:1,floor:1,rowCount:0});
  const r=await directoryManagement(f.db,OWNER,{action:'directoryCreateClass',name:' Grade 1 ',section:' a '});
  assert.equal(r.id,'grade-1-a');
  assert.deepEqual(f.docs.get('classes/grade-1-a').data,{name:'Grade 1',section:'A',sortKey:'grade 1 a',active:true});
  assert.equal(f.docs.get('school_sync_feeds/classes').data.dirty,true);
  await directoryManagement(f.db,'p',{action:'directorySetClassActive',id:r.id,active:false});
  assert.equal(f.docs.get('classes/'+r.id).data.active,false);
  await assert.rejects(directoryManagement(f.db,OWNER,{action:'directoryCreateClass',name:'Grade 1',section:'A'}));
});
test('trusted directory management refuses unauthorized actors without writes',async()=>{
  const f=fixture();
  f.set('users/t',{role:'teacher',active:true});
  f.set('users/disabled',{role:'principal',active:false});
  for(const uid of ['t','disabled','it','unknown']){
    await assert.rejects(directoryManagement(f.db,uid,{action:'directoryCreateClass',name:'Class 1',section:'A'}));
  }
  assert.equal(f.commits,0);
});
test('student archival preserves roster and emits matching active journal event',async()=>{
  const f=fixture();seedFeed(f);
  f.set('class_rosters/c1/students/s1',{studentId:'s1',classId:'c1',active:true,other:'preserved'});
  f.set('classes/c1',{active:true});
  await completeExit(f,{id:'s1',status:'withdrawn',expectedStatus:'active',expectedChangeId:'',operationId:'archive-test',reason:'Withdrawn'});
  assert.equal(f.docs.get('students/s1').data.active,false);
  assert.equal(f.docs.get('class_rosters/c1/students/s1').data.active,false);
  assert.equal(f.docs.get('class_rosters/c1/students/s1').data.other,'preserved');
  assert.equal(f.docs.get(feed).data.revision,2);
  assert.equal(f.docs.get(feed+'/changes/0000000000000002').data.row.active,false);
});
const staffKeys=['firstName','middleName','lastName','fullName','searchName','roleType','designation','phone','email','alternateEmail','whatsapp','joinDate','qualification','highestQualification','address','guardianName','dateOfBirth','gender','nationality','emergencyContactName','emergencyContactPhone','presentAddress','permanentAddress','city','postalCode','country','educationDetails','subjectSpecialization','experienceYears','previousEmployer'];
const staffFields={...Object.fromEntries(staffKeys.map(k=>[k,''])),firstName:'Example',lastName:'Teacher',roleType:'teacher',designation:'Teacher',phone:'000',joinDate:'2026-01-01'};
test('staff creation allocates unique counter and rejects injected fields',async()=>{
  const f=fixture(),year=new Date().getUTCFullYear();
  const action={action:'directoryCreateStaff',year,fields:staffFields};
  const a=await directoryManagement(f.db,OWNER,action),b=await directoryManagement(f.db,OWNER,action);
  assert.equal(a.id,'EMP-'+year+'-0001');
  assert.equal(b.id,'EMP-'+year+'-0002');
  assert.equal(f.docs.get('counters/staff_registration_'+year).data.last,2);
  assert.equal(f.docs.get('staff/'+a.id).data.fullName,'Example Teacher');
  await assert.rejects(directoryManagement(f.db,OWNER,{...action,fields:{...staffFields,active:false}}));
  assert.equal(f.docs.get('counters/staff_registration_'+year).data.last,2);
  await directoryManagement(f.db,OWNER,{action:'directoryUpdateStaff',id:a.id,fields:{...staffFields,lastName:'Updated'}});
  await directoryManagement(f.db,OWNER,{action:'directorySetStaffActive',id:a.id,active:false});
  assert.equal(f.docs.get('staff/'+a.id).data.fullName,'Example Updated');
  assert.equal(f.docs.get('staff/'+a.id).data.staffNo,a.id);
  assert.equal(f.docs.get('staff/'+a.id).data.active,false);
});

async function draftFixture(){
  const f=fixture(),date=new Date().toISOString().slice(0,10),year=Number(date.slice(0,4));
  f.set('classes/c1',{name:'Grade 1',section:'A',active:true});
  const draft=await directoryManagement(f.db,OWNER,{action:'directoryStartAdmission',year,date});
  const details={student:{firstName:'Example',lastName:'Student',dateOfBirth:'2018-01-01',gender:'Male'},contact:{},guardian:{firstName:'Example',lastName:'Guardian',relationship:'Father',phone:'000'},academic:{classId:'c1',campus:'Main',admissionDate:date},health:{notes:'Private'}};
  const body={action:'directorySaveAdmission',id:draft.id,expectedStatus:'draft',expectedClass:'',expectedActive:false,currentStep:6,complete:true,details};
  return {f,draft,body,date,year};
}
test('admission reserves both immutable counters and writes draft journal atomically',async()=>{
  const f=fixture(),date=new Date().toISOString().slice(0,10),year=Number(date.slice(0,4));
  f.set(feed,{schemaVersion:1,category:'Students',enabled:true,mode:'atomic_v1',generation:'g1',revision:1,floor:1,rowCount:0});
  for(let i=0;i<16;i++)f.set(feed+'/snapshot/'+i,{generation:'g1',index:i,rows:[]});
  const request={action:'directoryStartAdmission',year,date};
  const a=await directoryManagement(f.db,OWNER,request),b=await directoryManagement(f.db,OWNER,request);
  assert.equal(a.id,'ST-'+year+'-0001');
  assert.equal(b.id,'ST-'+year+'-0002');
  assert.equal(a.record.rollNo,'10000');
  assert.equal(b.record.rollNo,'10001');
  assert.equal(f.docs.get(feed).data.rowCount,2);
  assert.equal(f.docs.get(feed).data.revision,3);
  assert.equal(f.docs.get(feed+'/changes/0000000000000002').data.row.status,'draft');
  assert.equal(f.docs.get('counters/student_roll_global').data.last,10001);
});
test('completed admission updates safe parent views roster and inventory atomically',async()=>{
  const {f,draft,body}=await draftFixture(),id=draft.id;
  f.set('parent_children/'+id,{historyClassIds:['previous']});
  await directoryManagement(f.db,OWNER,body);
  const student=f.docs.get('students/'+id).data;
  assert.equal(student.status,'admitted');
  assert.equal(student.rollNo,draft.record.rollNo);
  assert.deepEqual(student.parentUids,[]);
  assert.equal(student.details.health.notes,'Private');
  assert.equal(f.docs.get('class_rosters/c1/students/'+id).data.active,true);
  assert.equal(f.docs.get('inventory_student_directory/'+id).data.classId,'c1');
  assert.equal(f.docs.get('parent_children/'+id).data.className,'Grade 1 – A');
  assert.deepEqual(f.docs.get('parent_children/'+id).data.historyClassIds,['previous']);
  assert.equal(f.docs.get('parent_profiles/'+id).data.fullName,'Example Student');
  assert.equal(f.docs.get('parent_profiles/'+id).data.details,undefined);
  assert.equal(f.docs.get('parent_profiles/'+id).data.guardianPhone,undefined);
  assert.deepEqual(f.docs.get('parent_documents/'+id).data,{photoPath:'',attachments:{}});
});
test('admission rejects stale state, invalid file path, incomplete details and unauthorized user',async()=>{
  const {f,draft,body}=await draftFixture(),id=draft.id;
  f.set('users/t',{role:'teacher',active:true});
  const count=f.commits;
  await assert.rejects(directoryManagement(f.db,'t',body));
  await assert.rejects(directoryManagement(f.db,OWNER,{...body,expectedStatus:'admitted'}));
  await assert.rejects(directoryManagement(f.db,OWNER,{...body,photoPath:'student-photos/another/00000000-0000-0000-0000-000000000000.webp'}));
  await assert.rejects(directoryManagement(f.db,OWNER,{...body,details:{...body.details,guardian:{}}}));
  assert.equal(f.commits,count);
  assert.equal(f.docs.get('students/'+id).data.status,'draft');
});
test('admitted profile edits cannot change class or reactivate archived student',async()=>{
  const {f,draft,body}=await draftFixture(),id=draft.id;
  await directoryManagement(f.db,OWNER,body);
  await completeExit(f,{id,status:'withdrawn',expectedStatus:'active',expectedChangeId:'',operationId:'archive-test',reason:'Withdrawn'});
  const edit={...body,expectedStatus:'admitted',expectedClass:'c1',expectedActive:false};
  await assert.rejects(directoryManagement(f.db,OWNER,{...edit,details:{...body.details,academic:{...body.details.academic,classId:'c2'}}}));
  await directoryManagement(f.db,OWNER,{...edit,complete:false,details:{...body.details,student:{...body.details.student,lastName:'Updated'}}});
  assert.equal(f.docs.get('students/'+id).data.active,false);
  assert.equal(f.docs.get('students/'+id).data.fullName,'Example Updated');
  assert.equal(f.docs.get('class_rosters/c1/students/'+id).data.active,false);
  assert.equal(f.docs.get('parent_profiles/'+id).data.active,false);
});

function promotionFixture({legacy=false}={}){
  const f=fixture();
  const now=new Date();
  const date=new Date(now.getTime()-86400000).toISOString();
  const dateKey=date.slice(0,10);
  const start=new Date(now.getTime()-30*86400000).toISOString();
  f.set('students/s1',{fullName:'Example Student',admissionNo:'s1',rollNo:'10001',guardianName:'Parent',classId:'c1',status:'admitted',active:true,parentUids:['linked-parent'],
    details:{academic:{classId:'c1',academicYear:'2025-2026',term:'Annual'},student:{gender:'Male'},health:{notes:'private'}},
    ...(legacy?{}:{enrollmentStartedAt:start})});
  f.set('classes/c1',{name:'Grade 1',active:true});
  f.set('classes/c2',{name:'Grade 2',active:true});
  f.set('parent_children/s1',{fullName:'Example Student',classId:'c1',historyClassIds:['earlier']});
  f.set('class_rosters/c1/students/s1',{active:true,studentId:'s1',classId:'c1'});
  f.set('attendance_days/day1/marks/s1',{studentId:'s1',classId:'c1',status:'present',date:dateKey});
  f.set('examinations/ex1',{classId:'c1',examDate:dateKey,rosterSnapshot:{s1:{fullName:'Example Student'}}});
  f.set('examinations/ex1/marks/s1',{studentId:'s1',classId:'c1',marks:88});
  f.set('finance_fee_bills/b1',{studentId:'s1',classId:'c1',createdAt:date,status:'unpaid',amountMinor:100});
  f.set('finance_fee_bills/b2',{studentId:'s1',classId:'other',createdAt:date,status:'unpaid'});
  f.set('finance_ledger/r1',{studentId:'s1',sourceType:'fee',sourceId:'b1',amountMinor:20});
  f.set('finance_ledger/r2',{studentId:'s1',sourceType:'fee',sourceId:'b2',amountMinor:10});
  f.set('academic_years/y1',{title:'2025-2026'});
  f.set('syllabus_classes/c1/years/y1/plans/math',{published:true,subject:'Math',book:'Book',topics:[]});
  // Work dates use the same Pakistan-local day convention as the repository.
  const localDay=new Date(Date.parse(date)+5*3600000).toISOString().slice(0,10);
  f.set('attendance_days/day1/marks/s1',{studentId:'s1',classId:'c1',status:'present',date:localDay});
  f.set('classwork/w1',{classId:'c1',createdAt:date,title:'Homework',subject:'Math',active:true,privateField:'secret'});
  f.set('classwork/w2',{classId:'c1',createdAt:new Date(now.getTime()-3*86400000).toISOString(),title:'Earlier work',subject:'Math',active:true});
  const body={action:'directoryPromoteStudent',studentId:'s1',fromClass:'c1',toClass:'c2',academicYear:'2026-2027',term:'Annual',operationId:'op1'};
  return {f,body,start};
}
test('promotion preserves source history and balances while atomically changing placement and feed',async()=>{
  const {f,body,start}=promotionFixture();
  const old=f.docs.get('students/s1').data;
  f.set(feed,{schemaVersion:1,category:'Students',enabled:true,mode:'atomic_v1',generation:'g1',revision:1,floor:1,rowCount:1});
  f.set(shard,{generation:'g1',index:14,rows:[{id:'s1',admissionNo:old.admissionNo,fullName:old.fullName,classId:'c1',rollNo:old.rollNo,status:'admitted',active:true}]});
  const fee=structuredClone(f.docs.get('finance_fee_bills/b1')),mark=structuredClone(f.docs.get('examinations/ex1/marks/s1'));
  const result=await directoryManagement(f.db,OWNER,body);
  const history=f.docs.get('student_enrollment_history/'+result.id).data;
  assert.equal(history.startedAt,start);
  assert.deepEqual(history.records,{attendance:['attendance_days/day1/marks/s1'],exams:['examinations/ex1/marks/s1'],papers:['examinations/ex1'],fees:['finance_fee_bills/b1'],receipts:['finance_ledger/r1']});
  assert.deepEqual(f.docs.get('finance_fee_bills/b1'),fee);
  assert.deepEqual(f.docs.get('examinations/ex1/marks/s1'),mark);
  assert.equal(f.docs.get('students/s1').data.classId,'c2');
  assert.deepEqual(f.docs.get('students/s1').data.parentUids,['linked-parent']);
  assert.equal(f.docs.get('class_rosters/c1/students/s1').data.active,false);
  assert.equal(f.docs.get('class_rosters/c2/students/s1').data.active,true);
  assert.deepEqual(f.docs.get('parent_children/s1').data.historyClassIds,['earlier','c1']);
  assert.equal(f.docs.get('parent_profiles/s1').data.classId,'c2');
  assert.equal(f.docs.get('parent_profiles/s1').data.details,undefined);
  assert.equal(f.docs.get('parent_syllabus_history/s1/items/'+result.id+'_math').data.subject,'Math');
  assert.equal(f.docs.get('parent_classwork_history/s1/items/w1').data.privateField,undefined);
  assert.equal(f.docs.get(feed).data.revision,2);
  assert.equal(f.docs.get(feed+'/changes/0000000000000002').data.row.classId,'c2');
  assert.equal((await directoryManagement(f.db,OWNER,body)).alreadyCompleted,true);
  assert.equal(f.docs.get(feed).data.revision,2);
});
test('legacy enrollment exposes only attendance-verified former classwork to parent',async()=>{
  const {f,body}=promotionFixture({legacy:true});
  const result=await directoryManagement(f.db,OWNER,body);
  assert.equal(f.docs.get('student_enrollment_history/'+result.id).data.legacyStartUnknown,true);
  assert.ok(f.docs.has('parent_classwork_history/s1/items/w1'));
  assert.equal(f.docs.has('parent_classwork_history/s1/items/w2'),false);
  assert.equal(f.docs.get('student_enrollment_history/'+result.id+'/enrollment_work/w2').data.membershipVerified,false);
});
test('promotion refuses non-owner, inactive destination and conflicting operation ID',async()=>{
  const {f,body}=promotionFixture();
  await assert.rejects(directoryManagement(f.db,'p',body));
  f.set('classes/c2',{name:'Grade 2',active:false});
  await assert.rejects(directoryManagement(f.db,OWNER,body));
  assert.equal(f.docs.get('students/s1').data.classId,'c1');
  assert.equal(f.commits,0);
  f.set('classes/c2',{name:'Grade 2',active:true});
  await directoryManagement(f.db,OWNER,body);
  await assert.rejects(directoryManagement(f.db,OWNER,{...body,term:'Term 1'}));
});
test('oversized promotion fails without updating placement or history',async()=>{
  const {f,body}=promotionFixture();
  for(let i=0;i<221;i++)f.set('classwork/extra'+i,{classId:'c1',title:'Work',active:true});
  await assert.rejects(directoryManagement(f.db,OWNER,body),/safe transaction size/);
  assert.equal(f.docs.get('students/s1').data.classId,'c1');
  assert.equal(f.docs.has('student_enrollment_history/op1_s1'),false);
  assert.equal(f.commits,0);
});

test('legacy student edit preserves enrollment, immutable identity and parent history',async()=>{
  const f=fixture();
  f.set('classes/c1',{name:'Grade 1',active:true});
  f.set('students/s1',{admissionNo:'s1',rollNo:'10001',fullName:'Original',classId:'c1',active:true,status:'admitted',parentUids:['linked'],details:{academic:{classId:'c1',academicYear:'2026-2027'}}});
  f.set('parent_children/s1',{historyClassIds:['old'],academicYear:'2026-2027'});
  const body={action:'directoryUpdateLegacyStudent',id:'s1',fields:{admissionNo:'s1',rollNo:'10001',fullName:'Corrected',classId:'c1',guardianName:'Guardian',guardianPhone:'123',gender:'Male'}};
  await assert.rejects(directoryManagement(f.db,'it',body));
  await assert.rejects(directoryManagement(f.db,OWNER,{...body,fields:{...body.fields,rollNo:'10002'}}));
  await assert.rejects(directoryManagement(f.db,OWNER,{...body,fields:{...body.fields,classId:'c2'}}));
  await directoryManagement(f.db,OWNER,body);
  const row=f.docs.get('students/s1').data;
  assert.equal(row.fullName,'Corrected');
  assert.equal(row.rollNo,'10001');
  assert.deepEqual(row.parentUids,['linked']);
  assert.equal(row.details.academic.academicYear,'2026-2027');
  assert.deepEqual(f.docs.get('parent_children/s1').data.historyClassIds,['old']);
  assert.equal(f.docs.get('parent_children/s1').data.academicYear,'2026-2027');
  assert.equal(f.docs.get('parent_profiles/s1').data.guardianPhone,undefined);
  assert.equal(f.docs.get('class_rosters/c1/students/s1').data.fullName,'Corrected');
  assert.equal(f.docs.get('inventory_student_directory/s1').data.fullName,'Corrected');
});

function attendanceFixture(mode='production'){
  const f=fixture(mode);
  f.set('users/t',{role:'teacher',active:true,staffId:'t1',permissions:{teacher_attendance:true}});
  f.set('staff/t1',{active:true,roleType:'teacher'});
  f.set('classes/c1',{active:true});
  f.set('attendance_teacher_links/t1',{active:true,classId:'c1',staffId:'t1'});
  f.set('attendance_class_assignments/c1',{active:true,classId:'c1',staffId:'t1'});
  f.set('attendance_days/c1_20261212',{classId:'c1',date:'2026-12-12'});
  f.set('attendance_days/c1_20261212/marks/s1',{studentId:'s1',classId:'c1',date:'2026-12-12',status:'present'});
  f.set('parent_attendance/s1/days/c1_20261212',{studentId:'s1',classId:'c1',date:'2026-12-12',status:'present'});
  return f;
}
const attendanceCorrection={path:'attendance_days/c1_20261212/marks/s1',field:'status',operation:'update',value:'absent',expectedBefore:'present',reason:'Correct recorded attendance'};
for(const mode of ['development','production'])test('teacher attendance request is visible and approved atomically in '+mode,async()=>{
  const f=attendanceFixture(mode);
  const result=await submit(f.db,'t',attendanceCorrection);
  assert.equal(result.status,'pending');
  assert.equal(f.docs.get(attendanceCorrection.path).data.status,'present');
  const owner=await correctionRequests(f.db,OWNER,f.docs.get('users/'+OWNER).data);
  const teacher=await correctionRequests(f.db,'t',f.docs.get('users/t').data);
  const principal=await correctionRequests(f.db,'p',f.docs.get('users/p').data);
  assert.equal(owner.incoming[0].path,'school_change_requests/'+result.id);
  assert.equal(principal.incoming.length,1);
  assert.equal(teacher.mine.length,1);
  assert.equal(teacher.incoming.length,0);
  await assert.rejects(decide(f.db,'t',{id:result.id,decision:'approve'}));
  assert.equal((await decide(f.db,OWNER,{id:result.id,decision:'approve'})).status,'applied');
  assert.equal(f.docs.get(attendanceCorrection.path).data.status,'absent');
  assert.equal(f.docs.get('parent_attendance/s1/days/c1_20261212').data.status,'absent');
  assert.equal((await correctionRequests(f.db,'t',f.docs.get('users/t').data)).mine[0].data.status,'applied');
});
test('legacy mode cannot bypass teacher assignment or stale-value validation',async()=>{
  const f=attendanceFixture('development');
  await assert.rejects(submit(f.db,'t',{...attendanceCorrection,expectedBefore:'late'}));
  f.set('users/t',{role:'teacher',active:true,staffId:'t1',permissions:{teacher_attendance:false}});
  await assert.rejects(submit(f.db,'t',attendanceCorrection));
  assert.equal(f.commits,0);
});
test('production correction approvals work without a legacy mode document',async()=>{
  const f=attendanceFixture('unconfigured');
  f.docs.delete('school_admin_control/mode');
  const r=await submit(f.db,'t',attendanceCorrection);
  assert.equal(r.status,'pending');
});
test('new pending request remains visible beyond the old 100-row query cap',async()=>{
  const f=attendanceFixture();
  for(let i=0;i<120;i++)f.set('school_change_requests/old'+i,{
    requester:'t',requesterRole:'teacher',path:attendanceCorrection.path,status:'pending',createdAt:'2026-01-01T00:00:00Z'
  });
  const r=await submit(f.db,'t',attendanceCorrection);
  const list=await correctionRequests(f.db,OWNER,f.docs.get('users/'+OWNER).data);
  assert.equal(list.incoming.length,121);
  assert.equal(list.incoming[0].path,'school_change_requests/'+r.id);
});
test('exam score correction appears in owner inbox and authorized principal inbox',async()=>{
  const f=attendanceFixture('development');
  f.set('teacher_assignments/a',{active:true,staffId:'t1',classId:'c1',subject:'Math'});
  f.set('examinations/e',{active:true,staffId:'t1',assignmentId:'a',classId:'c1',subject:'Math',maxMarks:100,resultStatus:'draft'});
  f.set('examinations/e/marks/s1',{score:50,studentId:'s1'});
  const r=await submit(f.db,'t',{path:'examinations/e/marks/s1',field:'score',operation:'update',value:60,expectedBefore:50,reason:'Correct score entry'});
  assert.equal((await correctionRequests(f.db,OWNER,f.docs.get('users/'+OWNER).data)).incoming.length,1);
  assert.equal((await correctionRequests(f.db,'p',{role:'principal',active:true,permissions:{principal_exams:false}})).incoming.length,0);
  await assert.equal((await decide(f.db,'p',{id:r.id,decision:'approve'})).status,'applied');
  assert.equal(f.docs.get('examinations/e/marks/s1').data.score,60);
});

test('classwork score correction is reviewed in both school modes and respects maximum and assignment',async()=>{
  for(const mode of ['production','development']){
    const f=attendanceFixture(mode);
    f.set('teacher_assignments/a',{active:true,staffId:'t1',classId:'c1',subject:'Math'});
    f.set('classwork/w',{active:true,staffId:'t1',assignmentId:'a',classId:'c1',subject:'Math'});
    const path='classwork/w/grade_scores/s1';
    f.set(path,{studentId:'s1',classId:'c1',score:12,maximum:20});
    const body={path,field:'score',operation:'update',expectedBefore:12,value:16,reason:'Correct activity marks'};
    await assert.rejects(submit(f.db,'t',{...body,value:21}));
    const r=await submit(f.db,'t',body);
    assert.equal(f.docs.get(path).data.score,12);
    assert.equal((await correctionRequests(f.db,OWNER,f.docs.get('users/'+OWNER).data)).incoming[0].path,'school_change_requests/'+r.id);
    assert.equal((await decide(f.db,OWNER,{id:r.id,decision:'approve'})).status,'applied');
    assert.equal(f.docs.get(path).data.score,16);
    f.set('teacher_assignments/a',{active:false,staffId:'t1',classId:'c1',subject:'Math'});
    await assert.rejects(submit(f.db,'t',{...body,expectedBefore:16,value:17}));
  }
});
test('closed exam terms reject ordinary correction requests',async()=>{
  const f=attendanceFixture();
  f.set('teacher_assignments/a',{active:true,staffId:'t1',classId:'c1',subject:'Math'});
  f.set('exam_term_cycles/cycle',{status:'closed'});
  f.set('examinations/e',{active:true,staffId:'t1',assignmentId:'a',classId:'c1',subject:'Math',maxMarks:100,resultStatus:'released',cycleId:'cycle'});
  f.set('examinations/e/marks/s1',{score:50,studentId:'s1'});
  await assert.rejects(submit(f.db,'t',{path:'examinations/e/marks/s1',field:'score',operation:'update',value:60,expectedBefore:50,reason:'Correct score entry'}),/Closed term/);
});

test('student lifecycle changes atomically preserve identities and history, reject stale or unauthorized requests',async()=>{
 const f=fixture();seedFeed(f);
 f.set('classes/c1',{active:true,name:'Grade 1'});
 f.set('class_rosters/c1/students/s1',{studentId:'s1',classId:'c1',active:true});
 f.set('inventory_student_directory/s1',{studentId:'s1',classId:'c1',active:true});
 f.set('parent_profiles/s1',{fullName:'Original',active:true});
 f.set('finance_fee_bills/bill',{studentId:'s1',amountMinor:1000,paidMinor:100});
 const request={action:'directorySetStudentStatus',id:'s1',status:'dismissed',expectedStatus:'active',expectedChangeId:'',operationId:'event1',reason:'Formal approved decision'};
 await assert.rejects(directoryManagement(f.db,'p',request),e=>e.status===403);
 await assert.rejects(directoryManagement(f.db,OWNER,{...request,reason:''}),e=>e.status===400);
 await assert.rejects(directoryManagement(f.db,OWNER,request),e=>e.status===409&&e.message.includes('Rs 9.00'));
 assert.equal(f.docs.get('students/s1').data.active,undefined);
 assert.equal(f.docs.has('students/s1/status_history/event1'),false);
 assert.equal(f.docs.get(feed).data.revision,1);
 f.set('finance_fee_bills/bill',{studentId:'s1',amountMinor:1000,paidMinor:1000});
 await completeExit(f,request);
 const d=f.docs.get('students/s1').data;
 assert.equal(d.active,false);assert.equal(d.enrollmentStatus,'dismissed');
 assert.equal(d.fullName,'Original');
 assert.equal(f.docs.get('class_rosters/c1/students/s1').data.active,false);
 assert.equal(f.docs.get('inventory_student_directory/s1').data.active,false);
 assert.equal(f.docs.get('parent_profiles/s1').data.active,false);
 assert.equal(f.docs.get('parent_profiles/s1').data.reason,undefined);
 assert.equal(f.docs.get('finance_fee_bills/bill').data.paidMinor,1000);
 assert.deepEqual(f.docs.get('students/s1/status_history/event1').data.financialClearance,{checkedBills:1,outstandingMinor:0});
 assert.equal(f.docs.get('students/s1/status_history/event1').data.reason,request.reason);
 assert.equal(f.docs.get(feed+'/changes/0000000000000002').data.row.enrollmentStatus,'dismissed');
 await directoryManagement(f.db,OWNER,request);
 assert.equal(f.docs.get(feed).data.revision,2);
 await assert.rejects(directoryManagement(f.db,OWNER,{action:'directorySetStudentActive',id:'s1',active:true}));
 const reactivate={...request,status:'active',expectedStatus:'dismissed',expectedChangeId:'event1',operationId:'event2',reason:'Reviewed reinstatement'};
 await assert.rejects(directoryManagement(f.db,'p',reactivate),e=>e.status===403);
 await assert.rejects(directoryManagement(f.db,OWNER,{...reactivate,expectedChangeId:''}),e=>e.status===409);
 await directoryManagement(f.db,OWNER,reactivate);
 assert.equal(f.docs.get('students/s1').data.active,true);
 assert.equal(f.docs.get('students/s1/status_history/event1').data.to,'dismissed');
 assert.equal(f.docs.get('students/s1/status_history/event2').data.from,'dismissed');
});
test('graduation and withdrawal retain inactive roster; draft and inactive destination cannot be reinstated',async()=>{
 for(const status of ['graduated','withdrawn']){
  const f=fixture();f.set('classes/c1',{active:true});
  await completeExit(f,{id:'s1',status,expectedStatus:'active',expectedChangeId:'',operationId:'end',reason:'Approved'},'p');
  assert.equal(f.docs.get('students/s1').data.active,false);
  assert.equal(f.docs.get('students/s1').data.enrollmentStatus,status);
  f.set('classes/c1',{active:false});
  await assert.rejects(directoryManagement(f.db,OWNER,{action:'directorySetStudentStatus',id:'s1',status:'active',expectedStatus:status,expectedChangeId:'end',operationId:'reopen',reason:'Approved'}),e=>e.status===409);
 }
 const f=fixture();f.set('students/s1',{status:'draft',classId:'c1',active:false});
 await assert.rejects(directoryManagement(f.db,OWNER,{action:'directorySetStudentStatus',id:'s1',status:'graduated',expectedStatus:'archived',expectedChangeId:'',operationId:'end',reason:'Approved'}),e=>e.status===409);
});

test('all status changes and old archive endpoint reject outstanding fees from any period',async()=>{
 const f=fixture();f.set('classes/c1',{active:true});
 f.set('finance_fee_bills/old',{studentId:'s1',month:'2025-01',category:'tuition',amountMinor:500000,paidMinor:200000,status:'paid'});
 f.set('finance_fee_bills/new',{studentId:'s1',month:'2026-12',category:'transport',amountMinor:125050,paidMinor:0});
 f.set('finance_student_advances/s1',{balanceMinor:900000});
 f.set('finance_fee_bills/other',{studentId:'other',amountMinor:9999999,paidMinor:0});
 const request={action:'directorySetStudentStatus',id:'s1',expectedStatus:'active',expectedChangeId:'',operationId:'exit1',reason:'Approved decision'};
 for(const status of ['graduated','withdrawn','dismissed']){
  await assert.rejects(directoryManagement(f.db,OWNER,{...request,status}),e=>e.status===409&&e.message.includes('Rs 4,250.50')&&e.message.includes('2 unpaid'));
 }
 await assert.rejects(directoryManagement(f.db,OWNER,{action:'directorySetStudentActive',id:'s1',active:false}),e=>e.status===409);
 assert.equal(f.commits,0);
 f.set('finance_fee_bills/old',{studentId:'s1',amountMinor:500000,paidMinor:500000});
 f.set('finance_fee_bills/new',{studentId:'s1',amountMinor:125050,paidMinor:125050});
 f.set('finance_student_advances/s1',{studentId:'s1',balanceMinor:0});
 await completeExit(f,{...request,status:'graduated'});
 assert.equal(f.docs.get('students/s1').data.enrollmentStatus,'graduated');
 f.set('finance_fee_bills/late',{studentId:'s1',amountMinor:100,paidMinor:0});
 await assert.rejects(directoryManagement(f.db,OWNER,{...request,status:'active',expectedStatus:'graduated',expectedChangeId:'exit1',operationId:'rejoin'}),e=>e.status===409);
 assert.equal(f.docs.get('students/s1').data.active,false);
});
test('malformed financial records fail closed',async()=>{
 const f=fixture();f.set('classes/c1',{active:true});
 f.set('finance_fee_bills/bad',{studentId:'s1',amountMinor:100,paidMinor:101});
 await assert.rejects(directoryManagement(f.db,OWNER,{action:'directorySetStudentStatus',id:'s1',status:'withdrawn',expectedStatus:'active',expectedChangeId:'',operationId:'exit',reason:'Approved'}),e=>e.status===409&&e.message.includes('could not be verified'));
 assert.equal(f.commits,0);
});

test('exit requires live dues, material and advance clearance plus department sign-offs and owner approval',async()=>{
 const f=fixture();f.set('classes/c1',{active:true});
 f.set('students/s1',{fullName:'Original',classId:'c1',status:'admitted',active:true});
 f.set('finance_fee_bills/bill',{studentId:'s1',amountMinor:1000,paidMinor:100});
 f.set('inventory_sales/sale',{customerType:'student',customerId:'s1',totalMinor:500,paidMinor:0});
 f.set('finance_student_advances/s1',{studentId:'s1',balanceMinor:2500});
 const request={id:'s1',operationId:'exit-case',target:'withdrawn',expectedStatus:'active',expectedChangeId:'',reason:'Transfer'};
 const call=(action,extra={},uid=OWNER)=>studentExitAction(f.db,uid,{action:'studentExit'+action,...request,...extra});
 await assert.rejects(call('Create',{},'it'),e=>e.status===403);
 await call('Create',{},'p');
 assert.equal(f.docs.get('students/s1').data.active,true);
 const snapshot=await call('Get');
 assert.equal(snapshot.balances.feeMinor,900);
 assert.equal(snapshot.balances.materialMinor,500);
 assert.equal(snapshot.balances.advanceMinor,2500);
 await assert.rejects(call('Review',{revision:0,department:'accounts',cleared:true,note:'Check'}),e=>e.status===409);
 await assert.rejects(call('RefundAdvance',{revision:0,confirmed:true,refundId:'refund',expectedAdvanceMinor:2500,method:'Cash',reference:'R1',note:'Returned'}),e=>e.status===409);
 f.set('finance_fee_bills/bill',{studentId:'s1',amountMinor:1000,paidMinor:1000});
 f.set('inventory_sales/sale',{customerType:'student',customerId:'s1',totalMinor:500,paidMinor:500});
 const refund={revision:0,confirmed:true,refundId:'refund',expectedAdvanceMinor:2500,method:'Cash',reference:'R1',note:'Returned'};
 await assert.rejects(call('RefundAdvance',refund,'p'),e=>e.status===403);
 await call('RefundAdvance',refund);
 assert.equal(f.docs.get('finance_student_advances/s1').data.balanceMinor,0);
 assert.equal(f.docs.get('finance_ledger/EXITREF-refund').data.direction,'debit');
 assert.equal(f.docs.get('finance_ledger/EXITREF-refund').data.amountMinor,2500);
 await assert.rejects(call('RefundAdvance',refund),e=>e.status===409);
 await assert.rejects(directoryManagement(f.db,OWNER,{action:'directorySetStudentStatus',id:'s1',status:'withdrawn',expectedStatus:'active',expectedChangeId:'',operationId:'bypass',reason:'Transfer'}),e=>e.status===409);
 await assert.rejects(call('Finalize',{revision:1,confirmed:true,note:'Review'}),e=>e.status===409);
 let revision=1;
 for(const department of ['accounts','library','property','academic'])await call('Review',{revision:revision++,department,cleared:true,note:'Verified'});
 await assert.rejects(call('Finalize',{revision,confirmed:true,note:'Review'},'p'),e=>e.status===403);
 f.set('finance_fee_bills/new',{studentId:'s1',amountMinor:100,paidMinor:0});
 await assert.rejects(call('Finalize',{revision,confirmed:true,note:'Review'}),e=>e.status===409);
 f.set('finance_fee_bills/new',{studentId:'s1',amountMinor:100,paidMinor:100});
 const approved=await call('Finalize',{revision,confirmed:true,note:'Review'});
 assert.equal(approved.case.state,'approved');
 assert.equal(f.docs.get('students/s1').data.enrollmentStatus,'withdrawn');
 assert.equal(f.docs.get('students/s1').data.active,false);
 assert.equal(f.docs.get('student_exit_clearances/s1/cases/exit-case').data.state,'approved');
 await call('Finalize',{revision,confirmed:true,note:'Review'});
});
test('exit rejection preserves enrollment and immutable prior case history',async()=>{
 const f=fixture();f.set('classes/c1',{active:true});
 const req={action:'studentExitCreate',id:'s1',operationId:'case1',target:'withdrawn',expectedStatus:'active',expectedChangeId:'',reason:'Request'};
 await studentExitAction(f.db,'p',req);
 await studentExitAction(f.db,OWNER,{...req,action:'studentExitReject',revision:0,note:'Not authorized'});
 assert.equal(f.docs.get('students/s1').data.active,undefined);
 assert.equal(f.docs.get('student_exit_clearances/s1/cases/case1').data.state,'rejected');
 await studentExitAction(f.db,'p',{...req,operationId:'case2'});
 assert.equal(f.docs.get('student_exit_clearances/s1').data.state,'pending');
 assert.equal(f.docs.get('student_exit_clearances/s1/cases/case1').data.state,'rejected');
});

test('discipline cases are confidential, revision checked, and require fair review for dismissal',async()=>{
 const f=fixture();f.set('classes/c1',{active:true});
 const date=new Date(Date.now()+5*3600000).toISOString().slice(0,10);
 const call=(action,extra={},uid=OWNER)=>disciplineAction(f.db,uid,{action:'discipline'+action,id:'d1',...extra});
 const input={studentId:'s1',category:'conduct',incidentDate:date,report:'Reported event',source:'Witness'};
 await assert.rejects(call('Create',input,'it'),e=>e.status===403);
 await call('Create',input,'p');
 await assert.rejects(call('Get',{},'it'),e=>e.status===403);
 const decision={revision:0,outcome:'dismissal_approved',confirmed:true,note:'Review'};
 await assert.rejects(call('Decide',decision,'p'),e=>e.status===403);
 await assert.rejects(call('Decide',decision),e=>e.status===409);
 let revision=0;
 for(const type of ['student_response','review_evidence','parent_meeting','corrective_action']){
  await call('AddEvent',{revision,eventId:'ev'+revision,type,date,note:'Evidence'},'p');
  revision++;
 }
 await assert.rejects(call('AddEvent',{revision:0,eventId:'stale',type:'warning',date,note:'Stale'}),e=>e.status===409);
 await call('Decide',{...decision,revision});
 assert.equal(f.docs.get('students/s1').data.active,undefined);
 assert.equal(f.docs.get('student_discipline_cases/d1').data.events.length,4);
 await assert.rejects(call('AddEvent',{revision:revision+1,eventId:'closed',type:'warning',date,note:'Closed'}),e=>e.status===409);
});
test('dismissal exit requires valid current decision, rechecks revocation and consumes approval atomically',async()=>{
 const f=fixture();f.set('classes/c1',{active:true});
 const request={action:'studentExitCreate',id:'s1',operationId:'exit1',target:'dismissed',expectedStatus:'active',expectedChangeId:'',reason:'Approved decision'};
 await assert.rejects(studentExitAction(f.db,OWNER,request),e=>e.status===409);
 await approveDiscipline(f,'s1','d1');
 await studentExitAction(f.db,OWNER,{...request,disciplineId:'d1'});
 let revision=0;
 for(const department of ['accounts','library','property','academic'])await studentExitAction(f.db,OWNER,{action:'studentExitReview',id:'s1',operationId:'exit1',revision:revision++,department,cleared:true,note:'Verified'});
 await disciplineAction(f.db,OWNER,{action:'disciplineRevokeDismissal',id:'d1',revision:5,confirmed:true,note:'Reconsidered'});
 const finalize={action:'studentExitFinalize',id:'s1',operationId:'exit1',revision,confirmed:true,note:'Verified'};
 await assert.rejects(studentExitAction(f.db,OWNER,finalize),e=>e.status===409);
 assert.equal(f.docs.get('students/s1').data.active,undefined);
 await studentExitAction(f.db,OWNER,{...finalize,action:'studentExitReject',note:'Revoked'});
 await approveDiscipline(f,'s1','d2');
 await studentExitAction(f.db,OWNER,{...request,operationId:'exit2',disciplineId:'d2'});
 revision=0;
 for(const department of ['accounts','library','property','academic'])await studentExitAction(f.db,OWNER,{action:'studentExitReview',id:'s1',operationId:'exit2',revision:revision++,department,cleared:true,note:'Verified'});
 await studentExitAction(f.db,OWNER,{...finalize,operationId:'exit2',revision});
 assert.equal(f.docs.get('students/s1').data.enrollmentStatus,'dismissed');
 assert.equal(f.docs.get('student_discipline_cases/d2').data.consumedBy,'exit2');
 await assert.rejects(disciplineAction(f.db,OWNER,{action:'disciplineRevokeDismissal',id:'d2',revision:6,confirmed:true,note:'Too late'}),e=>e.status===409);
});

function closingFixture(){
 const {f,body}=promotionFixture();
 f.set('academic_years/y1',{title:'2025-2026',status:'active',start:'2025-01-01',end:'2026-01-01'});
 f.set('academic_years/y2',{title:'2026-2027',status:'planning',start:'2026-01-02',end:'2027-01-01'});
 f.set('exam_term_cycles/2025_final',{academicYear:2025,category:'Final Term',status:'closed',paperIds:['ex1'],releasedPaperIds:['ex1'],plannedClassIds:['c1'],classIds:['c1']});
 f.set('examinations/ex1',{...f.docs.get('examinations/ex1').data,resultStatus:'released',expectedStudentIds:['s1'],markedStudentIds:['s1']});
 return {f,body:{...body,sourceYearId:'y1',targetYearId:'y2'}};
}
test('year closing repeats class without duplicate roster write and finalizes calendar atomically',async()=>{
 const {f,body}=closingFixture();
 const args={sourceYearId:'y1',targetYearId:'y2'};
 const preview=()=>yearClosingAction(f.db,OWNER,{...args,action:'academicYearClosingPreview'});
 const finish=()=>yearClosingAction(f.db,OWNER,{...args,action:'academicYearClosingFinalize',confirm:true});
 assert.equal((await preview()).pendingCount,1);
 await assert.rejects(finish(),e=>e.status===409);
 const result=await directoryManagement(f.db,OWNER,{...body,toClass:'c1'});
 assert.equal(f.docs.get('class_rosters/c1/students/s1').data.active,true);
 assert.equal(f.docs.get('student_enrollment_history/'+result.id).data.decision,'repeat');
 assert.equal((await preview()).ready,true);
 assert.equal((await finish()).closed,true);
 assert.equal(f.docs.get('academic_years/y1').data.status,'archived');
 assert.equal(f.docs.get('academic_years/y2').data.status,'active');
 assert.equal((await finish()).closed,true);
});
test('year closing rejects incomplete results, pending exits and non-owner',async()=>{
 const {f,body}=closingFixture();
 f.set('examinations/ex1',{...f.docs.get('examinations/ex1').data,markedStudentIds:[]});
 await assert.rejects(directoryManagement(f.db,OWNER,body),e=>e.status===409);
 f.set('examinations/ex1',{...f.docs.get('examinations/ex1').data,markedStudentIds:['s1']});
 f.set('student_exit_clearances/s1',{state:'pending'});
 await assert.rejects(directoryManagement(f.db,OWNER,body),e=>e.status===409);
 await assert.rejects(yearClosingAction(f.db,'p',{action:'academicYearClosingPreview',sourceYearId:'y1',targetYearId:'y2'}),e=>e.status===403);
 assert.equal(f.docs.get('students/s1').data.classId,'c1');
});

test('closing blocks unknown enrollment years and saved examination drafts',async()=>{
 const {f,body}=closingFixture();
 await directoryManagement(f.db,OWNER,body);
 const args={action:'academicYearClosingPreview',sourceYearId:'y1',targetYearId:'y2'};
 f.set('students/legacy',{active:true,status:'admitted',classId:'c1'});
 f.set('exam_term_drafts/d1',{academicYear:2025});
 const report=await yearClosingAction(f.db,OWNER,args);
 assert.equal(report.unknownCount,1);
 assert.equal(report.draftCount,1);
 assert.equal(report.ready,false);
});
test('year-closing graduation creates a normal pending exit without changing status',async()=>{
 const {f}=closingFixture();
 const args={action:'studentExitCreate',id:'s1',target:'graduated',operationId:'grad1',expectedStatus:'active',expectedChangeId:'',reason:'Final results verified',yearClosingSourceId:'y1'};
 const result=await studentExitAction(f.db,OWNER,args);
 assert.equal(result.case.state,'pending');
 assert.equal(f.docs.get('students/s1').data.active,true);
 assert.equal((await studentExitAction(f.db,OWNER,args)).case.operationId,'grad1');
});

test('alumni directory includes only inactive graduates and never exposes private profile fields',async()=>{
 const f=fixture();
 f.set('students/s1',{fullName:'Graduate',admissionNo:'s1',active:false,enrollmentStatus:'graduated',classId:'c1',guardianPhone:'private'});
 f.set('students/s2',{fullName:'Withdrawn',active:false,enrollmentStatus:'withdrawn'});
 f.set('students/s3',{fullName:'Inconsistent',active:true,enrollmentStatus:'graduated'});
 f.set('classes/c1',{name:'Grade 10'});
 const r=await alumniAction(f.db,OWNER,{action:'alumniList'});
 assert.deepEqual(r.rows.map(x=>x.id),['s1']);
 assert.equal(r.rows[0].className,'Grade 10');
 assert.equal(r.rows[0].guardianPhone,undefined);
 await assert.rejects(alumniAction(f.db,'it',{action:'alumniList'}),e=>e.status===403);
});
test('alumni certificate lookup uses original issued records and selected graduate only',async()=>{
 const f=fixture();
 f.set('students/s1',{fullName:'Graduate',active:false,enrollmentStatus:'graduated'});
 f.set('dmc_cards/d1',{studentId:'s1',serial:'DMC/2025_final/c1/s1',studentName:'Graduate'});
 f.set('school_leaving_certificates/l1',{studentId:'s1',sequence:12,values:{issued:'2026-01-02',name:'Graduate',id:'private'}});
 f.set('school_leaving_certificates/l2',{studentId:'other',sequence:13,values:{issued:'2026-01-02',name:'Other'}});
 const args={action:'alumniVerifyCertificate',studentId:'s1'};
 const r=await alumniAction(f.db,OWNER,{...args,reference:'SLC-2026-000012'});
 assert.equal(r.verified,true);
 assert.equal(r.certificate.serial,'SHS-SLC-000012');
 assert.equal(r.certificate.id,undefined);
 assert.equal((await alumniAction(f.db,OWNER,{...args,reference:'SHS-SLC-000013'})).verified,false);
 f.set('students/s1',{active:true,enrollmentStatus:'active'});
 await assert.rejects(alumniAction(f.db,OWNER,{...args,reference:'SHS-SLC-000012'}),e=>e.status===404);
});
test('alumni results exclude unreleased papers and unrelated marks',async()=>{
 const f=fixture();
 f.set('students/s1',{active:false,enrollmentStatus:'graduated'});
 f.set('examinations/e1',{classId:'c1',resultStatus:'released',subject:'Math',maxMarks:100});
 f.set('examinations/e1/marks/s1',{studentId:'s1',classId:'c1',score:80});
 f.set('examinations/e2',{classId:'c1',resultStatus:'draft'});
 f.set('examinations/e2/marks/s1',{studentId:'s1',classId:'c1',score:20});
 f.set('attendance_days/d1/marks/s1',{studentId:'s1',classId:'c1',status:'present'});
 const r=await alumniAction(f.db,OWNER,{action:'alumniResults',studentId:'s1'});
 assert.equal(r.rows.length,1);
 assert.equal(r.rows[0].score,80);
});

async function libraryFixture(){
 const f=fixture();
 f.set('students/s1',{fullName:'Student',active:true,status:'admitted',classId:'c1'});
 f.set('classes/c1',{name:'Grade 1',active:true});
 const call=(action,extra={},uid=OWNER)=>libraryAction(f.db,uid,{action:'library'+action,...extra});
 const today=new Date(Date.now()+5*3600000).toISOString().slice(0,10);
 const register=await call('Register',{operationId:'register1',title:'Math'});
 return {f,call,today,bookId:register.bookId};
}
test('library accession, lending and return are atomic and retry-safe',async()=>{
 const {f,call,today,bookId}=await libraryFixture();
 assert.equal(bookId,'LIB-000001');
 assert.equal((await call('Register',{operationId:'register1',title:'Math'})).alreadyCompleted,true);
 const args={operationId:'borrow1',bookId,studentId:'s1',dueDate:today};
 await call('Borrow',args);
 assert.equal((await call('Borrow',args)).alreadyCompleted,true);
 await assert.rejects(call('Borrow',{...args,operationId:'borrow2'}),e=>e.status===409);
 assert.equal((await libraryClearance(f.db,'tx','s1')).outstandingCount,1);
 await call('Return',{operationId:'return1',bookId,loanId:'borrow1'});
 assert.equal((await libraryClearance(f.db,'tx','s1')).outstandingCount,0);
 assert.equal(f.docs.get('library_books/'+bookId).data.status,'available');
 assert.equal(f.docs.get('library_loans/borrow1').data.status,'returned');
});
test('library lost book blocks clearance until owner records resolution; no cash transaction',async()=>{
 const {f,call,today,bookId}=await libraryFixture();
 await call('Borrow',{operationId:'borrow1',bookId,studentId:'s1',dueDate:today});
 await call('Incident',{operationId:'lost1',bookId,loanId:'borrow1',condition:'lost',note:'Missing copy'});
 const exit={id:'s1',operationId:'exit1'};
 await studentExitAction(f.db,OWNER,{...exit,action:'studentExitCreate',target:'withdrawn',expectedStatus:'active',expectedChangeId:'',reason:'Transfer'});
 await assert.rejects(studentExitAction(f.db,OWNER,{...exit,action:'studentExitReview',revision:0,department:'library',cleared:true,note:'Check'}),e=>e.status===409);
 await assert.rejects(call('Resolve',{operationId:'res1',bookId,loanId:'borrow1',note:'Evidence'},'p'),e=>e.status===403);
 await call('Resolve',{operationId:'res1',bookId,loanId:'borrow1',note:'Owner approved replacement'});
 assert.equal((await libraryClearance(f.db,'tx','s1')).outstandingCount,0);
 assert.equal(f.docs.get('library_books/'+bookId).data.status,'lost');
 await studentExitAction(f.db,OWNER,{...exit,action:'studentExitReview',revision:0,department:'library',cleared:true,note:'Verified'});
 assert.equal([...f.docs.keys()].filter(x=>x.startsWith('finance_ledger/')).length,0);
});
test('library blocks pending exits and inactive students, restricts roles',async()=>{
 const {f,call,today,bookId}=await libraryFixture();
 const args={operationId:'borrow1',bookId,studentId:'s1',dueDate:today};
 f.set('student_exit_clearances/s1',{state:'pending'});
 await assert.rejects(call('Borrow',args),e=>e.status===409);
 f.set('student_exit_clearances/s1',{state:'rejected'});
 f.set('students/s1',{active:false,enrollmentStatus:'graduated'});
 await assert.rejects(call('Borrow',args),e=>e.status===409);
 await assert.rejects(call('List',{},'it'),e=>e.status===403);
});

test('final exit approval rechecks library even after prior department sign-off',async()=>{
 const {f,call,today,bookId}=await libraryFixture();
 const exit={id:'s1',operationId:'exit1'};
 await studentExitAction(f.db,OWNER,{...exit,action:'studentExitCreate',target:'withdrawn',expectedStatus:'active',expectedChangeId:'',reason:'Transfer'});
 let revision=0;
 for(const department of ['accounts','library','property','academic'])
  await studentExitAction(f.db,OWNER,{...exit,action:'studentExitReview',revision:revision++,department,cleared:true,note:'Checked'});
 // Simulate an outstanding item discovered by reconciliation after sign-off.
 f.set('library_borrowers/s1',{studentId:'s1',loanIds:['old-loan']});
 f.set('library_loans/old-loan',{id:'old-loan',bookId,studentId:'s1',status:'borrowed',dueDate:today});
 await assert.rejects(studentExitAction(f.db,OWNER,{...exit,action:'studentExitFinalize',revision,confirmed:true,note:'Approve'}),e=>e.status===409);
 assert.equal(f.docs.get('students/s1').data.active,true);
});
test('library return validates loan identity and failed writes leave records unchanged',async()=>{
 const {f,call,today,bookId}=await libraryFixture();
 await call('Borrow',{operationId:'borrow1',bookId,studentId:'s1',dueDate:today});
 await assert.rejects(call('Return',{operationId:'return1',bookId,loanId:'wrong'}),e=>e.status===409);
 assert.equal(f.docs.get('library_books/'+bookId).data.currentLoanId,'borrow1');
 assert.equal((await libraryClearance(f.db,'tx','s1')).outstandingCount,1);
});
