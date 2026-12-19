import {readFileSync} from 'node:fs';
import {test} from 'node:test';
import {initializeTestEnvironment,assertFails,assertSucceeds} from '@firebase/rules-unit-testing';
import {doc,setDoc,getDoc,serverTimestamp} from 'firebase/firestore';
const owner='tQt6vca2zuagZipvknBwcmSRcrc2';
test('valid Cloudflare monthly preferences are operator-only; audits remain server-only',async()=>{
 const env=await initializeTestEnvironment({projectId:'demo-suffah-inventory',firestore:{host:'127.0.0.1',port:8080,rules:readFileSync('../../firestore.rules','utf8')}});
 try{
  await env.clearFirestore();
  await env.withSecurityRulesDisabled(async c=>{
   await setDoc(doc(c.firestore(),'users/principal'),{role:'principal',active:true});
   await setDoc(doc(c.firestore(),'users/parent'),{role:'parent',active:true,linkedStudentIds:['s']});
  });
  const a=env.authenticatedContext(owner).firestore(),p=env.authenticatedContext('parent').firestore();
  const valid={category:'tuition',scheduleDay:31,scheduleMinute:480,scheduleTimeZone:'Asia/Riyadh',schedulerBackend:'cloudflare_v1',automaticEnabled:true,updatedBy:owner};
  const save=(db,data)=>setDoc(doc(db,'finance_generation_settings/tuition'),{...data,updatedAt:serverTimestamp()});
  await assertSucceeds(save(a,valid));
  for(const bad of [{scheduleDay:32},{scheduleDay:0},{scheduleMinute:1440},{scheduleMinute:-1},{scheduleTimeZone:'UTC+3'},{schedulerBackend:'bad'}])await assertFails(save(a,{...valid,...bad}));
  await assertFails(save(p,{...valid,updatedBy:'parent'}));
  await assertSucceeds(save(a,{category:'tuition',scheduleDay:27,automaticEnabled:false,updatedBy:owner}));
  await assertFails(save(a,{category:'tuition',scheduleDay:31,automaticEnabled:false,updatedBy:owner}));
  const plan={planId:'rent',name:'Rent',category:'Building',subcategory:'Rent',amountMinor:100000,active:true,currency:'PKR',updatedBy:owner,automaticEnabled:true,scheduleDay:31,scheduleMinute:0,scheduleTimeZone:'Asia/Karachi',schedulerBackend:'cloudflare_v1'};
  await assertSucceeds(setDoc(doc(a,'finance_recurring_plans/rent'),plan));
  await assertFails(setDoc(doc(p,'finance_recurring_plans/rent'),{...plan,updatedBy:'parent'}));
  await assertFails(setDoc(doc(a,'finance_scheduler_runtime/status'),{backend:'cloudflare_v1',lastHeartbeatAt:serverTimestamp()}));
  await assertFails(setDoc(doc(a,'finance_scheduler_runs/202612_tuition'),{status:'success'}));
  await assertFails(getDoc(doc(p,'finance_scheduler_runtime/status')));
 }finally{await env.cleanup();}
});

test('recurring scholarship bills require the approved rate and cannot be bypassed by legacy clients',async()=>{
 const env=await initializeTestEnvironment({projectId:'demo-suffah-inventory',firestore:{host:'127.0.0.1',port:8080,rules:readFileSync('../../firestore.rules','utf8')}});
 try{
  await env.clearFirestore();
  const policy={studentId:'s',category:'tuition',current:{id:'monthly1',from:202612,to:202701,bps:2500,note:'Approved scholarship'},previous:{id:'',from:0,to:0,bps:0,note:''}};
  await env.withSecurityRulesDisabled(async c=>{
   const d=c.firestore();
   await setDoc(doc(d,'students/s'),{active:true,status:'admitted',classId:'c'});
   await setDoc(doc(d,'users/parent'),{role:'parent',active:true,linkedStudentIds:['s']});
   await setDoc(doc(d,'finance_tuition_rates/c'),{amountMinor:400000});
   await setDoc(doc(d,'finance_recurring_scholarships/s_tuition'),policy);
   await setDoc(doc(d,'finance_transport_rates/s'),{amountMinor:100000,active:true});
   await setDoc(doc(d,'finance_recurring_scholarships/s_transport'),{...policy,category:'transport',current:{...policy.current,id:'transport100',bps:10000}});
  });
  const a=env.authenticatedContext(owner).firestore(),parent=env.authenticatedContext('parent').firestore();
  const bill=(month,category,extra={})=>{
   const billId='FEE-'+month.replace('-','')+'-'+category+'-s';
   return setDoc(doc(a,'finance_fee_bills/'+billId),{billId,month,category,title:'Monthly fee',studentId:'s',studentName:'Student',classId:'c',sourceRateId:category==='tuition'?'c':'s',amountMinor:400000,paidMinor:0,status:'unpaid',currency:'PKR',generatedBy:owner,createdAt:serverTimestamp(),updatedAt:serverTimestamp(),...extra});
  };
  const discounted={amountMinor:300000,originalAmountMinor:400000,adjustmentMinor:100000,scholarshipId:'monthly1',scholarshipBasisPoints:2500,scholarshipNote:'Approved scholarship'};
  await assertFails(setDoc(doc(a,'finance_recurring_scholarships/s_tuition'),{...policy,current:{...policy.current,bps:9000}}));
  await assertFails(getDoc(doc(parent,'finance_recurring_scholarships/s_tuition')));
  await assertSucceeds(getDoc(doc(a,'finance_recurring_scholarships/s_tuition')));
  await assertFails(bill('2026-12','tuition'));
  await assertFails(bill('2026-12','tuition',{...discounted,amountMinor:299999}));
  await assertFails(bill('2026-12','tuition',{...discounted,scholarshipBasisPoints:5000}));
  await assertSucceeds(bill('2026-12','tuition',discounted));
  await assertSucceeds(bill('2027-02','tuition'));
  await assertFails(bill('2027-03','tuition',discounted));
  await assertSucceeds(bill('2026-12','transport',{amountMinor:0,originalAmountMinor:100000,adjustmentMinor:100000,status:'paid',scholarshipId:'transport100',scholarshipBasisPoints:10000,scholarshipNote:'Approved scholarship'}));
 }finally{await env.cleanup();}
});
