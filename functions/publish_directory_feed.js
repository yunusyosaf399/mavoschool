'use strict';

// Manual execution only. Application Default Credentials are required.
// No credentials are printed; preview performs reads but never writes.
const {publishDirectory,CONFIG}=require('./school_change_feed');
async function main() {
  const args=process.argv.slice(2);
  const collection=args[0];
  if (!Object.hasOwn(CONFIG,collection) || args.length>2 ||
      (args.length===2 && args[1]!=='--publish-staging')) {
    throw Error('Usage: node publish_directory_feed.js classes|students|staff [--publish-staging]');
  }
  const {initializeApp,applicationDefault}=require('firebase-admin/app');
  const {getFirestore}=require('firebase-admin/firestore');
  const projectId=process.env.GOOGLE_CLOUD_PROJECT;
  if (projectId!=='suffah-high-school' &&
      !(projectId==='demo-suffah-sync' && process.env.FIRESTORE_EMULATOR_HOST)) {
    throw Error('Set GOOGLE_CLOUD_PROJECT to the school project or the dedicated test emulator');
  }
  if (projectId==='suffah-high-school' && process.env.FIRESTORE_EMULATOR_HOST) {
    throw Error('Refusing ambiguous production/emulator configuration');
  }
  initializeApp({projectId,...(process.env.FIRESTORE_EMULATOR_HOST?{}:{credential:applicationDefault()})});
  const db=getFirestore();
  const result=await publishDirectory(db,collection,{publish:args.length===2});
  console.log(JSON.stringify(result));
  console.log('Feed remains disabled. No source records were modified. Read estimate excludes retries and index charges.');
  await db.terminate();
}
main().catch(error=>{
  console.error('Directory feed publication failed:',error.code||error.name||'unknown');
  process.exitCode=1;
});
