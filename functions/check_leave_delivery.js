'use strict';
const {initializeApp,applicationDefault,deleteApp}=require('firebase-admin/app');
const {getFirestore}=require('firebase-admin/firestore');
async function main(){
 if(process.env.GOOGLE_CLOUD_PROJECT!=='suffah-high-school'||process.env.FIRESTORE_EMULATOR_HOST)throw Error('Explicit production read-only check required');
 const app=initializeApp({projectId:'suffah-high-school',credential:applicationDefault()});
 const db=getFirestore(app);
 try{
  const since=new Date(Date.now()-7*86400000).toISOString();
  const events=await db.collection('school_leave_events').where('createdAt','>=',since).orderBy('createdAt','desc').limit(100).get();
  const counts={},kinds={};let pushFailures=0,notified=0,noDeviceRecipients=0,pushAccepted=0,pendingWithLease=0,pendingWithAttempts=0;
  for(const doc of events.docs){
   const d=doc.data(),status=['pending','done','failed','delivery_failed'].includes(d.status)?d.status:'other';
   counts[status]=(counts[status]||0)+1;
   const kind=['submitted','decision'].includes(d.kind)?d.kind:'other';
   kinds[kind]=(kinds[kind]||0)+1;
   pushFailures+=Number(d.pushFailures)||0;notified+=Number(d.notified)||0;noDeviceRecipients+=Number(d.noDeviceRecipients)||0;pushAccepted+=Number(d.pushAccepted)||0;
   if(status==='pending'&&Date.parse(d.leaseUntil)>Date.now())pendingWithLease++;
   if(status==='pending'&&(Number(d.attempts)>0||Number(d.deliveryAttempts)>0))pendingWithAttempts++;
  }
  const owner='tQt6vca2zuagZipvknBwcmSRcrc2';
  const [ownerRow,principals,ownerDevices]=await Promise.all([
   db.doc('users/'+owner).get(),
   db.collection('users').where('role','==','principal').limit(100).get(),
   db.collection('push_devices').where('uid','==',owner).count().get()
  ]);
  let activePrincipals=0,principalsWithDevices=0;
  for(const row of principals.docs){
   const d=row.data();if(d.active!==true||d.removed===true)continue;
   activePrincipals++;
   const devices=await db.collection('push_devices').where('uid','==',row.id).count().get();
   if(devices.data().count>0)principalsWithDevices++;
  }
  console.log(JSON.stringify({periodDays:7,events:events.size,possiblyTruncated:events.size===100,statusCounts:counts,eventKinds:kinds,inboxNoticesCreated:notified,recordedPushFailures:pushFailures,recordedPushAccepted:pushAccepted,noDeviceRecipients,pendingWithLease,pendingWithAttempts,ownerActive:ownerRow.data()?.active===true,ownerRegisteredDevices:ownerDevices.data().count,activePrincipals,principalsWithDevices,readOnly:true},null,2));
 }finally{await db.terminate();await deleteApp(app);}
}
main().catch(e=>{console.error('Leave diagnostics failed:',e.code||e.name);process.exitCode=1;});
