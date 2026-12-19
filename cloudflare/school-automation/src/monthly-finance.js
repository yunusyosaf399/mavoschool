const S=stringValue=>({stringValue}),B=booleanValue=>({booleanValue});
const F=(fieldPath,op,value)=>({fieldFilter:{field:{fieldPath},op,value}});
const safeId=s=>typeof s==='string'&&s.length>0&&s.length<=250&&!s.includes('/')&&s!=='.'&&s!=='..';
const positive=n=>Number.isSafeInteger(n)&&n>0;
const text=(v,f='')=>typeof v==='string'?v.slice(0,2000):f;
export const backend='cloudflare_v1';
export function financeLocalTime(now,zone){
 if(typeof zone!=='string'||zone.length>100||!zone.includes('/'))throw Error('Invalid time zone');
 const p=Object.fromEntries(new Intl.DateTimeFormat('en-GB',{timeZone:zone,year:'numeric',month:'2-digit',day:'2-digit',hour:'2-digit',minute:'2-digit',hourCycle:'h23'}).formatToParts(new Date(now)).map(x=>[x.type,x.value]));
 return {month:p.year+'-'+p.month,day:Number(p.day),minute:Number(p.hour)*60+Number(p.minute),lastDay:new Date(Date.UTC(Number(p.year),Number(p.month),0)).getUTCDate()};
}
export function dueFinanceSchedule(d,now){
 if(d?.schedulerBackend!==backend||d.automaticEnabled!==true||!Number.isInteger(d.scheduleDay)||d.scheduleDay<1||d.scheduleDay>31||!Number.isInteger(d.scheduleMinute)||d.scheduleMinute<0||d.scheduleMinute>1439)return null;
 let local;try{local=financeLocalTime(now,d.scheduleTimeZone);}catch(_){return null;}
 const day=Math.min(d.scheduleDay,local.lastDay);
 return local.day>day||local.day===day&&local.minute>=d.scheduleMinute?local:null;
}
export function makeFinanceBill(kind,month,row,rate,klass){
 const d=row.data,ym=month.replace('-','');
 let id,data;
 if(kind==='expense'){
  if(d.active!==true||!positive(d.amountMinor))return null;
  id='EXP-'+ym+'-'+row.id;
  data={planId:row.id,category:'expense',subcategory:text(d.subcategory),expenseCategory:text(d.category,'Other'),title:text(d.name),description:text(d.description),amountMinor:d.amountMinor};
 }else if(kind==='salary'){
  if(d.active!==true||d.roleType!=='teacher'||!rate||!positive(rate.amountMinor)||!positive(rate.basicMinor)||![rate.allowanceMinor,rate.bonusMinor].every(x=>Number.isSafeInteger(x)&&x>=0)||rate.basicMinor+rate.allowanceMinor+rate.bonusMinor!==rate.amountMinor)return null;
  id='SAL-'+ym+'-'+row.id;
  data={category:'salary',title:'Monthly salary',staffId:row.id,staffName:[d.firstName,d.middleName,d.lastName].filter(x=>typeof x==='string'&&x).join(' ')||text(d.fullName),basicMinor:rate.basicMinor,allowanceMinor:rate.allowanceMinor,bonusMinor:rate.bonusMinor,description:text(rate.notes),amountMinor:rate.amountMinor};
 }else{
  if(d.active!==true||(d.status??'admitted')!=='admitted'||!safeId(d.classId)||klass?.active!==true||!rate||!positive(rate.amountMinor)||kind==='transport'&&rate.active===false)return null;
  id='FEE-'+ym+'-'+kind+'-'+row.id;
  data={category:kind,subcategory:'',title:kind==='tuition'?'Monthly tuition':'Monthly transport',description:'',studentId:row.id,studentName:text(d.fullName),rollNo:text(d.rollNo),classId:d.classId,className:[text(klass.name),text(klass.section)].filter(Boolean).join(' – '),amountMinor:rate.amountMinor,sourceRateId:kind==='tuition'?d.classId:row.id};
 }
 return {id,data:{...data,billId:id,month,paidMinor:0,status:'unpaid',currency:'PKR',generatedBy:'cloudflare-monthly-scheduler'}};
}
// Apply the policy inside the same transaction that creates a new fee bill.
export function applyRecurringScholarship(data,policy){
 if(!policy)return data;
 if(policy.studentId!==data.studentId||policy.category!==data.category)throw Error('Scholarship policy identity mismatch');
 const month=Number(data.month.replace('-',''));
 const periods=[policy.current,policy.previous].filter(p=>p?.id&&p.from<=month&&p.to>=month);
 if(periods.length>1)throw Error('Overlapping scholarship periods');
 if(!periods.length)return data;
 const p=periods[0],gross=data.amountMinor;
 if(!Number.isSafeInteger(gross)||gross<=0||gross>100000000000||!Number.isSafeInteger(p.bps)||p.bps<1||p.bps>10000||typeof p.note!=='string')throw Error('Invalid scholarship or fee amount');
 const reduction=Math.floor((gross*p.bps+5000)/10000);
 const net=gross-reduction;
 return {...data,originalAmountMinor:gross,adjustmentMinor:reduction,amountMinor:net,status:net===0?'paid':'unpaid',scholarshipId:p.id,scholarshipBasisPoints:p.bps,scholarshipNote:p.note};
}
export const scholarshipPath=data=>'finance_recurring_scholarships/'+data.studentId+'_'+data.category;
const sourceOf=kind=>kind==='salary'?'staff':'students';
const targetOf=kind=>kind==='salary'?'finance_salary_bills':kind==='expense'?'finance_recurring_bills':'finance_fee_bills';
const rateOf=kind=>'finance_'+kind+'_rates';
const auditId=j=>j.month.replace('-','')+'_'+j.category;
const rowPath=j=>j.kind==='expense'?'finance_recurring_plans/'+j.id:'finance_generation_settings/'+j.kind;
const encode=v=>typeof v==='number'?{integerValue:String(v)}:typeof v==='boolean'?B(v):S(String(v??''));
const fields=d=>Object.fromEntries(Object.entries(d).map(([k,v])=>[k,encode(v)]));
async function execute(db,budget,job,old,now){
 const path='finance_scheduler_runs/'+auditId(job);
 if(old?.data.status==='success'||Date.parse(old?.data.leaseUntil)>now)return false;
 let state={month:job.month,category:job.category,status:'running',backend,created:Number(old?.data.created||0),existing:Number(old?.data.existing||0),checked:Number(old?.data.checked||0),missingSetup:Number(old?.data.missingSetup||0),cursor:old?.data.cursor||'',leaseUntil:new Date(now+240000).toISOString(),lastError:''};
 let lock;
 try{lock=await db.patch(path,fields(state),old);}catch(e){if(/status (400|409|412)$/.test(e.message))return false;throw e;}
 try{
  // Recheck the stored schedule before each bounded page. A changed schedule
  // or paused plan stops future pages without reversing previously issued bills.
  for(let page=0;page<6&&budget.count<29;page++){
   const config=await db.get(rowPath(job));
   const local=dueFinanceSchedule(config?.data,now);
   if(!local||local.month!==job.month||job.kind==='expense'&&config.data.active!==true){state.status='paused';break;}
   let rows;
   if(job.kind==='expense')rows=[{id:job.id,data:config.data}];
   else rows=await db.query(sourceOf(job.kind),{filters:[F('active','EQUAL',B(true)),...(job.kind==='salary'?[F('roleType','EQUAL',S('teacher'))]:[])],after:state.cursor,pageSize:100});
   const eligible=rows.filter(r=>safeId(r.id)&&r.data.active===true&&(job.kind==='salary'?r.data.roleType==='teacher':job.kind==='expense'||(r.data.status??'admitted')==='admitted'&&safeId(r.data.classId)));
   const keys=new Set();
   if(job.kind!=='expense')for(const r of eligible){
    if(job.kind!=='salary')keys.add('classes/'+r.data.classId);
    keys.add(rateOf(job.kind)+'/'+(job.kind==='tuition'?r.data.classId:r.id));
   }
   const lookups=keys.size?await db.batchGet([...keys]):new Map();
   const bills=[];
   for(const r of eligible){
    const bill=makeFinanceBill(job.kind,job.month,r,lookups.get(rateOf(job.kind)+'/'+(job.kind==='tuition'?r.data.classId:r.id)),lookups.get('classes/'+r.data.classId));
    if(bill)bills.push(bill);else state.missingSetup++;
   }
   const outcome=await db.createFinanceBills(targetOf(job.kind),bills);
   state.created+=outcome.created;state.existing+=outcome.existing;state.checked+=rows.length;
   if(rows.length)state.cursor=rows.at(-1).path||'';
   if(job.kind==='expense'||rows.length<100)state.status='success';
   // Checkpoint each page. A crash before this commit replays create-only
   // writes; counts may classify earlier writes as existing but never overwrite.
   lock=await db.patch(path,fields(state),lock);
   if(state.status==='success')break;
  }
 }catch(e){state.status='failed';state.lastError=String(e.message||'Generation failed').slice(0,200);}
 finally{
  state.leaseUntil='';
  const update=fields(state);
  if(state.status==='success')update.completedAt={timestampValue:new Date(now).toISOString()};
  await db.patch(path,update,lock);
 }
 return true;
}
export async function runMonthlyFinance(db,budget,now=Date.now()){
 const [settings,plans]=await Promise.all([
  db.query('finance_generation_settings',{limit:10}),
  db.query('finance_recurring_plans',{filters:[F('automaticEnabled','EQUAL',B(true))],limit:500})
 ]);
 const jobs=[];
 for(const row of [...settings,...plans]){
  const expense=row.path.startsWith('finance_recurring_plans/');
  if(!safeId(row.id)||expense&&row.data.active!==true||!expense&&!['tuition','transport','salary'].includes(row.id))continue;
  const local=dueFinanceSchedule(row.data,now);if(!local)continue;
  jobs.push({id:row.id,kind:expense?'expense':row.id,category:expense?'expense_'+row.id:row.id,month:local.month});
 }
 // Read audit state once per due month, not once per candidate.
 const audits=new Map();
 for(const month of new Set(jobs.map(j=>j.month))){
  const rows=await db.query('finance_scheduler_runs',{filters:[F('month','EQUAL',S(month))],limit:600});
  for(const r of rows)audits.set(r.id,r);
 }
 const runtime=await db.get('finance_scheduler_runtime/status');
 // Old Firebase worker heartbeats are not mistaken for this worker.
 if(!runtime||runtime.data.backend!==backend||now-Date.parse(runtime.data.lastHeartbeatAt)>15*60000){
  try{await db.patch('finance_scheduler_runtime/status',{backend:S(backend),version:{integerValue:'2'},activeWorker:B(true),lastHeartbeatAt:{timestampValue:new Date(now).toISOString()}},runtime);}catch(e){if(!/status (400|409|412)$/.test(e.message))throw e;}
 }
 // Prioritize never-started jobs before resuming/failed ones to avoid starvation.
 jobs.sort((a,b)=>Number(audits.has(auditId(a)))-Number(audits.has(auditId(b)))||a.category.localeCompare(b.category));
 let processed=0;
 for(const j of jobs){
  if(budget.count>=27)break;
  const old=audits.get(auditId(j));
  if(old?.data.status==='success')continue;
  if(await execute(db,budget,j,old,now))processed++;
 }
 return {due:jobs.length,processed};
}
