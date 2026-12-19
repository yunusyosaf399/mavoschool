import {readFileSync} from 'node:fs';
import {test} from 'node:test';
import {initializeTestEnvironment,assertFails,assertSucceeds} from '@firebase/rules-unit-testing';
import {doc,setDoc,getDoc,getDocFromServer,deleteDoc,serverTimestamp,writeBatch,runTransaction} from 'firebase/firestore';

const owner='tQt6vca2zuagZipvknBwcmSRcrc2';
const control='school_leaving_certificate_control/sequence';
const records='school_leaving_certificates/';
const date='2026-12-10';
const data=(id,uid,sequence,extra={})=>({
  studentId:id,leavingDate:date,sequence,issuedBy:uid,issuedAt:serverTimestamp(),
  values:{name:'Example '+id,admissionNo:'A-'+id,leaving:date,issued:date,reason:'Transfer',
    roll:'1',bodyRoll:'1',session:'2026',bodySession:'2026',dues:'Cleared',library:'Cleared'},...extra
});
const idFor=id=>id+'_'+date;
const batch=(db,id,uid,sequence,extra={})=>{
  const b=writeBatch(db);
  b.set(doc(db,control),{lastSequence:sequence,lastId:idFor(id),updatedAt:serverTimestamp()});
  b.set(doc(db,records+idFor(id)),data(id,uid,sequence,extra));
  return b.commit();
};
test('certificate sequence and immutable issuance are atomic, authorized and unique',async()=>{
  const env=await initializeTestEnvironment({projectId:'demo-suffah-inventory',
    firestore:{host:'127.0.0.1',port:8080,rules:readFileSync('../../firestore.rules','utf8')}});
  try {
    await env.clearFirestore();
    await env.withSecurityRulesDisabled(async c=>{
      const db=c.firestore();
      for(const [id,role,active,removed] of [['principal','principal',true,false],['teacher','teacher',true,false],['parent','parent',true,false],['removed','principal',true,true],['inactive','principal',false,false]]) {
        await setDoc(doc(db,'users/'+id),{role,active,removed});
      }
      await setDoc(doc(db,'finance_fee_adjustments/private-adjustment'),{studentId:'s1',state:'pending',reason:'Private'});
      await setDoc(doc(db,'fee_concession_notices/ADJ-private-adjustment'),{studentId:'s1',noticeKind:'applied'});
      await setDoc(doc(db,'student_discipline_cases/private-case'),{studentId:'s1',state:'open',report:'Confidential fixture'});
      for(const id of ['s1','s2','s3','s4','draft','uncleared']){
        await setDoc(doc(db,'students/'+id),{
          fullName:'Example '+id,admissionNo:'A-'+id,status:id==='draft'?'draft':'admitted',active:id==='draft',
          enrollmentStatus:'withdrawn',lastStatusChangeId:'exit-'+id,enrollmentStatusDate:date});
        if(!['draft','uncleared'].includes(id))await setDoc(doc(db,'student_exit_clearances/'+id),{
          studentId:id,state:'approved',target:'withdrawn',approvedStatusChangeId:'exit-'+id,effectiveDate:date});
      }
    });
    const db=uid=>env.authenticatedContext(uid).firestore();
    const a=db(owner),p=db('principal');
    for(const uid of [owner,'principal','teacher','parent','removed','inactive']){
      for(const path of ['finance_fee_adjustments/private-adjustment','fee_concession_notices/ADJ-private-adjustment']){
        const ref=doc(db(uid),path);
        await assertFails(getDoc(ref));await assertFails(setDoc(ref,{state:'approved'}));await assertFails(deleteDoc(ref));
      }
      const privateCase=doc(db(uid),'student_discipline_cases/private-case');
      await assertFails(getDoc(privateCase));
      await assertFails(setDoc(privateCase,{state:'dismissal_approved'}));
      await assertFails(deleteDoc(privateCase));
    }
    await assertFails(setDoc(doc(a,control),{lastSequence:1,lastId:idFor('s1'),updatedAt:serverTimestamp()}));
    await assertFails(setDoc(doc(a,records+idFor('s1')),data('s1',owner,1)));
    await assertFails(batch(a,'s1',owner,2));
    await assertFails(batch(a,'draft',owner,1));
    await assertFails(batch(a,'uncleared',owner,1));
    await assertFails(setDoc(doc(a,'student_exit_clearances/uncleared'),{state:'approved',studentId:'uncleared',target:'withdrawn',approvedStatusChangeId:'exit-uncleared',effectiveDate:date}));
    await assertFails(getDoc(doc(db('parent'),'student_exit_clearances/s1')));
    await assertFails(batch(a,'s1',owner,1,{values:{...data('s1',owner,1).values,dues:'Outstanding'}}));
    await assertFails(batch(a,'s1',owner,1,{values:{...data('s1',owner,1).values,name:'Wrong'}}));
    for(const uid of ['teacher','parent','removed','inactive']) {
      await assertFails(batch(db(uid),'s1',uid,1));
      await assertFails(getDoc(doc(db(uid),control)));
    }
    await assertSucceeds(batch(a,'s1',owner,1));
    await assertFails(batch(p,'s1','principal',2));
    await assertFails(batch(p,'s2','principal',1));
    await assertSucceeds(batch(p,'s2','principal',2));
    await assertFails(deleteDoc(doc(a,records+idFor('s1'))));
    await assertFails(deleteDoc(doc(a,control)));
    await assertFails(setDoc(doc(a,records+idFor('s1')),data('s1',owner,3)));
    // Concurrent clients read the same counter and transactionally reserve distinct numbers.
    const reserve=async(client,id,uid)=>{
      const counter=doc(client,control),r=doc(client,records+idFor(id));
      for(let attempt=0;attempt<4;attempt++){
        let observed=null;
        try{
          return await runTransaction(client,async tx=>{
            const old=await tx.get(r);
            if(old.exists())return old.data().sequence;
            observed=(await tx.get(counter)).data().lastSequence;
            const n=observed+1;
            tx.set(counter,{lastSequence:n,lastId:idFor(id),updatedAt:serverTimestamp()});
            tx.set(r,data(id,uid,n));
            return n;
          });
        }catch(e){
          if(e.code!=='permission-denied'||observed===null||attempt===3)throw e;
          const fresh=await getDocFromServer(counter);
          if(fresh.metadata.fromCache||fresh.metadata.hasPendingWrites||
             !Number.isInteger(fresh.data()?.lastSequence)||fresh.data().lastSequence<=observed)throw e;
          // Match the app: retry only proven contention, not real access failures.
        }
      }
      throw Error('Exhausted certificate contention retries');
    };
    const numbers=await Promise.all([reserve(a,'s3',owner),reserve(p,'s4','principal')]);
    if(new Set(numbers).size!==2 || !numbers.includes(3)||!numbers.includes(4))throw Error('Duplicate or skipped sequence');
    const before=(await getDocFromServer(doc(a,control))).data().lastSequence;
    await assertFails(reserve(db('teacher'),'s3','teacher'));
    if(before!==4)throw Error('Incorrect final certificate sequence');
    if(await reserve(a,'s1',owner)!==1)throw Error('Reprint changed serial');
    if((await getDoc(doc(a,control))).data().lastSequence!==before)throw Error('Reprint advanced sequence');
    await assertFails(getDoc(doc(db('parent'),records+idFor('s1'))));
  } finally {await env.cleanup();}
});

