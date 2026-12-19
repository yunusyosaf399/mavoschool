import { readFileSync } from 'node:fs';
import {test} from 'node:test';
import {initializeTestEnvironment,assertFails,assertSucceeds} from '@firebase/rules-unit-testing';
import {doc,getDoc,getDocs,collection,setDoc,updateDoc,deleteDoc} from 'firebase/firestore';

test('published aggregates are readable by authorized administrators but not writable by clients',async()=>{
 const env=await initializeTestEnvironment({projectId:'demo-suffah-analytics',firestore:{
   host:'127.0.0.1',port:8080,rules:readFileSync('../../firestore.rules','utf8')}});
 try{
  await env.clearFirestore();
  const owner='tQt6vca2zuagZipvknBwcmSRcrc2';
  await env.withSecurityRulesDisabled(async ctx=>{
   const db=ctx.firestore();
   for(const [uid,role,active] of [['principal','principal',true],['disabled','principal',false],['teacher','teacher',true],['parent','parent',true]]){
    await setDoc(doc(db,'users',uid),{role,active,removed:false,permissions:{}});
   }
   await setDoc(doc(db,'school_analytics_months','2026-01'),{schemaVersion:1,complete:true,month:'2026-01'});
  });
  for(const uid of [owner,'principal']){
   const db=env.authenticatedContext(uid).firestore();
   const ref=doc(db,'school_analytics_months','2026-01');
   await assertSucceeds(getDoc(ref));
   await assertFails(getDocs(collection(db,'school_analytics_months')));
   await assertFails(updateDoc(ref,{complete:false}));
   await assertFails(deleteDoc(ref));
   await assertFails(setDoc(doc(db,'school_analytics_months','2026-02'),{complete:true}));
  }
  for(const uid of ['disabled','teacher','parent','unknown']){
   await assertFails(getDoc(doc(env.authenticatedContext(uid).firestore(),'school_analytics_months','2026-01')));
  }
  await assertFails(getDoc(doc(env.unauthenticatedContext().firestore(),'school_analytics_months','2026-01')));
 }finally{await env.cleanup();}
});
