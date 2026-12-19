import {readFileSync} from 'node:fs';
import {test} from 'node:test';
import {initializeTestEnvironment,assertFails,assertSucceeds} from '@firebase/rules-unit-testing';
import {doc,setDoc,updateDoc,getDoc,getDocs,collection,query,where,orderBy} from 'firebase/firestore';

test('disabled feeds preserve authorized writes; enabled feeds block legacy writes and client tampering',async()=>{
 const env=await initializeTestEnvironment({projectId:'demo-suffah-inventory',firestore:{host:'127.0.0.1',port:8080,rules:readFileSync('../../firestore.rules','utf8')}});
 try {
  await env.clearFirestore();
  const owner=env.authenticatedContext('tQt6vca2zuagZipvknBwcmSRcrc2').firestore();
  const seed=async(enabled)=>env.withSecurityRulesDisabled(async ctx=>{
   const db=ctx.firestore();
   for(const name of ['classes','students','staff'])await setDoc(doc(db,'school_sync_feeds',name),{enabled});
  });
  const klass=doc(owner,'classes','c1'),student=doc(owner,'students','S1'),staff=doc(owner,'staff','T1');
  await seed(false);
  await assertSucceeds(setDoc(klass,{name:'Class 1',active:true}));
  await assertSucceeds(setDoc(student,{admissionNo:'S1',rollNo:'12345',status:'draft'}));
  await assertSucceeds(setDoc(staff,{staffNo:'T1',active:true,roleType:'teacher',fullName:'Teacher',phone:'123',createdAt:1}));
  await seed(true);
  await assertFails(updateDoc(klass,{active:false}));
  await assertFails(updateDoc(student,{fullName:'Changed'}));
  // Existing private file metadata and guardian contact saves cannot
  // alter the allowlisted feed projection or bypass identity protections.
  await assertSucceeds(updateDoc(student,{details:{guardian:{email:'guardian@example.invalid'}},guardianEmail:'guardian@example.invalid'}));
  await assertSucceeds(updateDoc(student,{attachments:{},photoPath:''}));
  await assertFails(updateDoc(student,{details:{},classId:'c2'}));
  await assertFails(updateDoc(student,{rollNo:'54321',attachments:{}}));
  await assertFails(updateDoc(student,{parentUids:['untrusted']}));
  const stranger=env.authenticatedContext('untrusted').firestore();
  await assertFails(updateDoc(doc(stranger,'students','S1'),{attachments:{}}));
  await assertFails(updateDoc(staff,{fullName:'Changed'}));
  await assertFails(setDoc(doc(owner,'classes','c2'),{name:'Class 2'}));
  await assertFails(setDoc(doc(owner,'students','S2'),{admissionNo:'S2',rollNo:'12346',status:'draft'}));
  await assertFails(setDoc(doc(owner,'staff','T2'),{staffNo:'T2',active:true,roleType:'teacher',fullName:'Teacher',phone:'123'}));
  await assertFails(updateDoc(doc(owner,'school_sync_feeds','students'),{enabled:false}));
  await assertFails(getDoc(doc(owner,'school_sync_feeds','students')));
  await seed(false);
  await assertSucceeds(updateDoc(klass,{active:false}));
  await assertSucceeds(updateDoc(student,{fullName:'Changed'}));
  await assertSucceeds(updateDoc(staff,{fullName:'Changed'}));
 }finally{await env.cleanup();}
});

test('only owner can read a healthy active head and journal; no client publication',async()=>{
 const env=await initializeTestEnvironment({projectId:'demo-suffah-inventory',firestore:{host:'127.0.0.1',port:8080,rules:readFileSync('../../firestore.rules','utf8')}});
 try{
  await env.clearFirestore();
  const head={schemaVersion:1,category:'Students',generation:'g1',revision:2,floor:1,rowCount:1,enabled:true,mode:'atomic_v1'};
  const root='school_sync_feeds/students',event=root+'/changes/0000000000000002';
  await env.withSecurityRulesDisabled(async ctx=>{
   const db=ctx.firestore();
   await setDoc(doc(db,root),head);
   await setDoc(doc(db,event),{generation:'g1',revision:2,recordId:'S1',operation:'upsert',row:{fullName:'Synthetic'}});
   await setDoc(doc(db,root+'/snapshot/0'),{generation:'g1',index:0,rows:[]});
   for(const role of ['principal','teacher','parent','it_admin','examiner'])await setDoc(doc(db,'users',role),{role,active:true});
  });
  const owner=env.authenticatedContext('tQt6vca2zuagZipvknBwcmSRcrc2').firestore();
  const journal=db=>query(collection(db,root+'/changes'),where('revision','>',1),where('revision','<=',2),orderBy('revision'));
  await assertSucceeds(getDoc(doc(owner,root)));
  await assertSucceeds(getDocs(journal(owner)));
  await assertFails(getDoc(doc(owner,root+'/snapshot/0')));
  await assertFails(getDocs(collection(owner,'school_sync_feeds')));
  await assertFails(updateDoc(doc(owner,root),{revision:3}));
  await assertFails(setDoc(doc(owner,event),{revision:2}));
  for(const uid of ['principal','teacher','parent','it_admin','examiner','stranger']){
   const db=env.authenticatedContext(uid).firestore();
   await assertFails(getDoc(doc(db,root)));
   await assertFails(getDocs(journal(db)));
  }
  for(const patch of [{enabled:false},{dirty:true},{rebuildRequired:true},{mode:'staging_snapshot'}]){
   await env.withSecurityRulesDisabled(async ctx=>setDoc(doc(ctx.firestore(),root),{...head,...patch}));
   await assertFails(getDoc(doc(owner,root)));
   await assertFails(getDocs(journal(owner)));
  }
 }finally{await env.cleanup();}
});

test('admitted student status cannot bypass financial clearance through legacy client writes',async()=>{
 const env=await initializeTestEnvironment({projectId:'demo-suffah-inventory',firestore:{host:'127.0.0.1',port:8080,rules:readFileSync('../../firestore.rules','utf8')}});
 try{
  await env.clearFirestore();
  await env.withSecurityRulesDisabled(async ctx=>{
   const db=ctx.firestore();
   await setDoc(doc(db,'school_sync_feeds','students'),{enabled:false});
   await setDoc(doc(db,'students','S1'),{admissionNo:'S1',rollNo:'12345',status:'admitted',active:true});
   await setDoc(doc(db,'students','S2'),{admissionNo:'S2',rollNo:'12346',status:'admitted',active:false});
   await setDoc(doc(db,'finance_fee_bills','B1'),{studentId:'S1',amountMinor:100000,paidMinor:0});
  });
  const owner=env.authenticatedContext('tQt6vca2zuagZipvknBwcmSRcrc2').firestore();
  await assertFails(updateDoc(doc(owner,'students','S1'),{active:false}));
  await assertFails(updateDoc(doc(owner,'students','S2'),{active:true}));
  await assertFails(updateDoc(doc(owner,'students','S1'),{enrollmentStatus:'graduated'}));
  await assertFails(setDoc(doc(owner,'students','S1','status_history','fake'),{to:'graduated',financialClearance:{outstandingMinor:0}}));
  await assertSucceeds(updateDoc(doc(owner,'students','S1'),{fullName:'Updated student'}));
 }finally{await env.cleanup();}
});
