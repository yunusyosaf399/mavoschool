'use strict';
// Read-only aggregates. No log messages, document IDs, tokens, or PII.
const {initializeApp,applicationDefault,deleteApp}=require('firebase-admin/app');
const {getFirestore}=require('firebase-admin/firestore');
function ageMinutes(value,now){
  const time=typeof value?.toMillis==='function'?value.toMillis():typeof value==='string'?Date.parse(value):NaN;
  return Number.isFinite(time)&&time<=now?Math.floor((now-time)/60000):null;
}
function status(value,now,max,enabled=true){
  if(!enabled)return {state:'disabled',ageMinutes:null};
  const age=ageMinutes(value,now);
  return {state:age===null?'unavailable':age>max?'stale':'fresh',ageMinutes:age};
}
function summarize(finance,settings,automation,fee,now){
  return {
    financeScheduler:finance?.backend==='cloudflare_v1'&&finance.activeWorker===true
      ?status(finance.lastHeartbeatAt,now,35):{state:'unavailable',ageMinutes:null},
    dailyAutomation:status(automation?.updatedAt,now,36*60,settings?.enabled===true),
    // Fee processing can be intentionally idle; age is evidence, not proof of failure.
    feeCursor:{state:fee?'recorded':'unavailable',ageMinutes:ageMinutes(fee?.updatedAt,now)},
    dailyRecordedErrors:Number.isSafeInteger(automation?.errors)?automation.errors:null,
    dailyRecordedPushFailures:Number.isSafeInteger(automation?.pushFailures)?automation.pushFailures:null,
  };
}
async function main(){
  if(process.env.GOOGLE_CLOUD_PROJECT!=='suffah-high-school'||process.env.FIRESTORE_EMULATOR_HOST)
    throw Error('Explicit production read-only check required');
  const app=initializeApp({projectId:'suffah-high-school',credential:applicationDefault()});
  const db=getFirestore(app);
  try{
    const rows=await Promise.all([
      'finance_scheduler_runtime/status','school_automation/settings','school_automation/runtime','school_automation/fee_runtime'
    ].map(path=>db.doc(path).get()));
    const report=summarize(...rows.map(row=>row.data()),Date.now());
    console.log(JSON.stringify({readOnly:true,checkedAt:new Date().toISOString(),...report},null,2));
    if(['stale','unavailable'].includes(report.financeScheduler.state)||
      ['stale','unavailable'].includes(report.dailyAutomation.state))process.exitCode=2;
  }finally{await db.terminate();await deleteApp(app);}
}
module.exports={ageMinutes,status,summarize};
if(require.main===module)main().catch(e=>{console.error('Health check failed:',e.code||e.name);process.exitCode=1;});
