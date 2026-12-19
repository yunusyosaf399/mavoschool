'use strict';
const assert=require('node:assert/strict');
const {initializeApp,deleteApp}=require('firebase-admin/app');
const {getFirestore,Timestamp}=require('firebase-admin/firestore');
const {publishDirectory,project}=require('../school_change_feed');
const {performance}=require('node:perf_hooks');

async function run(){
 const projectId='demo-suffah-sync';
 if(process.env.FIRESTORE_EMULATOR_HOST!=='127.0.0.1:8080')throw Error('Loopback emulator required.');
 const {createFirestoreRestDatabase}=await import('../../cloudflare/school-admin/src/index.js');
 const {directoryManagement}=await import('../../cloudflare/school-admin/src/directory-management.js');
 const {OWNER}=await import('../../cloudflare/school-admin/src/policy.js');
 const app=initializeApp({projectId}),db=getFirestore(app);
 const prefix='projects/'+projectId+'/databases/(default)/documents/';
 const base='http://127.0.0.1:8080/v1/'+prefix.slice(0,-1);
 let aborted=0,requests=0;
 const client=()=>createFirestoreRestDatabase({auth:'owner',prefix,base,transport:async(url,options)=>{
   if(!url.startsWith(base))throw Error('Unexpected non-emulator destination.');
   requests++;
   const response=await fetch(url,options);
   if(!response.ok&&response.status===409){
     const payload=await response.clone().json().catch(()=>null);
     if(payload?.error?.status==='ABORTED')aborted++;
   }
   return response;
 }});
 const call=(body,uid=OWNER)=>directoryManagement(client(),uid,body);
 const scenarios=[];
 async function check(name,fn){
   const start=performance.now();
   await fn();
   scenarios.push({name,elapsedMs:Math.round(performance.now()-start)});
   console.log('PASS',name);
 }
 async function verifyFeed(collection){
   const ref=db.doc('school_sync_feeds/'+collection),h=(await ref.get()).data();
   const source=(await db.collection(collection).get()).docs.map(s=>project(collection,s.id,s.data()));
   const snapshots=(await ref.collection('snapshot').get()).docs;
   assert.equal(snapshots.length,16);
   const rows=snapshots.flatMap(s=>{
     const d=s.data();assert.equal(d.generation,h.generation);return d.rows;
   });
   const ordered=a=>a.sort((x,y)=>x.id.localeCompare(y.id));
   assert.deepEqual(ordered(rows),ordered(source));
   assert.equal(h.rowCount,source.length);
   const changes=(await ref.collection('changes').orderBy('revision').get()).docs.map(d=>d.data());
   assert.equal(changes.length,h.revision-h.floor);
   changes.forEach((e,i)=>{assert.equal(e.revision,h.floor+i+1);assert.equal(e.generation,h.generation);});
 }
 const date=new Date().toISOString().slice(0,10),year=Number(date.slice(0,4));
 const staffKeys=['firstName','middleName','lastName','fullName','searchName','roleType','designation','phone','email','alternateEmail','whatsapp','joinDate','qualification','highestQualification','address','guardianName','dateOfBirth','gender','nationality','emergencyContactName','emergencyContactPhone','presentAddress','permanentAddress','city','postalCode','country','educationDetails','subjectSpecialization','experienceYears','previousEmployer'];
 const staff=(n)=>({...Object.fromEntries(staffKeys.map(k=>[k,''])),firstName:'Teacher',lastName:String(n),roleType:'teacher',designation:'Teacher',phone:'000',joinDate:date});
 const details=(last,klass='c1')=>({student:{firstName:'Synthetic',lastName:last,dateOfBirth:'2018-01-01'},contact:{},guardian:{firstName:'Synthetic',lastName:'Guardian',phone:'000',relationship:'Father'},academic:{classId:klass,campus:'Main',admissionDate:date},health:{}});
 try{
   await db.doc('users/'+OWNER).set({role:'owner',active:true});
   await db.doc('users/principal').set({role:'principal',active:true});
   await db.doc('users/teacher').set({role:'teacher',active:true});
   for(const id of ['c1','c2','c3'])await db.doc('classes/'+id).set({name:id,active:true});
   for(const root of ['students','staff','classes']){
     await publishDirectory(db,root,{publish:true});
     await db.doc('school_sync_feeds/'+root).update({enabled:true,mode:'atomic_v1'});
   }
   let drafts,employees;
   await check('parallel admission reservations allocate unique registration and roll numbers',async()=>{
     const body={action:'directoryStartAdmission',year,date};
     drafts=await Promise.all([call(body),call(body,'principal')]);
     assert.equal(new Set(drafts.map(r=>r.id)).size,2);
     assert.deepEqual(drafts.map(r=>r.record.rollNo).sort(),['10000','10001']);
     assert.equal((await db.doc('counters/student_registration_'+year).get()).data().last,2);
     assert.equal((await db.doc('counters/student_roll_global').get()).data().last,10001);
     await verifyFeed('students');
   });
   await check('parallel staff registrations allocate unique IDs and preserve journal sequence',async()=>{
     employees=await Promise.all([call({action:'directoryCreateStaff',year,fields:staff(1)}),call({action:'directoryCreateStaff',year,fields:staff(2)},'principal')]);
     assert.equal(new Set(employees.map(r=>r.id)).size,2);
     assert.equal((await db.doc('counters/staff_registration_'+year).get()).data().last,2);
     await verifyFeed('staff');
   });
   let saved;
   await check('stale admission form loses safely and fresh autosave continues',async()=>{
     const draft=drafts[0];
     assert.equal(typeof draft.updatedAt,'string');
     const common={action:'directorySaveAdmission',id:draft.id,expectedStatus:'draft',expectedClass:'',expectedActive:false,expectedUpdatedAt:draft.updatedAt,currentStep:3,complete:false};
     const results=await Promise.allSettled([call({...common,details:details('First')}),call({...common,details:details('Second')},'principal')]);
     const winners=results.filter(r=>r.status==='fulfilled'),losers=results.filter(r=>r.status==='rejected');
     assert.equal(winners.length,1);assert.equal(losers.length,1);assert.equal(losers[0].reason.status,409);
     saved=winners[0].value;
     const row=(await db.doc('students/'+draft.id).get()).data();
     assert.equal(row.classId,'c1');
     assert.ok(['Synthetic First','Synthetic Second'].includes(row.fullName));
     assert.equal(typeof saved.updatedAt,'string');
     saved=await call({...common,expectedClass:'c1',expectedUpdatedAt:saved.updatedAt,complete:true,currentStep:6,details:details('Admitted')});
     assert.equal(saved.status,'admitted');
     const current=(await db.doc('students/'+draft.id).get()).data();
     assert.equal(current.fullName,'Synthetic Admitted');
     assert.equal(current.active,true);
     assert.equal((await db.doc('parent_profiles/'+draft.id).get()).data().fullName,current.fullName);
     await verifyFeed('students');
   });
   await check('concurrent staff edit and deactivation preserve both independent changes',async()=>{
     const id=employees[0].id;
     await Promise.all([call({action:'directoryUpdateStaff',id,fields:staff('Edited')}),call({action:'directorySetStaffActive',id,active:false},'principal')]);
     const row=(await db.doc('staff/'+id).get()).data();
     assert.equal(row.fullName,'Teacher Edited');assert.equal(row.active,false);
     await verifyFeed('staff');
   });
   await check('competing promotions produce one enrollment history and one valid placement',async()=>{
     const studentId=drafts[0].id;
     const bill=db.doc('finance_fee_bills/b1');
     await bill.set({studentId,classId:'c1',status:'unpaid',amountMinor:100,createdAt:Timestamp.now()});
     const before=(await bill.get()).data();
     const common={action:'directoryPromoteStudent',studentId,fromClass:'c1',academicYear:year+'-'+(year+1),term:'Annual'};
     const candidates=[{...common,toClass:'c2',operationId:'opA'},{...common,toClass:'c3',operationId:'opB'}];
     const results=await Promise.allSettled(candidates.map(body=>call(body)));
     const winners=results.filter(r=>r.status==='fulfilled'),losers=results.filter(r=>r.status==='rejected');
     assert.equal(winners.length,1);assert.equal(losers.length,1);assert.equal(losers[0].reason.status,409);
     const winning=candidates[results.findIndex(r=>r.status==='fulfilled')],id=winners[0].value.id;
     const row=(await db.doc('students/'+studentId).get()).data();
     assert.equal(row.classId,winning.toClass);
     assert.equal(row.lastEnrollmentHistoryId,id);
     assert.equal((await db.collection('student_enrollment_history').get()).size,1);
     const history=(await db.doc('student_enrollment_history/'+id).get()).data();
     assert.ok(history.startedAt instanceof Timestamp);
     assert.deepEqual(history.records.fees,['finance_fee_bills/b1']);
     assert.deepEqual((await bill.get()).data(),before);
     assert.equal((await db.doc('class_rosters/c1/students/'+studentId).get()).data().active,false);
     assert.equal((await db.doc('class_rosters/'+winning.toClass+'/students/'+studentId).get()).data().active,true);
     const retry=await call(winning);
     assert.equal(retry.alreadyCompleted,true);
     assert.equal((await db.collection('student_enrollment_history').get()).size,1);
     await verifyFeed('students');
   });
   await check('non-owner promotion is denied before any changes',async()=>{
     await assert.rejects(call({action:'directoryPromoteStudent',studentId:drafts[0].id,fromClass:'c1',toClass:'c2',academicYear:year+'-'+(year+1),term:'Annual',operationId:'unauthorized'},'principal'),e=>e.status===403);
     await verifyFeed('students');await verifyFeed('staff');await verifyFeed('classes');
   });
   console.log(JSON.stringify({scenarios,requests,explicitAborts:aborted}));
 }finally{await db.terminate();await deleteApp(app);}
}
run().catch(e=>{console.error(e);process.exitCode=1;});
