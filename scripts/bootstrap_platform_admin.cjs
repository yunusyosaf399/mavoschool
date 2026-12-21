const {initializeApp,cert}=require('../functions/node_modules/firebase-admin/app');
const {getAuth}=require('../functions/node_modules/firebase-admin/auth');
const {getFirestore,FieldValue}=require('../functions/node_modules/firebase-admin/firestore');
(async()=>{
 const projectId='mavoschool-c37c3';
 const credential=JSON.parse(process.env.FIREBASE_ADMIN_SERVICE_ACCOUNT_JSON||'{}');
 const uid=process.env.PLATFORM_ADMIN_UID;
 if(credential.project_id!==projectId || !uid) throw Error('Invalid project or missing administrator UID');
 initializeApp({credential:cert(credential),projectId});
 const user=await getAuth().getUser(uid);
 if(user.disabled || !user.emailVerified) throw Error('Administrator must be enabled and email verified');
 const ref=getFirestore().collection('platform_admins').doc(uid);
 await getFirestore().runTransaction(async tx=>{
  const existing=await tx.get(ref);
  if(existing.exists) {
   if(existing.data().role!=='super_admin'||existing.data().active!==true) throw Error('Existing administrator is not active; manual review required');
   return;
  }
  tx.create(ref,{role:'super_admin',active:true,createdAt:FieldValue.serverTimestamp()});
 });
 console.log('Platform administrator verified');
})().catch(e=>{console.error('Bootstrap failed:',e.code||e.message);process.exitCode=1;});
