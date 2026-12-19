'use strict';
const {CONFIG,SHARDS,project,bucket}=require('./school_change_feed');
const {isDeepStrictEqual}=require('node:util');

// Read-only preflight. This cannot activate, modify or repair a feed.
async function inspectDirectoryInTransaction(db,tx,root){
 const cfg=CONFIG[root];
 if(!Object.hasOwn(CONFIG,root))throw Error('Unsupported directory');
 const ref=db.doc('school_sync_feeds/'+root);
  const head=(await tx.get(ref)).data();
  const reasons=[];
  const fail=reason=>reasons.push(reason);
  if(!head)return {root,ready:false,reasons:['No staged feed']};
  if(head.schemaVersion!==1||head.category!==cfg.category||head.enabled!==false||head.mode!=='staging_snapshot')fail('Not a compatible disabled staging feed');
  if(head.dirty===true||head.rebuildRequired===true)fail('Reconciliation required');
  if(typeof head.generation!=='string'||!head.generation||!Number.isSafeInteger(head.revision)||!Number.isSafeInteger(head.floor)||head.floor<0||head.revision<head.floor||!Number.isSafeInteger(head.rowCount)||head.rowCount<0||head.rowCount>cfg.limit)fail('Invalid generation or revision metadata');
  const source=await tx.get(db.collection(root).limit(cfg.limit+1));
  if(source.size>cfg.limit)fail('Source exceeds supported row limit');
  const shards=await tx.getAll(...Array.from({length:SHARDS},(_,i)=>ref.collection('snapshot').doc(String(i))));
  const rows=new Map();
  for(let i=0;i<SHARDS;i++){
   const shard=shards[i].data();
   if(!shard||shard.generation!==head.generation||shard.index!==i||!Array.isArray(shard.rows)){
    fail('Invalid or missing shard '+i);continue;
   }
   for(const row of shard.rows){
    try{
     if(!row||rows.has(row.id)||bucket(row.id)!==i||!isDeepStrictEqual(row,project(root,row.id,row))){fail('Invalid projected row');continue;}
     rows.set(row.id,row);
    }catch(_){fail('Invalid projected row');}
   }
  }
  if(rows.size!==source.size||rows.size!==head.rowCount)fail('Directory row count mismatch');
  for(const record of source.docs){
   try{if(!isDeepStrictEqual(project(root,record.id,record.data()),rows.get(record.id)))fail('Source and snapshot differ');}
   catch(_){fail('Source projection invalid');}
  }
  return {root,ready:reasons.length===0,rows:source.size,revision:head.revision,reasons:[...new Set(reasons)]};
}
async function inspectDirectory(db,root){
 return db.runTransaction(tx=>inspectDirectoryInTransaction(db,tx,root),{readOnly:true});
}
async function main(){
 const projectId=process.env.GOOGLE_CLOUD_PROJECT;
 const host=process.env.FIRESTORE_EMULATOR_HOST;
 if(projectId!=='suffah-high-school'&&projectId!=='demo-suffah-sync')throw Error('Unsupported project');
 if(projectId==='demo-suffah-sync'&&host!=='127.0.0.1:8080')throw Error('Loopback emulator required');
 if(projectId==='suffah-high-school'&&host)throw Error('Refusing ambiguous project configuration');
 if(process.argv.length!==2)throw Error('No arguments accepted; this command is read-only');
 const {initializeApp,applicationDefault,deleteApp}=require('firebase-admin/app');
 const {getFirestore}=require('firebase-admin/firestore');
 const app=initializeApp({projectId,...(host?{}:{credential:applicationDefault()})}),db=getFirestore(app);
 try{
  const directories=[];
  for(const root of Object.keys(CONFIG))directories.push(await inspectDirectory(db,root));
  console.log(JSON.stringify({projectId,mode:'read-only',directorySnapshotsReady:directories.every(d=>d.ready),activationAuthorized:false,directories},null,2));
  if(directories.some(d=>!d.ready))process.exitCode=2;
 }finally{await db.terminate();await deleteApp(app);}
}
module.exports={inspectDirectory,inspectDirectoryInTransaction};
if(require.main===module)main().catch(e=>{console.error('Readiness verification failed:',e.code||e.name);process.exitCode=1;});
