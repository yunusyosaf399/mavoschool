'use strict';
const {CONFIG}=require('./school_change_feed');
const {inspectDirectoryInTransaction}=require('./check_directory_readiness');

const emulatorProject='demo-suffah-sync';
const liveProject='suffah-high-school';
const activationPhrase='ALL DEVICES UPDATED AND TESTED';
const rollbackPhrase='DISABLE DIRECTORY JOURNAL';
function guard(db,root,{operation,confirmation}={}){
 if(!Object.hasOwn(CONFIG,root))throw Error('Unsupported directory');
 if(db.projectId===emulatorProject&&process.env.FIRESTORE_EMULATOR_HOST==='127.0.0.1:8080')return;
 // Live switching is only available to an explicitly dispatched main-branch
 // workflow. No automatic push deployment can authorize the transition.
 const phrase=operation==='activate'?activationPhrase:rollbackPhrase;
 if(db.projectId!==liveProject||process.env.FIRESTORE_EMULATOR_HOST||
    process.env.GOOGLE_CLOUD_PROJECT!==liveProject||
    process.env.GITHUB_ACTIONS!=='true'||process.env.GITHUB_EVENT_NAME!=='workflow_dispatch'||
    process.env.GITHUB_REF!=='refs/heads/main'||process.env.DIRECTORY_ROLLOUT_GATE!=='verified-v1'||
    confirmation!==phrase)throw Error('Explicit verified production rollout authorization required');
}
// Revalidate inside the same transaction, rather than relying on the
// previously published readiness artifact. No source documents are written.
async function activateDirectory(db,root,confirmation){
 guard(db,root,{operation:'activate',confirmation});
 return db.runTransaction(async tx=>{
  const report=await inspectDirectoryInTransaction(db,tx,root);
  if(!report.ready)throw Error('Activation refused: '+report.reasons.join('; '));
  const ref=db.doc('school_sync_feeds/'+root);
  tx.update(ref,{enabled:true,mode:'atomic_v1',floor:report.revision,dirty:false,rebuildRequired:false});
  return {root,enabled:true,revision:report.revision};
 },{maxAttempts:3});
}
async function rollbackDirectory(db,root,confirmation){
 guard(db,root,{operation:'rollback',confirmation});
 return db.runTransaction(async tx=>{
  const ref=db.doc('school_sync_feeds/'+root),snap=await tx.get(ref);
  if(!snap.exists)return {root,enabled:false,changed:false};
  const h=snap.data();
  if(h.enabled===false&&h.mode==='staging_snapshot'&&h.rebuildRequired===true&&h.dirty===true)return {root,enabled:false,changed:false};
  tx.update(ref,{enabled:false,mode:'staging_snapshot',dirty:true,rebuildRequired:true});
  return {root,enabled:false,changed:true};
 },{maxAttempts:3});
}
async function main(){
 const [operation,root,...extra]=process.argv.slice(2);
 if(!['activate','rollback'].includes(operation)||!Object.hasOwn(CONFIG,root)||extra.length)throw Error('Specify activate|rollback and one directory');
 const projectId=process.env.GOOGLE_CLOUD_PROJECT;
 if(projectId!==liveProject)throw Error('Production command requires exact school project');
 const confirmation=process.env.DIRECTORY_ROLLOUT_CONFIRMATION;
 // Check all guards before creating credentials or opening a connection.
 guard({projectId},root,{operation,confirmation});
 const {initializeApp,applicationDefault,deleteApp}=require('firebase-admin/app');
 const {getFirestore}=require('firebase-admin/firestore');
 const app=initializeApp({projectId,credential:applicationDefault()}),db=getFirestore(app);
 try{
  const result=await (operation==='activate'?activateDirectory:rollbackDirectory)(db,root,confirmation);
  console.log(JSON.stringify(result));
 }finally{await db.terminate();await deleteApp(app);}
}
module.exports={activateDirectory,rollbackDirectory,guard};
if(require.main===module)main().catch(e=>{console.error('Directory rollout failed:',e.message);process.exitCode=1;});
