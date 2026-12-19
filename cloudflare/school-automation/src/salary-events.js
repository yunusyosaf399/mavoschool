// Durable salary notices. Recipient is resolved from the employee link,
// never from the payer's request. No FCM tokens are persisted in this queue.
const S=stringValue=>({stringValue}),I=n=>({integerValue:String(n)});
const fields=d=>Object.fromEntries(Object.entries(d).map(([k,v])=>[k,typeof v==='number'?I(v):S(String(v??''))]));
const safe=v=>typeof v==='string'&&/^[A-Za-z0-9_.-]{1,250}$/.test(v)&&v!=='.'&&v!=='..';
const roles=new Set(['owner','principal','teacher','examiner','accountant','clerk','canteen_seller','inventory_manager','it_admin']);
export const salaryRecipient=(u,staffId)=>u?.active===true&&u.removed!==true&&u.staffId===staffId&&roles.has(u.role)&&(u.role!=='teacher'||u.permissions?.teacher_payroll!==false);
const money=n=>Number.isSafeInteger(n)&&n>=0;
const amount=n=>'PKR '+(n/100).toFixed(2);
export async function salaryNotice(job,uid){
 const d=job.data;
 // Android accepts only lowercase SHA-256 notice IDs. Keep the ID stable
 // per receipt and recipient, including across delivery retries.
 const hash=await crypto.subtle.digest('SHA-256',new TextEncoder().encode(JSON.stringify(['salary',job.id,uid])));
 const id=Array.from(new Uint8Array(hash),b=>b.toString(16).padStart(2,'0')).join('');
 return {id,category:'salaryPaid',title:'Salary payment recorded',
  detail:'Paid: '+amount(d.amountMinor)+' · Salary months: '+d.months.split(',').slice(0,6).join(', ')+(d.months.split(',').length>6?' and more':'')+' · Remaining: '+amount(d.remainingMinor)+' · Receipt: '+d.paymentId,priority:'high'};
}
export async function processSalaryEvent(db,budget,now=Date.now()){
 const jobs=await db.query('school_salary_events',{filters:[{fieldFilter:{field:{fieldPath:'status'},op:'EQUAL',value:S('pending')}}],pageSize:30});
 const job=jobs.filter(j=>!(Date.parse(j.data.leaseUntil)>now)&&!(Date.parse(j.data.nextAttemptAt)>now))
  .sort((a,b)=>Number(a.data.attempts||0)-Number(b.data.attempts||0)||String(a.data.createdAt||'').localeCompare(String(b.data.createdAt||''))||a.id.localeCompare(b.id))[0];
 if(!job)return false;
 const d=job.data;
 let state={...d,leaseUntil:new Date(now+120000).toISOString(),nextAttemptAt:''};
 let locked;
 try{locked=await db.patch(job.path,fields(state),job);}catch(e){if(/status (400|409|412)$/.test(e.message))return true;throw e;}
 try{
  if(!safe(d.staffId)||!safe(d.paymentId)||job.id!==d.paymentId||!money(d.amountMinor)||d.amountMinor===0||!money(d.remainingMinor)||typeof d.months!=='string'||!d.months.split(',').every(m=>/^\d{4}-(0[1-9]|1[0-2])$/.test(m))){
   state.status='failed';state.error='Invalid salary event';return true;
  }
  // Verify the committed ledger anchor before issuing any payment alert.
  const ledger=(await db.get('finance_ledger/'+d.paymentId))?.data;
  if(!ledger||ledger.staffId!==d.staffId||ledger.direction!=='debit'||ledger.sourceType!=='salary'||ledger.salaryPaymentId!==d.paymentId){
   state.status='failed';state.error='Missing salary receipt';return true;
  }
  const users=await db.query('users',{filters:[{fieldFilter:{field:{fieldPath:'staffId'},op:'EQUAL',value:S(d.staffId)}}],fields:['staffId','role','active','removed','permissions'],limit:50});
  const user=users.filter(u=>safe(u.id)&&u.path>(state.cursor||'')&&salaryRecipient(u.data,d.staffId)).sort((a,b)=>a.path<b.path?-1:a.path>b.path?1:0)[0];
  if(!user){
   // No linked account yet: keep the event for a bounded retry period.
   if(!state.cursor&&(state.attempts||0)<4){state.attempts=Number(state.attempts||0)+1;state.nextAttemptAt=new Date(now+300000*state.attempts).toISOString();}
   else state.status=state.cursor?(Number(state.pushFailures||0)>0?'delivery_failed':'done'):'no_recipient';
   return true;
  }
  const current=(await db.get('users/'+user.id))?.data;
  if(!salaryRecipient(current,d.staffId)){state.cursor=user.path;state.attempts=0;return true;}
  const notice=await salaryNotice(job,user.id);
  await db.createNotices(user.id,[notice]);
  if(state.retryUid!==user.id){state.retryUid=user.id;state.acceptedDevices='';state.deliveryAttempts=0;}
  const previous=String(state.acceptedDevices||'').split(',').filter(x=>/^[a-f0-9]{64}$/.test(x));
  let outcome;
  try{outcome=await db.pushLeave(user.id,notice,previous);}catch(_){outcome={accepted:previous,retry:true,failed:1};}
  state.acceptedDevices=outcome.accepted.join(',');
  if(outcome.retry){
   state.deliveryAttempts=Number(state.deliveryAttempts||0)+1;
   if(state.deliveryAttempts<5){state.nextAttemptAt=new Date(now+60000*state.deliveryAttempts).toISOString();return true;}
  }
  state.pushFailures=Number(state.pushFailures||0)+(outcome.retry?Math.max(1,outcome.failed):outcome.failed);
  state.cursor=user.path;state.retryUid='';state.acceptedDevices='';state.deliveryAttempts=0;state.attempts=0;state.error='';
 }catch(_){
  state.attempts=Number(state.attempts||0)+1;state.error='Salary notification batch failed';
  if(state.attempts>=5)state.status='failed';
  else state.nextAttemptAt=new Date(now+60000*state.attempts).toISOString();
 }finally{
  state.leaseUntil='';state.updatedAt=new Date(now).toISOString();
  await db.patch(job.path,fields(state),locked);
 }
 return true;
}
