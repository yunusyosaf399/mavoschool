'use strict';
const {fail,safeId}=require('./tenant_student_store');
const {makeFinanceAuditStore,wire}=require('./tenant_finance_audit_store');
const {createHash}=require('node:crypto');

const reconciliationChannels={cash:['Cash'],bank:['Bank Transfer','Bank Deposit'],easypaisa:['Easypaisa'],jazzcash:['JazzCash'],other:['Other']};
const DAY=86400000,MAX=100000000000;
const validMoney=n=>Number.isSafeInteger(n)&&Math.abs(n)<=MAX;
const today=now=>new Date(now+5*3600000).toISOString().slice(0,10);
const dateMs=d=>{
 if(typeof d!=='string'||!/^\d{4}-\d{2}-\d{2}$/.test(d))fail(400,'Use a valid school date.');
 const t=Date.parse(d+'T00:00:00Z');
 if(!Number.isFinite(t)||new Date(t).toISOString().slice(0,10)!==d)fail(400,'Use a valid school date.');
 return t;
};
const next=d=>new Date(dateMs(d)+DAY).toISOString().slice(0,10);
const stamp=d=>new Date(dateMs(d)-5*3600000).toISOString();
const clean=(v,max=500)=>{if(typeof v!=='string'||!v.trim()||v.trim().length>max)fail(400,'Enter a valid reason or evidence reference.');return v.trim();};
const sum=(a,b)=>{const v=a+b;if(!validMoney(v))fail(409,'Reconciliation total exceeds the safe range.');return v;};
const hash=async value=>createHash('sha256').update(JSON.stringify(value)).digest('hex');
const idOf=r=>r.path.split('/').at(-1);
function access(uid,user){if(user?.uid!==uid||user.role!=='owner'||user.active!==true)fail(403,'Verified school owner required.');}
function owner(uid,db){if(uid!==db.ownerUid)fail(403,'Verified school owner required.');}
function channelOf(v){if(!Object.hasOwn(reconciliationChannels,v))fail(400,'Select a valid reconciliation channel.');return v;}
const accountPath=c=>'finance_reconciliation_accounts/'+c;
const closePath=(c,d)=>accountPath(c)+'/closings/'+d;

async function calculateReconciliation(rows,channel,opening){
 if(!validMoney(opening))fail(409,'Invalid opening balance.');
 const methods=reconciliationChannels[channel],groups=new Map(),entries=[],ids=new Set();
 let credit=0,debit=0;
 for(const row of rows){
  const r=row.data,id=idOf(row);
  if(!Object.values(reconciliationChannels).flat().includes(r.method))fail(409,'Ledger contains an unknown payment method. Review accounts.');
  if(!methods.includes(r.method))continue;
  if(!safeId(id)||ids.has(id)||r.entryId!==id||r.currency!=='PKR'||!validMoney(r.amountMinor)||r.amountMinor<=0||
      !['credit','debit'].includes(r.direction)||typeof r.createdAt!=='string'||!Number.isFinite(Date.parse(r.createdAt)))fail(409,'Malformed ledger transaction. Review accounts.');
  ids.add(id);
  const key=r.correctionId?'REV:'+r.correctionId:r.salaryPaymentId?'SAL:'+r.salaryPaymentId:r.quickPaymentId?'QP:'+r.quickPaymentId:'TX:'+id;
  if(key.length>260)fail(409,'Invalid payment group.');
  const k=key+'|'+r.direction;
  const g=groups.get(k)||{id:k,reference:key,displayName:String(r.displayName||'').slice(0,150),direction:r.direction,amountMinor:0,count:0};
  g.amountMinor=sum(g.amountMinor,r.amountMinor);g.count++;groups.set(k,g);
  if(r.direction==='credit')credit=sum(credit,r.amountMinor);else debit=sum(debit,r.amountMinor);
  entries.push([id,r.direction,r.amountMinor,r.method,r.createdAt,k]);
 }
 const payments=[...groups.values()].sort((a,b)=>a.id.localeCompare(b.id));
 if(payments.length>250)fail(409,'Too many payment groups for a reconciliation period. Use a shorter period or contact the accounts office.');
 entries.sort((a,b)=>a[0].localeCompare(b[0]));
 return {openingMinor:opening,creditMinor:credit,debitMinor:debit,expectedMinor:sum(sum(opening,credit),-debit),entryCount:entries.length,payments,fingerprint:await hash(entries)};
}

