import {processLeaveEvent} from './leave-events.js';
import {processSalaryEvent} from './salary-events.js';
import {runMonthlyFinance,applyRecurringScholarship,scholarshipPath} from './monthly-finance.js';
import {feeEventItems,scanFeeEvents} from './fee-events.js';
import {collectTeacherTasks} from './teacher-tasks.js';
import {adminRole,adminStages,nextAdminStage,stageSettings,collectAdminTasks} from './admin-tasks.js';
// Daily school automation, intentionally separate from chat/call delivery.
// No public operation accepts recipients, source IDs or message text.
const S=stringValue=>({stringValue}),B=booleanValue=>({booleanValue}),I=n=>({integerValue:String(n)});
const T=timestampValue=>({timestampValue});
const F=(fieldPath,op,value)=>({fieldFilter:{field:{fieldPath},op,value}});
const enc=new TextEncoder();
const dayMs=86400000;
const MAX_REQUESTS=43;
const MAX_ROWS=600;
const names=['feeDue','feeOverdue','absence','examPublished','examReminder','resultReleased','syllabusDeadline','syllabusRevision','classwork','salaryGenerated','salaryPaid','lowStock','contractExpiry'];
export const categories=names;
const texts={
 adminFeeCollections:['Daily fee collections','Review the previous day’s fee payments.'],
 adminFeeOutstanding:['Outstanding school fees','Review all unpaid fee bill balances.'],
 adminSalaryPayments:['Daily salary payments','Review the previous day’s salary payments.'],
 adminSalaryLiability:['Outstanding salary liabilities','Review unpaid salary bills.'],
 adminAttendance:['Incomplete class attendance','Review the missing attendance records.'],
 adminMarksPending:['Examination marks awaiting submission','Review draft examination papers.'],
 adminResultsReview:['Examination results awaiting release','Review submitted results.'],
 adminExamSchedule:['Upcoming examination schedule','Review upcoming papers.'],
 lowStockCanteen:['Canteen stock running low','Review the canteen inventory.'],
 lowStockStationery:['Stationery stock running low','Review stationery inventory.'],
 adminChangesPending:['Change requests awaiting approval','Review pending correction requests.'],
 adminLeavePending:['Leave requests awaiting decision','Review pending student leave requests.'],
 attendanceReminder:['Attendance register incomplete','Complete the assigned class attendance register.'],
 marksReminder:['Examination marks pending','Review and submit draft examination marks.'],
 teacherHomeworkDue:['Homework deadline approaching','Review your assigned homework due dates.'],
 teacherAssignmentDue:['Assignment deadline approaching','Review your assigned assignment due dates.'],
 teacherHomeworkReview:['Review recently due homework','Review homework whose due date has passed.'],
 teacherAssignmentReview:['Review recently due assignments','Review assignments whose due date has passed.'],
 teacherTimetable:['Today’s teaching timetable','Review your assigned periods for today.'],
 salaryPartial:['Salary payment recorded','A partial payment has been recorded against your salary.'],
 feeGenerated:['New school fee bill','A fee bill has been generated. Review your linked child’s Fees and dues.'],
 feePayment:['Fee payment recorded','A payment has been recorded against a linked child’s school fee bill. Review the current balance and receipt in Fees and dues.'],
 attendanceLate:['Late attendance recorded','A linked child was marked late. Review Attendance.'],
 attendanceLeave:['Leave attendance recorded','A linked child has a recorded leave day. Review Attendance.'],
 examRescheduled:['Examination rescheduled','An examination date or time has changed. Check the latest examination schedule.'],
 homeworkAssigned:['New homework','Review new homework for your linked child’s class.'],
 assignmentAssigned:['New assignment','Review a new assignment for your linked child’s class.'],
 homeworkDue:['Homework deadline approaching','Homework is due tomorrow. Review your linked child’s homework.'],
 assignmentDue:['Assignment deadline approaching','An assignment is due tomorrow. Review your linked child’s assignments.'],
 feeDue:['Fee reminder','Please review the current month’s tuition or transport balance in Fees and dues.'],
 feeOverdue:['Outstanding fee reminder','Please review outstanding monthly school fees in Fees and dues.'],
 absence:['Attendance notice','An absence has been recorded. Review your linked student’s attendance.'],
 examPublished:['Examination schedule updated','Review the published examination schedule in Examinations.'],
 examReminder:['Upcoming examination','An examination is scheduled soon. Review the current date sheet.'],
 resultReleased:['Examination results available','Review the released examination results in the school app.'],
 syllabusDeadline:['Teaching deadline reminder','Review approaching or overdue topics in Syllabus & Planning.'],
 syllabusRevision:['Curriculum revision','An approved curriculum revision is available in Syllabus & Planning.'],
 classwork:['New or upcoming classwork','Review assignments and homework in the school app.'],
 salaryGenerated:['Salary bill available','Review your salary records in the school app.'],
 salaryPaid:['Salary payment recorded','Review your salary payment records in the school app.'],
 lowStock:['Low inventory reminder','One or more active inventory items are at or below their reorder point.'],
 contractExpiry:['Staff contract reminder','Review staff contracts nearing expiration.'],
};
const priorityCategories=new Set(['feeGenerated','feePayment','feeDue','salaryGenerated','syllabusDeadline','teacherHomeworkReview','teacherAssignmentReview','adminExamSchedule','feeOverdue','absence','examRescheduled','examReminder','resultReleased','homeworkDue','assignmentDue','salaryPaid','contractExpiry','leaveRequest','leaveDecision','leaveStaffRequest','leaveStaffDecision','marksReminder','attendanceReminder','teacherHomeworkDue','teacherAssignmentDue','salaryPartial','adminAttendance','adminMarksPending','adminResultsReview','adminChangesPending','adminLeavePending','adminFeeOutstanding','adminSalaryLiability','lowStockCanteen','lowStockStationery']);
export function noticePriority(category){return priorityCategories.has(category)?'high':'normal';}
const bounded=(value,max=120)=>typeof value==='string'?Array.from(value.replace(/[\u0000-\u001f\u007f]/g,' ').trim()).slice(0,max).join(''):'';
const joinDetails=(...parts)=>parts.map(x=>bounded(x)).filter(Boolean).join(' · ');
const clock=n=>Number.isInteger(n)&&n>=0&&n<=1440?String(Math.floor(n/60)).padStart(2,'0')+':'+String(n%60).padStart(2,'0'):'';
const amount=n=>Number.isSafeInteger(n)&&n>=0?'PKR '+(n/100).toFixed(2):'';
const paperDetails=d=>joinDetails(d.title,d.subject,d.examDate,clock(d.startMinute)&&clock(d.endMinute)?clock(d.startMinute)+'–'+clock(d.endMinute):'');
export function noticeContent(category,details=''){
 const fallback=texts[category];
 if(!fallback)throw Error('Unknown notice category');
 return {title:bounded(fallback[0],100),detail:bounded(details,320)||fallback[1],priority:noticePriority(category)};
}
export function noticePush(deviceId,uid,notice){
 return {message:{token:deviceId,data:{type:'school_automation',recipientUid:uid,noticeId:notice.id,title:notice.title,detail:notice.detail,priority:notice.priority},android:{priority:notice.priority==='high'?'HIGH':'NORMAL',ttl:'86400s'}}};
}
export function prioritizedNotices(items){return [...items].sort((a,b)=>Number(b.priority==='high')-Number(a.priority==='high'));}
export function schoolDate(ms){return new Date(ms+5*3600000).toISOString().slice(0,10);}
export function addDays(date,n){return new Date(Date.parse(date+'T00:00:00Z')+n*dayMs).toISOString().slice(0,10);}
export function cycleDate(ms,minute){const local=new Date(ms+5*3600000);const date=local.toISOString().slice(0,10);return local.getUTCHours()*60+local.getUTCMinutes()<minute?addDays(date,-1):date;}
export function permitted(user,key){return user?.active===true&&user.removed!==true&&user.permissions?.[key]!==false;}
export function admitted(d){return d&&d.active!==false&&(d.status??'admitted')==='admitted'&&typeof d.classId==='string'&&d.classId.length>0;}
export function unpaid(d){return typeof d.amountMinor==='number'&&typeof d.paidMinor==='number'&&d.amountMinor>d.paidMinor;}
export function deadlineDue(t,progress,today,lead){return typeof t?.id==='string'&&validDate(t.due)&&t.due<=addDays(today,lead)&&!(progress.completed||[]).includes(t.id)&&Number(progress.partial?.[t.id]||0)<100;}
function validDate(v){return typeof v==='string'&&/^\d{4}-\d{2}-\d{2}$/.test(v)&&Number.isFinite(Date.parse(v));}
function recent(v,today){if(typeof v!=='string'||!Number.isFinite(Date.parse(v)))return false;const day=schoolDate(Date.parse(v));return day>=addDays(today,-1)&&day<=today;}
const b64=bytes=>btoa(String.fromCharCode(...new Uint8Array(bytes))).replace(/=/g,'').replace(/\+/g,'-').replace(/\//g,'_');
async function digest(parts){return Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256',enc.encode(JSON.stringify(parts))))).map(b=>b.toString(16).padStart(2,'0')).join('');}
let cached;
async function access(env,request){
 const account=JSON.parse(env.FCM_SERVICE_ACCOUNT||'{}');
 if(account.project_id!==env.FIREBASE_PROJECT_ID||!account.client_email||!account.private_key)throw Error('Configure matching service-account secret');
 if(cached?.email===account.client_email&&cached.exp>Date.now()+60000)return cached.token;
 const now=Math.floor(Date.now()/1000),aud='https://oauth2.googleapis.com/token';
 const input=b64(enc.encode(JSON.stringify({alg:'RS256',typ:'JWT'})))+'.'+b64(enc.encode(JSON.stringify({iss:account.client_email,scope:'https://www.googleapis.com/auth/datastore https://www.googleapis.com/auth/firebase.messaging',aud,iat:now,exp:now+3600})));
 const pem=account.private_key.replace(/-----[^-]+-----/g,'').replace(/\s/g,'');
 const key=await crypto.subtle.importKey('pkcs8',Uint8Array.from(atob(pem),c=>c.charCodeAt(0)),{name:'RSASSA-PKCS1-v1_5',hash:'SHA-256'},false,['sign']);
 const assertion=input+'.'+b64(await crypto.subtle.sign('RSASSA-PKCS1-v1_5',key,enc.encode(input)));
 const res=await request(aud,{method:'POST',body:new URLSearchParams({grant_type:'urn:ietf:params:oauth:grant-type:jwt-bearer',assertion})});
 if(!res.ok)throw Error('OAuth status '+res.status);
 const d=await res.json();cached={email:account.client_email,token:d.access_token,exp:Date.now()+d.expires_in*1000};return cached.token;
}
function decode(v){
 if(!v)return null;
 if('stringValue'in v)return v.stringValue;if('booleanValue'in v)return v.booleanValue;
 if('integerValue'in v)return Number(v.integerValue);if('doubleValue'in v)return Number(v.doubleValue);
 if('timestampValue'in v)return v.timestampValue;
 if('arrayValue'in v)return (v.arrayValue.values||[]).map(decode);
 if('mapValue'in v)return Object.fromEntries(Object.entries(v.mapValue.fields||{}).map(([k,x])=>[k,decode(x)]));
 return null;
}
function doc(d){return d?{id:d.name.split('/').pop(),path:d.name.split('/documents/')[1],updateTime:d.updateTime,data:Object.fromEntries(Object.entries(d.fields||{}).map(([k,v])=>[k,decode(v)]))}:null;}
function path(p){return p.split('/').map(encodeURIComponent).join('/');}
export function budgetedFetch(fetcher=fetch){let count=0,limit=MAX_REQUESTS;return {get count(){return count;},setLimit(n){limit=n;},async request(url,options){if(count>=limit)throw Error('Worker subrequest budget exhausted');if(++count>MAX_REQUESTS)throw Error('Worker subrequest budget exhausted');return fetcher(url,{...options,redirect:'manual'});}};}
async function database(env,budget){
 const token=await access(env,budget.request.bind(budget));
 const root='projects/'+env.FIREBASE_PROJECT_ID+'/databases/(default)/documents';
 const base='https://firestore.googleapis.com/v1/'+root;
 async function api(s,options={},allow404=false){
  const res=await budget.request(base+s,{...options,headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'}});
  if(allow404&&res.status===404)return null;
  if(!res.ok)throw Error('Firestore status '+res.status);
  return res.status===204?null:res.json();
 }
 async function get(p){return doc(await api('/'+path(p),{},true));}
 async function batchGet(paths,transaction){
  const result=new Map();
  for(let i=0;i<paths.length;i+=100){
   const rows=await api(':batchGet',{method:'POST',body:JSON.stringify({documents:paths.slice(i,i+100).map(p=>root+'/'+p),...(transaction?{transaction}:{})})});
   for(const r of rows)if(r.found){const d=doc(r.found);result.set(d.path,d.data);}
  }
  return result;
 }
 async function query(collection,{parent='',group=false,filters=[],fields,limit=MAX_ROWS,after='',one=false,pageSize=0,orderField='',orderType='stringValue',afterValue=null}={}){
  const result=[];let cursor=after,orderValue=afterValue;
  do{
   const q={from:[{collectionId:collection,allDescendants:group}],orderBy:[...(orderField?[{field:{fieldPath:orderField},direction:'ASCENDING'}]:[]),{field:{fieldPath:'__name__'},direction:'ASCENDING'}],limit:one?1:pageSize||Math.min(100,limit-result.length+1)};
   if(filters.length===1)q.where=filters[0];else if(filters.length>1)q.where={compositeFilter:{op:'AND',filters}};
   if(fields)q.select={fields:[...new Set([...fields,...(orderField?[orderField]:[])])].map(fieldPath=>({fieldPath}))};
   if(cursor)q.startAt={values:[...(orderField?[{[orderType]:orderValue}]:[]),{referenceValue:root+'/'+cursor}],before:false};
   const rows=(await api((parent?'/'+path(parent):'')+':runQuery',{method:'POST',body:JSON.stringify({structuredQuery:q})})).map(r=>r.document).filter(Boolean).map(doc);
   result.push(...rows);if(result.length>limit)throw Error('Source exceeds configured scan limit: '+collection);
   if(one||pageSize||rows.length<q.limit)return result;
   cursor=rows.at(-1).path;if(orderField)orderValue=rows.at(-1).data[orderField];
  }while(true);
 }
 async function aggregate(collection,aggregations,filters=[],readTime){
  const structuredQuery={from:[{collectionId:collection}]};
  if(filters.length===1)structuredQuery.where=filters[0];
  else if(filters.length>1)structuredQuery.where={compositeFilter:{op:'AND',filters}};
  const response=await api(':runAggregationQuery',{method:'POST',body:JSON.stringify({structuredAggregationQuery:{structuredQuery,aggregations},...(readTime?{readTime}:{})})});
  const result=response.find(r=>r.result?.aggregateFields);
  if(!result||!result.readTime)throw Error('Missing aggregate result: '+collection);
  return {values:Object.fromEntries(Object.entries(result.result.aggregateFields).map(([k,v])=>[k,decode(v)])),readTime:result.readTime};
 }
 async function sum(collection,field,readTime){
  const r=await aggregate(collection,[{alias:'total',sum:{field:{fieldPath:field}}}],[],readTime);
  if(!Object.hasOwn(r.values,'total'))throw Error('Missing sum result');
  return {total:r.values.total,readTime:r.readTime};
 }
 async function count(collection,filters){
  const r=await aggregate(collection,[{alias:'total',count:{}}],filters);
  if(!Number.isSafeInteger(r.values.total)||r.values.total<0)throw Error('Invalid count result');
  return r.values.total;
 }
 async function patch(p,fields,previous){
  const name=root+'/'+p;
  const write={update:{name,fields},currentDocument:previous?{updateTime:previous.updateTime}:{exists:false}};
  const result=await api(':commit',{method:'POST',body:JSON.stringify({writes:[write]})});
  // The commit response contains the exact optimistic-lock version of our write.
  // A follow-up GET costs a read and may observe another worker's later version.
  const updateTime=result?.writeResults?.[0]?.updateTime;
  if(typeof updateTime!=='string'||!Number.isFinite(Date.parse(updateTime)))throw Error('Missing Firestore commit update time');
  return doc({name,fields,updateTime});
 }
 async function createNotices(uid,items){
  const created=[];
  for(let i=0;i<items.length;i+=100){
   const part=items.slice(i,i+100);
   const writes=part.map(({id,category,title,detail,priority})=>({update:{name:root+'/automation_inboxes/'+uid+'/notices/'+id,fields:{category:S(category),title:S(title),detail:S(detail),priority:S(priority),read:B(false)}},updateTransforms:[{fieldPath:'createdAt',setToServerValue:'REQUEST_TIME'}],currentDocument:{exists:false}}));
   if(!writes.length)continue;
   const r=await api(':batchWrite',{method:'POST',body:JSON.stringify({writes})});
   if(!Array.isArray(r.status)||r.status.length!==writes.length)throw Error('Incomplete notice write response');
   for(let j=0;j<r.status.length;j++){const status=r.status[j];if(!status.code)created.push(part[j]);else if(![6,9].includes(status.code))throw Error('Notice write status '+status.code);}
  }
  return created;
 }
 async function push(uid,created){
  const devices=await query('push_devices',{filters:[F('uid','EQUAL',S(uid))],fields:['uid'],limit:10});
  const targets=devices.filter(d=>d.data.uid===uid);
  let failed=0;
  // Important items are sent first. Every created notice remains in the inbox
  // even when FCM or the bounded Worker request budget prevents tray delivery.
  for(const notice of prioritizedNotices(created)){
   console.log(JSON.stringify({event:'notification_delivery',kind:'notice',trace:notice.id,stage:'device_lookup',devices:targets.length}));
   for(const device of targets){
    if(budget.count>=MAX_REQUESTS-5){failed++;console.log(JSON.stringify({event:'notification_delivery',kind:'notice',trace:notice.id,stage:'budget',code:'DEFERRED_OR_SKIPPED'}));continue;}
    const res=await budget.request('https://fcm.googleapis.com/v1/projects/'+encodeURIComponent(env.FIREBASE_PROJECT_ID)+'/messages:send',{method:'POST',headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},body:JSON.stringify(noticePush(device.id,uid,notice))});
    let code='ACCEPTED';
    if(!res.ok){
     failed++;
     const error=await res.json().catch(()=>({}));
     const raw=error?.error?.details?.find(x=>typeof x?.errorCode==='string')?.errorCode||error?.error?.status;
     code=typeof raw==='string'&&/^[A-Z_]{1,60}$/.test(raw)?raw:'UNKNOWN';
    }
    console.log(JSON.stringify({event:'notification_delivery',kind:'notice',trace:notice.id,stage:'fcm',http:res.status,code}));
   }
  }
  return failed;
 }
 // Leave delivery keeps accepted device hashes between retries. Tokens
 // remain only in push_devices; never persist or log them in the outbox.
 async function pushLeave(uid,notice,previous=[]){
  const devices=await query('push_devices',{filters:[F('uid','EQUAL',S(uid))],fields:['uid'],limit:20});
  const accepted=new Set(previous),terminal=new Set();
  let failed=0,registered=0;
  for(const device of devices){
   if(device.data.uid!==uid)continue;
   registered++;
   const key=await digest(['leave-device',device.id]);
   if(accepted.has(key))continue;
   if(budget.count>=MAX_REQUESTS-3){failed++;continue;}
   try{
    // Recheck ownership immediately before sending to a shared device.
    if((await get('push_devices/'+device.id))?.data.uid!==uid)continue;
    const res=await budget.request('https://fcm.googleapis.com/v1/projects/'+encodeURIComponent(env.FIREBASE_PROJECT_ID)+'/messages:send',{
     method:'POST',headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},
     body:JSON.stringify(noticePush(device.id,uid,notice))});
    let code='ACCEPTED';
    if(res.ok)accepted.add(key);
    else{
     const error=await res.json().catch(()=>({}));
     const raw=error?.error?.details?.find(x=>typeof x?.errorCode==='string')?.errorCode||error?.error?.status;
     code=typeof raw==='string'&&/^[A-Z_]{1,60}$/.test(raw)?raw:'UNKNOWN';
     if(code==='UNREGISTERED')terminal.add(key);else failed++;
    }
    console.log(JSON.stringify({event:'notification_delivery',kind:'notice',trace:notice.id,stage:'fcm',http:res.status,code}));
   }catch(_){failed++;}
  }
  // Retry the bounded device group rather than silently treating a skipped
  // device as delivered. Normal accounts use 1–3 devices.
  const delivered=accepted.size>0;
  return {accepted:[...accepted].slice(0,20),retry:failed>0||!delivered,
    noDevices:registered===0,failed:failed+terminal.size};
 }
 async function createFinanceBills(collection,bills){
  if(!['finance_fee_bills','finance_salary_bills','finance_recurring_bills'].includes(collection)||bills.length>100)throw Error('Invalid finance batch');
  if(!bills.length)return {created:0,existing:0};
  // Monthly tuition/transport uses a transaction so a concurrent owner
  // scholarship approval cannot race a create-only bill.
  if(collection==='finance_fee_bills'){
   const begin=await api(':beginTransaction',{method:'POST',body:JSON.stringify({options:{readWrite:{}}})});
   const transaction=begin?.transaction;
   if(!transaction)throw Error('Could not start fee generation transaction');
   let committed=false;
   try{
    const found=await batchGet(bills.map(b=>collection+'/'+b.id),transaction);
    const fresh=bills.filter(b=>!found.has(collection+'/'+b.id));
    const policies=await batchGet([...new Set(fresh.map(b=>scholarshipPath(b.data)))],transaction);
    const writes=fresh.map(({id,data})=>{
     const d=applyRecurringScholarship(data,policies.get(scholarshipPath(data)));
     return {update:{name:root+'/'+collection+'/'+id,fields:Object.fromEntries(Object.entries(d).map(([k,v])=>[k,typeof v==='number'?I(v):typeof v==='boolean'?B(v):S(v)]))},updateTransforms:[{fieldPath:'createdAt',setToServerValue:'REQUEST_TIME'},{fieldPath:'updatedAt',setToServerValue:'REQUEST_TIME'}],currentDocument:{exists:false}};
    });
    if(writes.length){await api(':commit',{method:'POST',body:JSON.stringify({transaction,writes})});committed=true;}
    return {created:fresh.length,existing:bills.length-fresh.length};
   }finally{
    if(!committed){try{await api(':rollback',{method:'POST',body:JSON.stringify({transaction})});}catch(_){}}
   }
  }
  const writes=bills.map(({id,data})=>({update:{name:root+'/'+collection+'/'+id,fields:Object.fromEntries(Object.entries(data).map(([k,v])=>[k,typeof v==='number'?I(v):typeof v==='boolean'?B(v):S(v)]))},updateTransforms:[{fieldPath:'createdAt',setToServerValue:'REQUEST_TIME'},{fieldPath:'updatedAt',setToServerValue:'REQUEST_TIME'}],currentDocument:{exists:false}}));
  const result=await api(':batchWrite',{method:'POST',body:JSON.stringify({writes})});
  if(!Array.isArray(result.status)||result.status.length!==writes.length)throw Error('Incomplete bill write response');
  let created=0,existing=0;
  const conflicts=[];
  for(let i=0;i<result.status.length;i++){const s=result.status[i];if(!s.code)created++;else if(s.code===6||s.code===9)conflicts.push(collection+'/'+bills[i].id);else throw Error('Finance bill write status '+s.code);}
  if(conflicts.length){const found=await batchGet(conflicts);if(conflicts.some(p=>!found.has(p)))throw Error('Bill precondition not confirmed');existing+=conflicts.length;}
  return {created,existing};
 }
 return {get,batchGet,query,sum,count,patch,createNotices,push,pushLeave,createFinanceBills};
}
export function normalizedSettings(d={}){
 const integer=(v,min,max,fallback)=>Number.isInteger(v)&&v>=min&&v<=max?v:fallback;
 return {enabled:d.enabled===true,push:d.push===true,minute:integer(d.minute,0,1439,390),feeDay:integer(d.feeDay,1,28,5),overdueDay:integer(d.overdueDay,1,28,10),repeatDays:integer(d.repeatDays,1,28,7),examLead:integer(d.examLead,0,7,1),deadlineLead:integer(d.deadlineLead,0,30,7),contractLead:integer(d.contractLead,1,90,30),categories:Object.fromEntries(names.map(n=>[n,d.categories?.[n]===true]))};
}
export async function collect(db,user,owner,settings,today,stage='all'){
 const u=user.data,uid=user.id,role=uid===owner?'owner':u.role;
 if(u.active!==true||u.removed===true||(u.role==='owner'&&uid!==owner)||!['owner','principal','teacher','parent','examiner','inventory_manager','canteen_seller'].includes(role))return [];
 const enabled=k=>settings.categories[k]===true;
 const items=new Map(),month=today.slice(0,7),day=Number(today.slice(-2));
 const interval=String(Math.floor(Date.parse(today+'T00:00:00Z')/dayMs/settings.repeatDays));
 const add=(cat,key,setting=cat,identity=cat,details='')=>{if(setting===null||enabled(setting))items.set(identity+'|'+key,{category:cat,key,identity,...noticeContent(cat,details)});};
 const parent=role==='parent',teacher=role==='teacher',admin=role==='owner'||role==='principal';
 let childRows=[],classIds=new Set(),assignments=[],staffId=u.staffId;
 if(parent){
  const ids=[...new Set((Array.isArray(u.linkedStudentIds)?u.linkedStudentIds:[]).filter(x=>typeof x==='string'&&x&&!x.includes('/')))];
  if(ids.length>12)throw Error('Too many linked students');
  const children=await db.batchGet(ids.map(id=>'students/'+id));
  childRows=ids.map(id=>({id,data:children.get('students/'+id)})).filter(x=>admitted(x.data));
  classIds=new Set(childRows.map(x=>x.data.classId));
 }
 if(teacher){
  if(typeof staffId!=='string'||!staffId)return [];
  const staff=(await db.get('staff/'+staffId))?.data;
  if(staff?.active!==true||staff.roleType!=='teacher')return [];
  assignments=(await db.query('teacher_assignments',{filters:[F('staffId','EQUAL',S(staffId))]})).filter(a=>a.data.active===true&&a.data.staffId===staffId);
  classIds=new Set(assignments.map(a=>a.data.classId));
 }
 if(parent&&permitted(u,'parent_fees')&&(enabled('feeDue')||enabled('feeOverdue'))){
  for(const child of childRows){
   // Reuse the deployed studentId/status index; select only notification fields.
   // Include settled bills so partial and complete payments are both noticed.
   const statuses=enabled('feeDue')?['unpaid','partial','paid']:['unpaid','partial'];
   const bills=await db.query('finance_fee_bills',{filters:[F('studentId','EQUAL',S(child.id)),F('status','IN',{arrayValue:{values:statuses.map(S)}})],fields:['studentId','title','month','category','amountMinor','paidMinor','status','createdAt','updatedAt','lastPaymentId']});
   const linked=bills.filter(b=>b.data.studentId===child.id);
   for(const bill of linked){
    for(const item of feeEventItems(bill,today))add(item.category,item.key,'feeDue',item.category,item.detail);
   }
   const monthly=linked.filter(b=>['tuition','transport'].includes(b.data.category)&&unpaid(b.data));
   if(day>=settings.feeDay&&monthly.some(b=>b.data.month===month))add('feeDue',month);
   if(monthly.some(b=>typeof b.data.month==='string'&&(b.data.month<month||(b.data.month===month&&day>=settings.overdueDay))))add('feeOverdue',interval);
  }
 }
 if(parent&&permitted(u,'parent_attendance')&&enabled('absence')){
  for(const child of childRows){
   for(const date of [today,addDays(today,-1)]){
    const days=await db.query('days',{parent:'parent_attendance/'+child.id,filters:[F('date','EQUAL',S(date))],fields:['status','studentId','date']});
    for(const row of days){
     const d=row.data;
     if(d.studentId!==child.id||d.date!==date)continue;
     if(d.status==='absent')add('absence',date,'absence','absence','Absence recorded for '+date+'. View your linked child’s attendance.');
     if(d.status==='late')add('attendanceLate',child.id+'|'+date,'absence','attendanceLate','Late attendance recorded on '+date+'.');
     if(d.status==='leave')add('attendanceLeave',child.id+'|'+date,'absence','attendanceLeave','Leave attendance recorded on '+date+'.');
    }
   }
  }
 }
 if((parent&&permitted(u,'parent_exams')||teacher&&permitted(u,'teacher_academics'))&&['examPublished','examReminder','resultReleased'].some(enabled)){
  const selectors=teacher?[F('staffId','EQUAL',S(staffId))]:[...classIds].map(c=>F('classId','EQUAL',S(c)));
  const papers=new Map(),fields=['active','title','subject','classId','assignmentId','examDate','createdAt','updatedAt','resultStatus','startMinute','endMinute','rescheduleReason'];
  const since=new Date(Date.parse(addDays(today,-1)+'T00:00:00Z')-5*3600000).toISOString();
  for(const selector of selectors){
   if(enabled('examPublished')||parent&&enabled('resultReleased')){
    for(const row of await db.query('examinations',{filters:[selector,F('updatedAt','GREATER_THAN_OR_EQUAL',T(since))],fields,orderField:'updatedAt',orderType:'timestampValue'}))papers.set(row.id,row);
   }
   if(enabled('examReminder')){
    for(const row of await db.query('examinations',{filters:[selector,F('examDate','GREATER_THAN_OR_EQUAL',S(today)),F('examDate','LESS_THAN_OR_EQUAL',S(addDays(today,settings.examLead)))],fields,orderField:'examDate'}))papers.set(row.id,row);
   }
  }
  const assignmentIds=new Set(assignments.map(a=>a.id));
  const releases=[];
  for(const paper of papers.values()){
   const d=paper.data;if(teacher&&!assignmentIds.has(d.assignmentId)||parent&&!classIds.has(d.classId))continue;
   if(d.active===true&&recent(d.createdAt,today))add('examPublished',paper.id,'examPublished','examPublished',paperDetails(d));
   if(d.active===true&&recent(d.updatedAt,today)&&typeof d.rescheduleReason==='string'&&d.rescheduleReason.trim()){
    add('examRescheduled',JSON.stringify([paper.id,d.examDate,d.startMinute??null,d.endMinute??null,d.rescheduleReason]),'examPublished','examRescheduled',paperDetails(d));
   }
   if(d.active===true&&validDate(d.examDate)&&d.examDate>=today&&d.examDate<=addDays(today,settings.examLead))add('examReminder',paper.id+'|'+d.examDate,'examReminder','examReminder',paperDetails(d));
   if(parent&&enabled('resultReleased')&&d.resultStatus==='released'&&recent(d.updatedAt,today))releases.push(paper);
  }
  // A released class paper is not necessarily a result for the linked child.
  const marks=await db.batchGet(releases.flatMap(p=>childRows.filter(c=>c.data.classId===p.data.classId).map(c=>'examinations/'+p.id+'/marks/'+c.id)));
  for(const paper of releases){
   if(childRows.some(c=>c.data.classId===paper.data.classId&&typeof marks.get('examinations/'+paper.id+'/marks/'+c.id)?.score==='number'))add('resultReleased',paper.id,'resultReleased','resultReleased',joinDetails(paper.data.title,paper.data.subject,'Results published — view the result in the app.'));
  }
 }
 if(teacher)await collectTeacherTasks(db,u,staffId,assignments,settings,today,add);
 if(parent&&permitted(u,'parent_exams')&&enabled('classwork')){
  for(const c of classIds){
   const since=new Date(Date.parse(addDays(today,-1)+'T00:00:00Z')-5*3600000).toISOString();
   const fields=['active','kind','title','subject','classId','createdAt','dueDate'];
   const recentRows=await db.query('classwork',{filters:[F('classId','EQUAL',S(c)),F('createdAt','GREATER_THAN_OR_EQUAL',T(since))],fields,orderField:'createdAt',orderType:'timestampValue'});
   const dueRows=await db.query('classwork',{filters:[F('classId','EQUAL',S(c)),F('dueDate','EQUAL',S(addDays(today,1)))],fields});
   for(const row of [...recentRows,...dueRows]){
    const d=row.data;if(d.active!==true||d.classId!==c||!['assignment','homework'].includes(d.kind))continue;
    const homework=d.kind==='homework';
    // Keep the original creation-notice identity so an upgrade does not duplicate it.
    if(recent(d.createdAt,today))add(homework?'homeworkAssigned':'assignmentAssigned',row.id,'classwork','classwork',joinDetails(d.title,d.subject,d.dueDate?'Due: '+d.dueDate:''));
    if(d.dueDate===addDays(today,1))add(homework?'homeworkDue':'assignmentDue',row.id+'|'+d.dueDate,'classwork',homework?'homeworkDue':'assignmentDue',joinDetails(d.title,d.subject,'Due: '+d.dueDate));
   }
  }
 }
 if(teacher&&permitted(u,'teacher_payroll')&&(enabled('salaryGenerated')||enabled('salaryPaid'))){
  const selector=F('staffId','EQUAL',S(staffId)),fields=['staffId','title','month','createdAt','updatedAt','status','amountMinor','paidMinor','lastPaymentId','lastSalaryNotificationId'];
  const since=new Date(Date.parse(addDays(today,-1)+'T00:00:00Z')-5*3600000).toISOString();
  const bills=[...await db.query('finance_salary_bills',{filters:[selector,F('month','EQUAL',S(month))],fields}),...await db.query('finance_salary_bills',{filters:[selector,F('updatedAt','GREATER_THAN_OR_EQUAL',T(since))],fields,orderField:'updatedAt',orderType:'timestampValue'})];
  for(const b of bills){const d=b.data;if(d.staffId!==staffId)continue;
   const title=joinDetails(d.title||'Salary',d.month);
   if(d.month===month||recent(d.createdAt,today))add('salaryGenerated',b.id,'salaryGenerated','salaryGenerated',joinDetails(title,amount(d.amountMinor)?'Bill: '+amount(d.amountMinor):''));
   if(d.lastSalaryNotificationId&&d.lastSalaryNotificationId===d.lastPaymentId)continue; // grouped payments already have a durable notice
   if(d.status==='paid'&&Number.isSafeInteger(d.amountMinor)&&Number.isSafeInteger(d.paidMinor)&&d.paidMinor>=d.amountMinor&&(d.month===month||recent(d.updatedAt,today)))add('salaryPaid',b.id,'salaryPaid','salaryPaid',joinDetails(title,amount(d.paidMinor)?'Paid: '+amount(d.paidMinor):''));
   if(d.status==='partial'&&unpaid(d)&&d.paidMinor>0&&recent(d.updatedAt,today))add('salaryPartial',b.id+'|'+(d.lastPaymentId||d.paidMinor)+'|'+d.paidMinor,'salaryPaid','salaryPartial',joinDetails(title,'Paid to date: '+amount(d.paidMinor),'Balance: '+amount(d.amountMinor-d.paidMinor)));
  }
 }
 if((admin&&(stage==='all'||stage==='syllabus')&&(role==='owner'||permitted(u,'principal_syllabus'))||teacher&&permitted(u,'teacher_syllabus')||parent&&permitted(u,'parent_syllabus'))&&(enabled('syllabusRevision')||(!parent&&enabled('syllabusDeadline')))){
  const years=(await db.query('academic_years',{filters:[F('status','EQUAL',S('active'))],fields:['start','end']})).filter(y=>y.data.start<=today&&today<=y.data.end);
  if(years.length>1)throw Error('Overlapping active academic years');
  if(years.length===1){
   const year=years[0].id;let plans=[];
   if(admin){
    plans=await db.query('plans',{group:true,filters:[F('yearId','EQUAL',S(year))],fields:['published','yearId','topics','lastRevisionId']});
   }else if(teacher){
    const paths=[...new Set(assignments.filter(a=>a.data.subjectId).map(a=>'syllabus_classes/'+a.data.classId+'/years/'+year+'/plans/'+a.data.subjectId))];
    plans=Array.from(await db.batchGet(paths),([path,data])=>({path,data}));
   }else for(const c of classIds)plans.push(...await db.query('plans',{parent:'syllabus_classes/'+c+'/years/'+year,fields:['published','lastRevisionId']}));
   plans=plans.filter(p=>p.data.published===true&&p.path.startsWith('syllabus_classes/'));
   const progress=!parent&&enabled('syllabusDeadline')?await db.batchGet(plans.map(p=>p.path+'/progress/current')):new Map();
   for(const p of plans){
    if(p.data.lastRevisionId)add('syllabusRevision',p.path+'|'+p.data.lastRevisionId);
    if(!parent&&enabled('syllabusDeadline')){
     const due=(p.data.topics||[]).filter(t=>deadlineDue(t,progress.get(p.path+'/progress/current')||{},today,settings.deadlineLead));
     if(due.length){
      const assigned=teacher?assignments.find(a=>p.path==='syllabus_classes/'+a.data.classId+'/years/'+year+'/plans/'+a.data.subjectId)?.data:null;
      const detail=teacher?joinDetails(assigned?.className||assigned?.classId,assigned?.subject,due.slice(0,3).map(t=>joinDetails(t.topic||'Topic','Due '+t.due)).join(' | '),due.length>3?'+'+(due.length-3)+' more topics':''):'';
      add('syllabusDeadline',teacher?p.path+'|'+today:today,'syllabusDeadline','syllabusDeadline',detail);
     }
    }
   }
  }
 }
 await collectAdminTasks(db,uid,u,adminRole(uid,u,owner),settings,today,interval,add,stage);
 const output=[];
 for(const {category,key,identity,title,detail,priority} of items.values())output.push({category,id:await digest([uid,identity,key]),title,detail,priority});
 return output;
}
// The wake endpoint only processes trusted, already committed queue events.
export async function runSalaryEvents(env,now=Date.now(),fetcher=fetch){
 const budget=budgetedFetch(fetcher),db=await database(env,budget);
 return processSalaryEvent(db,budget,now);
}
export async function runLeaveEvents(env,now=Date.now(),fetcher=fetch){
 const budget=budgetedFetch(fetcher),db=await database(env,budget);
 return processLeaveEvent(db,budget,now);
}
export async function run(env,now=Date.now()){
 const budget=budgetedFetch(),db=await database(env,budget);
 // Transactional leave alerts do not wait for the daily reminder cycle.
 // One bounded queue batch per cron tick shares the same subrequest budget.
 if(await processSalaryEvent(db,budget,now))return;
 if(await processLeaveEvent(db,budget,now))return;
 const settings=normalizedSettings((await db.get('school_automation/settings'))?.data);
 if(!settings.enabled)return;
 const slot=cycleDate(now,settings.minute),today=schoolDate(now),p='school_automation/runtime';
 let state=await db.get(p),old=state?.data||{};
 if(Date.parse(old.leaseUntil)>now)return;
 if(!old.cycle&&slot!==today)return;
 if(old.cycle===slot&&old.complete===true)return;
 const cycle=old.cycle&&!old.complete?old.cycle:slot;
 let cursor=old.cycle===cycle?old.cursor||'':'',processed=old.cycle===cycle?old.processed||0:0,errors=old.cycle===cycle?old.errors||0:0,pushFailures=old.cycle===cycle?old.pushFailures||0:0;
 let retryPath=old.cycle===cycle?old.retryPath||'':'',attempts=old.cycle===cycle?old.attempts||0:0;
 let stageUser=old.cycle===cycle?old.stageUser||'':'',lastStage=old.cycle===cycle?old.lastStage||'':'';
 const pack=(complete,lease)=>({cycle:S(cycle),cursor:S(cursor),processed:I(processed),errors:I(errors),pushFailures:I(pushFailures),retryPath:S(retryPath),attempts:I(attempts),stageUser:S(stageUser),lastStage:S(lastStage),complete:B(complete),leaseUntil:T(new Date(lease).toISOString()),updatedAt:T(new Date().toISOString())});
 try{state=await db.patch(p,pack(false,now+180000),state);}catch(e){if(/status (400|409|412)$/.test(e.message))return;throw e;}
 // One recipient per tick, no whole-school data scan in a single invocation.
 // If a source fails, do not publish a partial set of notices for that user.
 let complete=false;
 try{
  const rows=await db.query('users',{filters:[F('active','EQUAL',B(true))],fields:['active','removed','role','staffId','linkedStudentIds','permissions'],one:true,after:cursor});
  if(!rows.length){complete=true;}
  else{
   const user=rows[0],role=adminRole(user.id,user.data,env.SCHOOL_OWNER_UID);
   const stages=adminStages(role,user.data,settings);
   if(stageUser!==user.path){stageUser=user.path;lastStage='';retryPath='';attempts=0;}
   const stage=role?nextAdminStage(stages,lastStage):'all';
   const finish=()=>{
    if(role&&stage&&nextAdminStage(stages,stage)){lastStage=stage;}
    else{processed++;cursor=user.path;stageUser='';lastStage='';}
    retryPath='';attempts=0;
   };
   if(role&&!stage){finish();}
   else try{
    budget.setLimit(MAX_REQUESTS-5);
    const items=await collect(db,user,env.SCHOOL_OWNER_UID,role?stageSettings(settings,stage):settings,today,stage);
    if(budget.count>MAX_REQUESTS-5)throw Error('Insufficient request budget for notice commit');
    const created=await db.createNotices(user.id,items);
    if(created.length&&settings.push){
     try{pushFailures+=await db.push(user.id,created);}
     catch(e){pushFailures++;console.warn('School push failed',e.message);}
    }
    finish();
   }catch(e){
    const retryKey=user.path+'|'+stage;
    attempts=retryPath===retryKey?attempts+1:1;retryPath=retryKey;
    console.error('School automation recipient stage failed',stage,e.message);
    // A failed finance source must not suppress all the other admin alerts.
    if(attempts>=3){errors++;finish();}
   }
  }
 }finally{
  // Reserve requests for cursor persistence; optimistic lease prevents overlap.
  budget.setLimit(MAX_REQUESTS);
  await db.patch(p,pack(complete,0),state);
 }
}
export async function runFeeEvents(env,now=Date.now()){
 const budget=budgetedFetch(),db=await database(env,budget);
 const settings=normalizedSettings((await db.get('school_automation/settings'))?.data);
 await scanFeeEvents(db,budget,settings,now,async(uid,item)=>({id:await digest([uid,item.category,item.key]),category:item.category,...noticeContent(item.category,item.detail)}));
}
export async function runFinanceSchedule(env,now=Date.now(),fetcher=fetch){
 const budget=budgetedFetch(fetcher),db=await database(env,budget);
 return runMonthlyFinance(db,budget,now);
}
export default {
 async fetch(request,env){
  const url=new URL(request.url);
  // This worker has no public routes or workers.dev URL. Only the private
  // service binding calls this fixed endpoint, with no supplied recipient.
  if(request.method!=='POST'||url.hostname!=='school-automation.internal'||!['/leave-wake','/salary-wake','/backup-status','/backup-start'].includes(url.pathname))
   return new Response('Not found',{status:404});
  // Suspended until a separately reviewed backup strategy is activated.
  if(url.pathname==='/backup-status')return Response.json({configured:false});
  if(url.pathname==='/backup-start')return Response.json({configured:false,accepted:false},{status:410});
  try{return Response.json({processed:url.pathname==='/salary-wake'?await runSalaryEvents(env):await runLeaveEvents(env)});}
  catch(e){console.error('Leave wake failed',e.message);return Response.json({processed:false},{status:503});}
 },
 async scheduled(event,env){try{if(event.cron==='*/10 * * * *')await runFinanceSchedule(env,event.scheduledTime);else if(event.cron==='*/5 * * * *')await runFeeEvents(env,event.scheduledTime);else if(event.cron==='* * * * *')await run(env,event.scheduledTime);}catch(e){console.error('School automation failed',e.message);}}
};
