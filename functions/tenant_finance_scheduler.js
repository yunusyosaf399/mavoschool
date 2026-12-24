'use strict';
const {Timestamp,FieldPath}=require('firebase-admin/firestore');
const {TenantAccessError}=require('./tenant_authorization');
const {version}=require('./tenant_admission');
const {financeAction}=require('./tenant_finance');
const {salaryAction}=require('./tenant_salary');
const {expenseAction}=require('./tenant_expenses');
const categories=['tuition','transport','salary'],backend='tenant_firebase_v1';
const safeId=x=>typeof x==='string'&&/^[A-Za-z0-9_-]{1,200}$/.test(x);
const fail=(m,s=400)=>{throw new TenantAccessError(m,s);};
const enabled=(env=process.env)=>env.TENANT_FINANCE_ENABLED==='true'&&env.TENANT_FINANCE_SCHEDULER_ENABLED==='true';
const allowed=(kind,env)=>kind==='salary'?env.TENANT_SALARY_ENABLED==='true':kind==='expense'?env.TENANT_EXPENSES_ENABLED==='true':categories.includes(kind);
const get=async(tx,ref)=>(await tx.get(ref)).data();
function scheduleFields(s){
 if(!s||typeof s.automaticEnabled!=='boolean'||!Number.isInteger(s.scheduleDay)||s.scheduleDay<1||s.scheduleDay>31||!Number.isInteger(s.scheduleMinute)||s.scheduleMinute<0||s.scheduleMinute>=1440||typeof s.scheduleTimeZone!=='string'||s.scheduleTimeZone.length>100)fail('Invalid monthly schedule.');
 try{new Intl.DateTimeFormat('en-GB',{timeZone:s.scheduleTimeZone}).format(new Date());}catch(_){fail('Invalid schedule time zone.');}
 return {automaticEnabled:s.automaticEnabled,scheduleDay:s.scheduleDay,scheduleMinute:s.scheduleMinute,scheduleTimeZone:s.scheduleTimeZone,schedulerBackend:backend};
}
function localParts(now,zone){
 const p=Object.fromEntries(new Intl.DateTimeFormat('en-GB',{timeZone:zone,year:'numeric',month:'2-digit',day:'2-digit',hour:'2-digit',minute:'2-digit',hourCycle:'h23'}).formatToParts(now).filter(v=>v.type!=='literal').map(v=>[v.type,v.value]));
 return {month:p.year+'-'+p.month,day:Number(p.day),minute:Number(p.hour)*60+Number(p.minute),lastDay:new Date(Date.UTC(Number(p.year),Number(p.month),0)).getUTCDate()};
}
function dueMonth(s,now){
 if(s?.automaticEnabled!==true||s.schedulerBackend!==backend)return null;
 const v=scheduleFields(s),local=localParts(now,v.scheduleTimeZone),day=Math.min(v.scheduleDay,local.lastDay);
 if(local.day<day||local.day===day&&local.minute<v.scheduleMinute)return null;
 // Manual billing and invoices retain the Pakistan accounting calendar.
 // Do not generate a future Pakistan billing month from an eastern time zone.
 const pk=localParts(now,'Asia/Karachi').month;
 const d=new Date(now.getTime()+5*3600000),previous=new Date(Date.UTC(d.getUTCFullYear(),d.getUTCMonth()-1,1)).toISOString().slice(0,7);
 return [pk,previous].includes(local.month)?local.month:null;
}
async function saveSchedules(scope,b,env=process.env){
 if(!enabled(env))fail('Finance scheduler is not enabled.',403);
 if(!Number.isSafeInteger(b.expectedRevision)||b.expectedRevision<0||!Array.isArray(b.categories)||!Array.isArray(b.plans)||b.categories.length>3||b.plans.length>300)fail('Invalid schedule changes.');
 const cats=new Map(),plans=new Map();
 for(const x of b.categories){if(!categories.includes(x?.category)||cats.has(x.category))fail('Invalid or duplicate billing category.');const v=scheduleFields(x);if(v.automaticEnabled&&!allowed(x.category,env))fail('Billing module is unavailable.',403);cats.set(x.category,v);}
 for(const x of b.plans){if(!safeId(x?.planId)||plans.has(x.planId)||typeof x.expectedUpdatedAt!=='string')fail('Invalid expense schedule.');const v=scheduleFields(x);if(v.automaticEnabled&&!allowed('expense',env))fail('Expense module is unavailable.',403);plans.set(x.planId,{v,expected:x.expectedUpdatedAt});}
 return scope.runTransaction(async(tx,school)=>{
  const control=school.collection('finance_scheduler_runtime').doc('settings'),old=await get(tx,control);
  if((old?.revision??0)!==b.expectedRevision)fail('Schedules changed. Reload before saving.',409);
  const settings=school.collection('finance_generation_settings'),current=await Promise.all(categories.map(k=>get(tx,settings.doc(k))));
  const rows=(await tx.get(school.collection('finance_recurring_plans').where('active','==',true).limit(501))).docs;
  if(rows.length>500)fail('Too many active expense plans for this scheduler.',409);
  const byId=new Map(rows.map(r=>[r.id,r.data()]));
  for(const [id,p] of plans){const prior=byId.get(id);if(!prior||prior.planId!==id||version(prior.updatedAt)!==p.expected)fail('Expense plan changed. Reload before saving.',409);}
  const now=Timestamp.now(),patch={updatedBy:scope.uid,updatedAt:now};
  const automatic=categories.some((k,i)=>(cats.get(k)??current[i])?.automaticEnabled===true)||[...byId].some(([id,p])=>(plans.get(id)?.v??p).automaticEnabled===true);
  for(const [k,v] of cats)tx.set(settings.doc(k),{category:k,...v,...patch});
  for(const [id,p] of plans)tx.update(school.collection('finance_recurring_plans').doc(id),{...p.v,...patch});
  tx.set(control,{revision:b.expectedRevision+1,...patch});
  tx.update(school,{financeSchedulerEnabled:automatic});
  return {revision:b.expectedRevision+1,enabled:automatic};
 });
}
const runId=(month,key)=>month.replace('-','')+'_'+key;
const jobKey=job=>job.kind==='expense'?'expense_'+job.id:job.kind;
const activeSchool=s=>s?.status==='active'&&s.financeSchedulerEnabled===true;
function jobRef(school,job){return job.kind==='expense'?school.collection('finance_recurring_plans').doc(job.id):school.collection('finance_generation_settings').doc(job.kind);}
async function processJob(db,school,job,now,env=process.env,pageSize=50){
 if(!enabled(env)||!allowed(job.kind,env)||job.kind==='expense'&&!safeId(job.id))return {skipped:true};
 return db.runTransaction(async tx=>{
  if(!activeSchool(await get(tx,school)))return {skipped:true};
  const setting=await get(tx,jobRef(school,job));
  if(job.kind==='expense'&&(setting?.active!==true||setting.planId!==job.id)||job.kind!=='expense'&&setting?.category!==job.kind)return {skipped:true};
  const month=dueMonth(setting,now);if(!month)return {skipped:true};
  const key=jobKey(job),ref=school.collection('finance_scheduler_runs').doc(runId(month,key)),old=await get(tx,ref);
  if(old?.status==='success')return {skipped:true};
  if(old&&(old.month!==month||old.category!==key||typeof old.cursor!=='string'||!['running','failed'].includes(old.status)||['created','existing','missingSetup','checked'].some(k=>!Number.isSafeInteger(old[k])||old[k]<0)))fail('Invalid scheduler run record.',409);
  const scope={uid:'tenant-finance-scheduler',runTransaction:operation=>operation(tx,school)};
  let result={created:0,existing:0,missingSetup:0},cursor=old?.cursor??'',done=true,checked=0;
  if(job.kind==='expense'){
   result=await expenseAction(scope,{action:'expenseGenerate',month,planIds:[job.id]});checked=1;
  }else{
   const collection=school.collection(job.kind==='salary'?'staff':'students');
   let query=collection.where('active','==',true).orderBy(FieldPath.documentId());
   if(cursor)query=query.startAfter(cursor);
   const docs=(await tx.get(query.limit(pageSize+1))).docs,page=docs.slice(0,pageSize);
   done=docs.length<=pageSize;checked=page.length;
   if(page.length)cursor=page.at(-1).id;
   const ids=[];
   if(job.kind==='salary'){
    for(const row of page)if(row.data().roleType==='teacher')ids.push(row.id);
   }else{
    const eligible=page.filter(r=>r.data().status==='admitted'&&safeId(r.data().classId));
    const classes=new Map(await Promise.all([...new Set(eligible.map(r=>r.data().classId))].map(async id=>[id,await get(tx,school.collection('classes').doc(id))])));
    for(const row of eligible)if(classes.get(row.data().classId)?.active===true)ids.push(row.id);
   }
   if(ids.length)result=job.kind==='salary'?await salaryAction(scope,{action:'financeGenerateSalaries',month,staffIds:ids}):await financeAction(scope,{action:'financeGenerateFees',month,studentIds:ids,tuition:job.kind==='tuition',transport:job.kind==='transport'});
  }
  const stamp=Timestamp.now(),data={month,category:key,status:done?'success':'running',cursor,created:(old?.created??0)+result.created,existing:(old?.existing??0)+result.existing,missingSetup:(old?.missingSetup??0)+(result.missingSetup??0),checked:(old?.checked??0)+checked,updatedAt:stamp,startedAt:old?.startedAt??stamp,...(done?{completedAt:stamp}:{})};
  tx.set(ref,data);return data;
 });
}
async function recordJobFailure(db,school,job,now,env){
 if(!enabled(env)||!allowed(job.kind,env))return;
 return db.runTransaction(async tx=>{
  if(!activeSchool(await get(tx,school)))return;
  const setting=await get(tx,jobRef(school,job));
  if(job.kind==='expense'&&(setting?.active!==true||setting.planId!==job.id)||job.kind!=='expense'&&setting?.category!==job.kind)return;
  const month=dueMonth(setting,now);if(!month)return;
  const key=jobKey(job),ref=school.collection('finance_scheduler_runs').doc(runId(month,key)),old=await get(tx,ref);
  if(old?.status==='success')return;
  if(old&&(old.month!==month||old.category!==key||typeof old.cursor!=='string'||!['running','failed'].includes(old.status)||['created','existing','missingSetup','checked'].some(k=>!Number.isSafeInteger(old[k])||old[k]<0)))return;
  const stamp=Timestamp.now();tx.set(ref,{month,category:key,status:'failed',cursor:old?.cursor??'',created:old?.created??0,existing:old?.existing??0,missingSetup:old?.missingSetup??0,checked:old?.checked??0,startedAt:old?.startedAt??stamp,updatedAt:stamp,failureCode:'generation_failed'});
 });
}
async function runSchool(db,school,now,env,logger){
 const runtime=school.collection('finance_scheduler_runtime').doc('status');
 const prior=(await runtime.get()).data();
 const settings=await Promise.all(categories.map(k=>school.collection('finance_generation_settings').doc(k).get()));
 const planRows=(await school.collection('finance_recurring_plans').where('automaticEnabled','==',true).limit(501).get()).docs;
 if(planRows.length>500)fail('Too many automatic expense plans.',409);
 const plans=planRows.filter(r=>r.data().active===true).sort((a,b)=>a.id<b.id?-1:a.id>b.id?1:0);
 const next=plans.filter(r=>r.id>(prior?.expenseCursor??''));const chosen=(next.length?next:plans).slice(0,5);
 const jobs=[...categories.filter((k,i)=>settings[i].data()?.automaticEnabled===true).map(kind=>({kind})),...chosen.map(r=>({kind:'expense',id:r.id}))];
 const results=await Promise.allSettled(jobs.map(async job=>{try{return await processJob(db,school,job,now,env);}catch(error){try{await recordJobFailure(db,school,job,now,env);}catch(_){logger.error('Tenant finance scheduler could not record failed job',{schoolId:school.id,category:job.kind});}throw error;}}));
 const failures=results.filter(r=>r.status==='rejected').length;
 if(failures)logger.error('Tenant finance scheduler jobs failed',{schoolId:school.id,failures});
 await db.runTransaction(async tx=>{if(!activeSchool(await get(tx,school)))return;tx.set(runtime,{backend,activeWorker:true,lastHeartbeatAt:Timestamp.now(),lastCompletedAt:Timestamp.now(),lastRunSucceeded:failures===0,lastRunSummary:{jobs:jobs.length,failures},expenseCursor:chosen.at(-1)?.id??'',currentMonth:localParts(now,'Asia/Karachi').month});});
 return {jobs:jobs.length,failures};
}
async function runTenantFinanceScheduler(db,now=new Date(),{env=process.env,logger=console}={}){
 if(!enabled(env))return {skipped:'disabled'};
 const control=db.collection('tenant_scheduler_control').doc('finance'),old=(await control.get()).data();
 let q=db.collection('schools').where('financeSchedulerEnabled','==',true).orderBy(FieldPath.documentId());
 if(old?.cursor)q=q.startAfter(old.cursor);
 const page=(await q.limit(5).get()).docs;
 const results=await Promise.allSettled(page.filter(r=>activeSchool(r.data())).map(r=>runSchool(db,r.ref,now,env,logger)));
 const failures=results.filter(r=>r.status==='rejected').length+results.filter(r=>r.status==='fulfilled').reduce((n,r)=>n+r.value.failures,0);
 await control.set({cursor:page.length===5?page.at(-1).id:'',lastCheckAt:Timestamp.now(),lastFailures:failures});
 if(failures)logger.error('Tenant finance scheduler completed with failures',{failures});
 return {schools:results.length,failures};
}
module.exports={saveSchedules,runTenantFinanceScheduler,processJob,dueMonth,localParts};