function sameMatches(a,b){
 if(!Array.isArray(a)||!Array.isArray(b)||a.length!==b.length)return false;
 const fields=['id','reference','date','direction','amountMinor'];
 return a.every((m,i)=>fields.every(k=>m[k]===b[i]?.[k]));
}
async function preview(db,tx,channel,head,through,now){
 const from=head.data.nextDate,first=dateMs(from),last=dateMs(through);
 if(last<first||last-first>30*DAY||(channel==='cash'&&through!==from))fail(400,'Use the next unclosed date for cash, or a consecutive period of up to 31 days for other channels.');
 if(through>=today(now))fail(409,'Only completed Pakistan calendar days can be closed.');
 const rows=await db.reconciliationLedger(stamp(from),stamp(next(through)),tx,2000);
 const totals=await calculateReconciliation(rows,channel,head.data.balanceMinor);
 return {channel,from,through,headVersion:head.version,...totals};
}

async function reconciliationAction(db,uid,b,now=Date.now()){
 const channel=channelOf(b.channel),path=accountPath(channel);
 if(b.action==='financeReconciliationHistory'){
  access(uid,db.account);
  if(typeof (b.cursor??'')!=='string'||(b.cursor??'').length>5000)fail(400,'Invalid history cursor.');
  const page=await db.list(path+'/closings',{size:25,cursor:b.cursor||''});
  return {rows:page.rows.map(r=>r.data),cursor:page.cursor};
 }
 return db.transaction(async tx=>{
  access(uid,db.account);
  const head=await db.get(path,tx);
  if(b.action==='financeReconciliationStatus')return {writes:[],result:{channel,account:head?head.data:null,today:today(now)}};
  if(b.action==='financeReconciliationOpen'){
   owner(uid,db);
   dateMs(b.from);
   if(b.from>today(now)||!validMoney(b.openingMinor)||(channel==='cash'&&b.openingMinor<0))fail(400,'Invalid opening balance or start date.');
   const reference=clean(b.reference);
   if(head){
    if(head.data.firstDate===b.from&&head.data.initialMinor===b.openingMinor&&head.data.openingReference===reference)return {writes:[],result:{account:head.data}};
    fail(409,'Opening balance already exists. It cannot be overwritten.');
   }
   const data={channel,firstDate:b.from,nextDate:b.from,initialMinor:b.openingMinor,balanceMinor:b.openingMinor,openingReference:reference,openedBy:uid,closedCount:0};
   return {writes:[db.write(path,data,null,null,['openedAt'])],result:{account:data}};
  }
  if(!head)fail(409,'The owner must record an independently verified opening balance first.');
  if(b.action==='financeReconciliationPreview')return {writes:[],result:await preview(db,tx,channel,head,b.through,now)};
  if(b.action!=='financeReconciliationClose')fail(400,'Invalid reconciliation action.');
  dateMs(b.through);
  if(!safeId(b.operationId)||!validMoney(b.actualMinor)||(channel==='cash'&&b.actualMinor<0)||typeof b.fingerprint!=='string'||typeof b.headVersion!=='string')fail(400,'Invalid closing request.');
  const evidence=clean(b.evidence),note=typeof b.note==='string'?b.note.trim():'';
  if(note.length>1000)fail(400,'Closing note is too long.');
  const old=await db.get(closePath(channel,b.through),tx);
  if(old){
   if(old.data.channel===channel&&old.data.through===b.through&&old.data.operationId===b.operationId&&old.data.closedBy===uid&&old.data.actualMinor===b.actualMinor&&old.data.evidence===evidence&&old.data.note===note&&old.data.fingerprint===b.fingerprint&&sameMatches(old.data.matches||[],b.matches||[]))return {writes:[],result:{closing:old.data}};
   fail(409,'This period is already closed. Reload the register.');
  }
  const p=await preview(db,tx,channel,head,b.through,now);
  if(p.headVersion!==b.headVersion||p.fingerprint!==b.fingerprint)fail(409,'Ledger or opening balance changed. Preview the period again.');
  const difference=sum(b.actualMinor,-p.expectedMinor);
  let matches=[],writes=[];
  if(channel==='cash'){
   if(b.matches?.length)fail(400,'Cash closing does not use bank statement matches.');
   if(difference!==0){owner(uid,db);if(!note)fail(400,'Explain the cash discrepancy before recording it.');}
  }else{
   if(difference!==0)fail(409,'Statement balance differs from the ledger. Investigate before closing.');
   if(!Array.isArray(b.matches)||b.matches.length!==p.payments.length)fail(409,'Match every payment group to the independent statement before closing.');
   const lookup=new Map(p.payments.map(g=>[g.id,g])),refs=new Set(),seen=new Set();
   for(const m of b.matches){
    const g=lookup.get(m?.id),ref=clean(m?.reference,120);
    if(!g||seen.has(g.id)||refs.has(ref.toLowerCase())||m.amountMinor!==g.amountMinor||m.direction!==g.direction)fail(409,'Statement references, direction or amounts do not match the payment groups.');
    dateMs(m.date);
    if(m.date<p.from||m.date>p.through)fail(400,'Statement date must fall inside this closing period.');
    refs.add(ref.toLowerCase());seen.add(g.id);
    matches.push({id:g.id,reference:ref,date:m.date,direction:m.direction,amountMinor:m.amountMinor});
   }
   // Never match the same external statement reference twice in one channel.
   const markers=await Promise.all(matches.map(async m=>path+'/statement_refs/'+await hash(m.reference.toLowerCase())));
   const existing=await db.batchGet(markers,tx);
   if(existing.size)fail(409,'A statement reference was already used in another closing.');
   for(let i=0;i<markers.length;i++)writes.push(db.write(markers[i],{reference:matches[i].reference,closingDate:p.through,groupId:matches[i].id},null,null,['createdAt']));
  }
  // A shortage or overage is visible, not an invented ledger entry. Carry
  // forward the BOOK balance until a separate approved correction is posted.
  const {headVersion,...snapshot}=p;
  const closing={...snapshot,actualMinor:b.actualMinor,differenceMinor:difference,status:difference===0?'balanced':'discrepancy',evidence,note,matches,closedBy:uid,operationId:b.operationId};
  const patch={nextDate:next(p.through),balanceMinor:p.expectedMinor,lastClosedDate:p.through,lastDifferenceMinor:difference,closedCount:(head.data.closedCount||0)+1};
  writes.push(db.write(closePath(channel,p.through),closing,null,null,['closedAt']));
  writes.push(db.write(path,patch,head.version,Object.keys(patch),['updatedAt']));
  return {writes,result:{closing}};
 },{retryAborted:true});
}

const reconciliationActions=['financeReconciliationHistory','financeReconciliationStatus','financeReconciliationOpen','financeReconciliationPreview','financeReconciliationClose'];
async function tenantReconciliation(scope,b){if(!reconciliationActions.includes(b.action))fail(400,'Unknown reconciliation action.');return scope.runTransaction(async(tx,school)=>wire(await reconciliationAction(makeFinanceAuditStore(scope,tx,school),scope.uid,b)));}
module.exports={reconciliationActions,tenantReconciliation,calculateReconciliation};