test('experience references are monotonic and restricted to active owner or principal',async()=>{
  const env=await initializeTestEnvironment({projectId:'demo-suffah-inventory',
    firestore:{host:'127.0.0.1',port:8080,rules:readFileSync('../../firestore.rules','utf8')}});
  try{
    await env.clearFirestore();
    await env.withSecurityRulesDisabled(async c=>{
      for(const [id,role,active,removed] of [['principal','principal',true,false],['teacher','teacher',true,false],['parent','parent',true,false],['removed','principal',true,true],['inactive','principal',false,false]]){
        await setDoc(doc(c.firestore(),'users/'+id),{role,active,removed});
      }
    });
    const path='document_counters/experience_certificate';
    const db=uid=>env.authenticatedContext(uid).firestore();
    const write=(uid,n,actor=uid)=>setDoc(doc(db(uid),path),{lastNumber:n,updatedBy:actor,updatedAt:serverTimestamp()});
    for(const uid of ['teacher','parent','removed','inactive']){
      await assertFails(write(uid,1));
      await assertFails(getDoc(doc(db(uid),path)));
    }
    await assertFails(write(owner,2));
    await assertFails(write(owner,1,'principal'));
    await assertSucceeds(write(owner,1));
    await assertFails(write(owner,1));
    await assertFails(write(owner,3));
    await assertSucceeds(write('principal',2));
    await assertFails(write(owner,1));
    await assertFails(deleteDoc(doc(db(owner),path)));
    await assertFails(setDoc(doc(db(owner),path),{lastNumber:3,updatedBy:owner,updatedAt:serverTimestamp(),other:true}));
    const reserve=async uid=>{
      const client=db(uid),ref=doc(client,path);
      for(let i=0;i<4;i++){
        let observed=null;
        try{return await runTransaction(client,async tx=>{
          observed=(await tx.get(ref)).data().lastNumber;
          const next=observed+1;
          tx.set(ref,{lastNumber:next,updatedBy:uid,updatedAt:serverTimestamp()});
          return next;
        });}catch(e){
          if(e.code!=='permission-denied'||observed===null||i===3)throw e;
          const fresh=await getDocFromServer(ref);
          if(fresh.data().lastNumber<=observed)throw e;
        }
      }
      throw Error('Counter retries exhausted');
    };
    const reserved=await Promise.all([reserve(owner),reserve('principal')]);
    if(new Set(reserved).size!==2||!reserved.includes(3)||!reserved.includes(4))throw Error('Experience reference duplicate');
  }finally{await env.cleanup();}
});
