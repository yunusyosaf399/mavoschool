import {libraryAction,libraryActions} from './library.js';
import {alumniAction,alumniActions} from './alumni.js';
import {yearClosingAction,yearClosingActions} from './academic-year-closing.js';
import {feeAdjustmentAction,adjustmentActions} from './fee-adjustments.js';
import {disciplineAction,disciplineActions} from './student-discipline.js';
import {studentExitAction,exitActions} from './student-exit.js';
import {disconnectDrive} from './drive-oauth.js';
import {createRemoteJWKSet,jwtVerify} from 'jose';
import {quickPay} from './quick-pay.js';
import {financeCorrectionAction} from './finance-corrections.js';
import {reconciliationAction} from './finance-reconciliation.js';
import {payEmployeeSalary} from './salary-pay.js';
import {directoryMutationWrites,directoryResetWrites} from './directory-feed.js';
import {directoryManagement,directoryActions} from './directory-management.js';
import {issueDmc} from './dmc.js';
import {storageAction,notificationPageSpec} from './storage.js';
import {registerParentNoticeDevice,registerSchoolNoticeDevice} from './notice-devices.js';
import {leaveAction} from './leave.js';
import {staffAction} from './staff-attendance.js';
import {feeConcessionAction} from './fee-concessions.js';
import {cashbookRecorders} from './cashbook-recorders.js';
import {groups,roots,OWNER,Denied,fail,safeId,validPath,active,resetAllowed,reviewer,correction} from './policy.js';
const keys=createRemoteJWKSet(new URL('https://www.googleapis.com/service_accounts/v1/jwk/securetoken@system.gserviceaccount.com'));
const enc=new TextEncoder();
const b64=bytes=>btoa(String.fromCharCode(...new Uint8Array(bytes))).replace(/=/g,'').replace(/\+/g,'-').replace(/\//g,'_');
let cached;
async function token(env){
  const a=JSON.parse(env.ADMIN_SERVICE_ACCOUNT||'{}');
  if(a.project_id!==env.FIREBASE_PROJECT_ID||!a.client_email||!a.private_key)fail(503,'Administration credentials not configured.');
  if(cached?.email===a.client_email&&cached.exp>Date.now()+60000)return cached.value;
  const now=Math.floor(Date.now()/1000),aud='https://oauth2.googleapis.com/token';
  const input=b64(enc.encode(JSON.stringify({alg:'RS256',typ:'JWT'})))+'.'+b64(enc.encode(JSON.stringify({iss:a.client_email,scope:'https://www.googleapis.com/auth/datastore https://www.googleapis.com/auth/monitoring.read',aud,iat:now,exp:now+3600})));
  const pem=a.private_key.replace(/-----[^-]+-----/g,'').replace(/\s/g,'');
  const key=await crypto.subtle.importKey('pkcs8',Uint8Array.from(atob(pem),c=>c.charCodeAt(0)),{name:'RSASSA-PKCS1-v1_5',hash:'SHA-256'},false,['sign']);
  const assertion=input+'.'+b64(await crypto.subtle.sign('RSASSA-PKCS1-v1_5',key,enc.encode(input)));
  const res=await fetch(aud,{method:'POST',redirect:'manual',body:new URLSearchParams({grant_type:'urn:ietf:params:oauth:grant-type:jwt-bearer',assertion})});
  if(!res.ok)fail(503,'Administration credentials rejected.');
  const data=await res.json();cached={email:a.client_email,value:data.access_token,exp:Date.now()+data.expires_in*1000};return cached.value;
}
const S=stringValue=>({stringValue});
function encode(v){
  if(v===null||v===undefined)return {nullValue:null};
  if(typeof v==='string')return S(v);
  if(typeof v==='boolean')return {booleanValue:v};
  if(typeof v==='number'&&Number.isFinite(v))return Number.isSafeInteger(v)?{integerValue:String(v)}:{doubleValue:v};
  if(Array.isArray(v))return {arrayValue:{values:v.map(encode)}};
  if(typeof v==='object')return {mapValue:{fields:fields(v)}};
  fail(400,'Unsupported value.');
}
const fields=v=>Object.fromEntries(Object.entries(v).map(([k,x])=>[k,encode(x)]));
function decode(v){
  if(!v)return null;
  if('stringValue'in v)return v.stringValue;if('booleanValue'in v)return v.booleanValue;
  if('integerValue'in v)return Number(v.integerValue);if('doubleValue'in v)return v.doubleValue;
  if('timestampValue'in v)return v.timestampValue;
  if('arrayValue'in v)return (v.arrayValue.values||[]).map(decode);
  if('mapValue'in v)return Object.fromEntries(Object.entries(v.mapValue.fields||{}).map(([k,x])=>[k,decode(x)]));
  if('referenceValue'in v)return v.referenceValue;
  if('geoPointValue'in v)return v.geoPointValue;
  if('bytesValue'in v)return '[binary data]';
  return null;
}
function doc(d){return d?{path:d.name.split('/documents/')[1],version:d.updateTime||'',data:Object.fromEntries(Object.entries(d.fields||{}).map(([k,v])=>[k,decode(v)]))}:null;}
const esc=p=>p.split('/').map(encodeURIComponent).join('/');
async function database(env){
  const auth=await token(env),prefix='projects/'+env.FIREBASE_PROJECT_ID+'/databases/(default)/documents/';
  return createFirestoreRestDatabase({auth,prefix,base:'https://firestore.googleapis.com/v1/'+prefix.slice(0,-1)});
}
// Transport is injectable only by code importing this factory, never by
// an HTTP request or a production environment variable.
export function createFirestoreRestDatabase({auth,prefix,base,transport=fetch}){
  let count=0;
  async function req(path,{method='GET',body,missing=false}={}){
    if(++count>43)fail(429,'Request budget reached. Continue in a smaller batch.');
    const res=await transport(base+path,{method,redirect:'manual',signal:AbortSignal.timeout(20000),headers:{Authorization:'Bearer '+auth,'Content-Type':'application/json'},...(body===undefined?{}:{body:JSON.stringify(body)})});
    if(missing&&res.status===404)return null;
    if(!res.ok){
      // Only a definitive Firestore ABORTED response is retryable. Never
      // automatically retry network failures or ambiguous commit outcomes.
      const error=await res.json().catch(()=>null);
      if(error?.error?.status==='ABORTED'){
        const conflict=new Denied(409,'Concurrent database change. Refresh and retry.');
        conflict.firestoreAborted=true;
        throw conflict;
      }
      if(res.status===429)fail(429,'Firestore quota or rate limit reached. Avoid repeated refreshes and check Firebase usage.');
      fail(res.status===409||res.status===412?409:503,'Database operation rejected. Refresh or check service-account access.');
    }
    return res.json();
  }
  const get=async(p,tx)=>tx?(await batchGet([p],tx)).get(p)??null:doc(await req('/'+esc(p),{missing:true}));
  const write=(p,data,version,mask,stamp=[],timestampFields=[])=>({update:{name:prefix+p,fields:{...fields(data),...Object.fromEntries(timestampFields.filter(k=>data[k]!=null).map(k=>[k,{timestampValue:data[k]}]))}},...(mask?{updateMask:{fieldPaths:mask}}:{}),...(stamp.length?{updateTransforms:stamp.map(fieldPath=>({fieldPath,setToServerValue:'REQUEST_TIME'}))}:{}),currentDocument:version?{updateTime:version}:{exists:false}});
  const remove=(p,version)=>({delete:prefix+p,currentDocument:{updateTime:version}});
  async function transaction(fn,{retryAborted=false}={}){
    const attempts=retryAborted?3:1;
    for(let i=0;i<attempts;i++){
      let tx;
      try{
        tx=(await req(':beginTransaction',{method:'POST',body:{options:{readWrite:{}}}})).transaction;
        const {writes,result,returnTimestampAt}=await fn(tx);
        const commit=await req(':commit',{method:'POST',body:{transaction:tx,writes}});
        if(returnTimestampAt!==undefined){
          const updatedAt=commit.writeResults?.[returnTimestampAt]?.transformResults?.[0]?.timestampValue;
          if(typeof updatedAt!=='string')fail(503,'Save committed, but its version was not returned. Reload the record.');
          return {...result,updatedAt};
        }
        return result;
      }catch(e){
        if(tx)try{await req(':rollback',{method:'POST',body:{transaction:tx}});}catch(_){}
        if(!e.firestoreAborted||i===attempts-1||count>=35)throw e;
        await new Promise(resolve=>setTimeout(resolve,30*(i+1)+Math.floor(Math.random()*60)));
      }
    }
  }
  async function list(p,{cursor='',size=20,missing=false}={}){
    const result=await req('/'+esc(p)+'?'+new URLSearchParams({pageSize:String(size),showMissing:String(missing),...(cursor?{pageToken:cursor}:{})}),{missing:true});
    return {rows:(result?.documents||[]).map(doc),cursor:result?.nextPageToken||''};
  }
  async function children(p){
    const result=await req((p?'/'+esc(p):'')+':listCollectionIds',{method:'POST',body:{pageSize:100}});
    if(result.nextPageToken)fail(409,'Too many child collections; narrow the selection.');
    return result.collectionIds||[];
  }
  async function query(collection,field,value){
    const result=await req(':runQuery',{method:'POST',body:{structuredQuery:{from:[{collectionId:collection}],where:{fieldFilter:{field:{fieldPath:field},op:'EQUAL',value:encode(value)}},limit:100}}});
    return result.filter(x=>x.document).map(x=>doc(x.document));
  }
  // Fixed ledger timestamp range: the server timestamp, not the bill month,
  // determines which Pakistan calendar day contains a cash movement.
  async function reconciliationLedger(from,to,tx,limit=2000){
    if(!tx||limit!==2000||!Number.isFinite(Date.parse(from))||!Number.isFinite(Date.parse(to)))fail(400,'Invalid reconciliation query.');
    const filters=[['GREATER_THAN_OR_EQUAL',from],['LESS_THAN',to]].map(([op,value])=>({fieldFilter:{field:{fieldPath:'createdAt'},op,value:{timestampValue:value}}}));
    const result=await req(':runQuery',{method:'POST',body:{transaction:tx,structuredQuery:{
      from:[{collectionId:'finance_ledger'}],
      select:{fields:['entryId','direction','amountMinor','currency','method','createdAt','displayName','quickPaymentId','salaryPaymentId','correctionId'].map(fieldPath=>({fieldPath}))},
      where:{compositeFilter:{op:'AND',filters}},limit:limit+1
    }}});
    const rows=result.filter(x=>x.document).map(x=>doc(x.document));
    if(rows.length>limit)fail(409,'Too many ledger transactions for this period. Use a shorter period or contact accounts.');
    return rows;
  }
  async function queryAll(collection,field,value,tx,limit=2000){
    const result=await req(':runQuery',{method:'POST',body:{transaction:tx,structuredQuery:{from:[{collectionId:collection}],where:{fieldFilter:{field:{fieldPath:field},op:'EQUAL',value:encode(value)}},limit:limit+1}}});
    const rows=result.filter(x=>x.document).map(x=>doc(x.document));
    if(rows.length>limit)fail(409,'Too many source records. Narrow the reporting period or archive old data.');
    return rows;
  }
  // Trusted promotion scans: bounded, transaction-consistent and never
  // exposed as an arbitrary client query endpoint.
  async function promotionQuery(collection,tx,{parent='',group=false,field,value,limit=2000}={}){
    const allowed=['marks','finance_fee_bills','finance_ledger','examinations','classwork','academic_years','plans','exam_term_cycles','exam_term_drafts','students','library_books'];
    if(!allowed.includes(collection)||!tx||!Number.isInteger(limit)||limit<1||limit>4000)fail(400,'Unsupported promotion query.');
    const result=await req((parent?'/'+esc(parent):'')+':runQuery',{method:'POST',body:{transaction:tx,structuredQuery:{
      from:[{collectionId:collection,...(group?{allDescendants:true}:{})}],
      ...(field?{where:{fieldFilter:{field:{fieldPath:field},op:'EQUAL',value:encode(value)}}}:{}),
      limit:limit+1
    }}});
    const rows=result.filter(x=>x.document).map(x=>doc(x.document));
    if(rows.length>limit)fail(409,'Enrollment history exceeds safe promotion limits. No records changed.');
    return rows;
  }
  async function batchGet(paths,tx){
    const out=new Map(),unique=[...new Set(paths)];
    for(let i=0;i<unique.length;i+=200){
      const response=await req(':batchGet',{method:'POST',body:{documents:unique.slice(i,i+200).map(p=>prefix+p),transaction:tx}});
      for(const row of response){if(row.found){const d=doc(row.found);out.set(d.path,d);}}
    }
    return out;
  }
  async function leavePage({field,value,cursor=''}){
    const collection='school_leave_requests';
    const result=await req(':runQuery',{method:'POST',body:{structuredQuery:{
      from:[{collectionId:collection}],
      ...(field?{where:{fieldFilter:{field:{fieldPath:field},op:'EQUAL',value:encode(value)}}}:{}),
      orderBy:[{field:{fieldPath:'__name__'},direction:'DESCENDING'}],limit:50,
      ...(cursor?{startAt:{values:[{referenceValue:prefix+collection+'/'+cursor}],before:false}}:{})
    }}});
    const rows=result.filter(x=>x.document).map(x=>doc(x.document));
    return {rows,cursor:rows.length===50?rows.at(-1).path.split('/').pop():''};
  }
  // Fixed, bounded historical staff-attendance query. No arbitrary path or
  // field selection from callers. Document IDs are ISO school dates.
  async function staffAttendancePage(from,to,cursor=''){
    const collection='staff_attendance_days',ref=date=>({referenceValue:prefix+collection+'/'+date});
    const result=await req(':runQuery',{method:'POST',body:{structuredQuery:{
      from:[{collectionId:collection}],
      orderBy:[{field:{fieldPath:'__name__'},direction:'ASCENDING'}],
      startAt:{values:[ref(cursor||from)],before:!cursor},
      endAt:{values:[ref(to)],before:false},
      limit:32
    }}});
    const rows=result.filter(x=>x.document).map(x=>doc(x.document));
    return {rows:rows.slice(0,31),cursor:rows.length>31?rows[30].path.split('/').pop():''};
  }
  async function notificationPage(group,cursor){
    const result=await req(':runQuery',{method:'POST',body:{structuredQuery:notificationPageSpec(group,cursor,prefix)}});
    return result.filter(x=>x.document).map(x=>doc(x.document));
  }
  async function deleteNotifications(rows){
    if(rows.length)await req(':commit',{method:'POST',body:{writes:rows.map(row=>remove(row.path,row.version))}});
  }
  return {get,write,remove,transaction,list,children,query,queryAll,reconciliationLedger,promotionQuery,batchGet,leavePage,staffAttendancePage,notificationPage,deleteNotifications,get count(){return count;}};

}
async function identity(request,env){
  const match=/^Bearer ([^\s]+)$/.exec(request.headers.get('Authorization')||'');
  if(!match)fail(401,'Sign in again.');
  try{
    const {payload}=await jwtVerify(match[1],keys,{issuer:'https://securetoken.google.com/'+env.FIREBASE_PROJECT_ID,audience:env.FIREBASE_PROJECT_ID,algorithms:['RS256']});
    if(!safeId(payload.sub))throw Error();
    return payload.sub;
  }catch(_){fail(401,'Invalid or expired school sign-in.');}
}
async function actor(db,uid,tx){
  const record=await db.get('users/'+uid,tx);
  return active(uid,record?.data);
}
// Production is a deployment invariant, not an app-controlled setting.
async function mode(){return 'production';}
const now=()=>new Date().toISOString();
const requestPath=id=>'school_change_requests/'+id;
async function target(db,user,path,tx){
  const record=await db.get(path,tx);
  if(!record?.version)fail(404,'Record no longer exists.');
  if(user.role==='it_admin')return record;
  if(user.role!=='teacher')fail(403,'Only IT administrators and teachers submit corrections.');
  const p=validPath(path),staff=user.staffId;
  if(!safeId(staff))fail(403,'No linked teacher.');
  const profile=await db.get('staff/'+staff,tx);
  if(profile?.data.active!==true||profile.data.roleType!=='teacher')fail(403,'Inactive teacher.');
  if(p[0]==='examinations'&&p.length===4&&p[2]==='marks'){
    const exam=await db.get(p.slice(0,2).join('/'),tx);
    if(exam?.data.staffId!==staff||exam.data.active!==true||user.permissions?.teacher_academics===false)fail(403,'Not your examination.');
    const a=await db.get('teacher_assignments/'+exam.data.assignmentId,tx);
    const klass=await db.get('classes/'+exam.data.classId,tx);
    if(a?.data.active!==true||a.data.staffId!==staff||a.data.classId!==exam.data.classId||a.data.subject!==exam.data.subject||klass?.data.active!==true)fail(403,'Teaching assignment is no longer active.');
  }else if(p[0]==='classwork'&&p.length===4&&p[2]==='grade_scores'){
    const w=await db.get(p.slice(0,2).join('/'),tx),d=w?.data;
    if(!d||d.active!==true||d.staffId!==staff||user.permissions?.teacher_classwork===false)fail(403,'Not your activity marks.');
    const a=await db.get('teacher_assignments/'+d.assignmentId,tx),klass=await db.get('classes/'+d.classId,tx);
    if(a?.data.active!==true||a.data.staffId!==staff||a.data.classId!==d.classId||a.data.subject!==d.subject||klass?.data.active!==true)fail(403,'Teaching assignment changed.');
  }else if(p[0]==='classwork'&&p.length===2){
    const a=await db.get('teacher_assignments/'+record.data.assignmentId,tx);
    const klass=await db.get('classes/'+record.data.classId,tx);
    if(klass?.data.active!==true||record.data.staffId!==staff||a?.data.active!==true||a.data.staffId!==staff||a.data.classId!==record.data.classId||a.data.subject!==record.data.subject||user.permissions?.teacher_classwork===false)fail(403,'Not your classwork.');
  }else if(p[0]==='attendance_days'&&p.length===4&&p[2]==='marks'){
    const link=await db.get('attendance_teacher_links/'+staff,tx);
    const day=await db.get(p.slice(0,2).join('/'),tx);
    const klass=record.data.classId;
    const assignment=await db.get('attendance_class_assignments/'+klass,tx);
    const schoolClass=await db.get('classes/'+klass,tx);
    if(schoolClass?.data.active!==true||!day||day.data.classId!==klass||link?.data.active!==true||link.data.classId!==klass||assignment?.data.active!==true||assignment.data.staffId!==staff||user.permissions?.teacher_attendance===false)fail(403,'Not your attendance class.');
  }else fail(403,'Teachers may request only assigned marks, classwork and attendance.');
  return record;
}
async function validateValue(db,kind,record,field,value,tx,operation='update'){
  if(kind==='activityMark'&&(!(typeof record.data.maximum==='number')||value>record.data.maximum))fail(400,'Activity marks exceed the maximum.');
  if(kind==='mark'){
    const exam=await db.get(record.path.split('/').slice(0,2).join('/'),tx);
    if(!exam||exam.data.active!==true||typeof exam.data.maxMarks!=='number'||(operation==='update'&&value>exam.data.maxMarks))fail(400,'Marks exceed the paper maximum.');
    if(operation==='delete'&&(exam.data.resultStatus||'draft')!=='draft')fail(409,'Only draft marks can be removed. Submitted or released results require a correction instead.');
    if(exam.data.cycleId){
      const cycle=await db.get('exam_term_cycles/'+exam.data.cycleId,tx);
      if(cycle?.data.status!=='active')fail(409,'Closed term marks are immutable. Use the formal correction process.');
    }
  }
}
async function previewReset(db,uid,user,body){
  resetAllowed(uid,user,await mode(db));
  const root=body.root;
  if(!roots.has(root))fail(400,'Choose a permitted school-data collection.');
  const rows=[];
  // Missing parents can have live children. Visit children before parents.
  // Each call is small enough for the free Worker subrequest budget.
  async function visit(collection,depth){
    if(depth>5)fail(409,'Collection nesting is too deep for this reset.');
    let cursor='';
    do{
      if(db.count>28||rows.length>=12)return false;
      const page=await db.list(collection,{cursor,size:12,missing:true});
      for(const item of page.rows){
        if(db.count>28||rows.length>=12)return false;
        const child=await db.children(item.path);
        for(const id of child){if(!safeId(id))fail(409,'Unsupported child collection.');if(!await visit(item.path+'/'+id,depth+1))return false;}
        if(item.version)rows.push({path:item.path,version:item.version});
      }
      cursor=page.cursor;
    }while(cursor);
    return true;
  }
  const done=await visit(root,0);
  if(!rows.length){if(!done)fail(409,'Could not reach a deletable leaf within the request budget.');return {count:0,more:false};}
  const id=crypto.randomUUID();
  return db.transaction(async tx=>{
    resetAllowed(uid,await actor(db,uid,tx),await mode(db,tx));
    return {writes:[db.write('development_reset_operations/'+id,{uid,root,rows,count:rows.length,status:'preview',expires:Date.now()+600000,createdAt:now()})],result:{operationId:id,count:rows.length,more:!done,counts:{[root]:rows.length},paths:rows.map(r=>r.path)}};
  });
}
export async function resetCommit(db,uid,body){
  if(!safeId(body.operationId)||body.confirmation!=='DELETE DEVELOPMENT DATA'||body.backupConfirmed!==true)fail(400,'Exact confirmation and verified backup required.');
  const path='development_reset_operations/'+body.operationId;
  return db.transaction(async tx=>{
    resetAllowed(uid,await actor(db,uid,tx),await mode(db,tx));
    const plan=await db.get(path,tx),d=plan?.data;
    if(d?.uid!==uid||d.status!=='preview'||d.expires<Date.now()||!roots.has(d.root)||!Array.isArray(d.rows)||d.rows.length<1||d.rows.length>12)fail(409,'Preview expired or already used.');
    const writes=[];
    for(const row of d.rows){
      if(validPath(row.path)[0]!==d.root)fail(403,'Invalid reset target.');
      const current=await db.get(row.path,tx);
      if(current?.version!==row.version)fail(409,'Records changed. Preview again.');
      writes.push(db.remove(row.path,row.version));
    }
    writes.push(...await directoryResetWrites(db,tx,d.rows.map(row=>row.path)));
    writes.push(db.write(path,{status:'completed',completedAt:now(),deletedCount:d.rows.length},plan.version,['status','completedAt','deletedCount']));
    return {writes,result:{deletedCount:d.rows.length}};
  });
}
export async function submit(db,uid,body){
  const {path,field,operation,value,reason}=body;
  const kind=correction(path,field,operation,value);
  if(typeof reason!=='string'||reason.trim().length<5||reason.length>1000)fail(400,'Provide a meaningful reason.');
  const id=crypto.randomUUID();
  return db.transaction(async tx=>{
    const user=await actor(db,uid,tx);
    const currentMode=await mode(db,tx);
    // Explicit teacher academic corrections require review in either configured
    // mode. IT personal corrections remain production-only.
    if(currentMode!=='production'&&!(currentMode==='development'&&user.role==='teacher'&&kind!=='personal'))
      fail(409,'Academic correction requests require an enabled school mode. IT corrections require Production mode.');
    if(user.role==='teacher'&&kind==='personal')fail(403,'Teacher cannot edit personal records.');
    const current=await target(db,user,path,tx);
    if(body.version&&body.version!==current.version)fail(409,'Record changed. Refresh.');
    if(!Object.hasOwn(current.data,field))fail(400,'Select an existing field.');
    if(!body.version&&(!Object.hasOwn(body,'expectedBefore')||JSON.stringify(current.data[field])!==JSON.stringify(body.expectedBefore)))fail(409,'Record changed. Reopen it before requesting a correction.');
    await validateValue(db,kind,current,field,value,tx,operation);
    const d={requester:uid,requesterRole:user.role,requesterName:user.displayName||user.role,path,field,operation,value:operation==='delete'?null:value,before:current.data[field],version:current.version,reason:reason.trim(),status:'pending',createdAt:now()};
    return {writes:[db.write(requestPath(id),d)],result:{id,status:'pending'}};
  });
}
export async function decide(db,uid,body){
  if(!safeId(body.id)||!['approve','reject'].includes(body.decision))fail(400,'Invalid decision.');
  return db.transaction(async tx=>{
    const user=await actor(db,uid,tx);
    const currentMode=await mode(db,tx);
    const request=await db.get(requestPath(body.id),tx),d=request?.data;
    if(d?.status!=='pending')fail(409,'Request already decided.');
    if(currentMode!=='production'&&!(currentMode==='development'&&d.requesterRole==='teacher'&&
      /^(attendance_days|examinations|classwork)\//.test(d.path)))
      fail(409,'This correction is unavailable in the current school mode.');
    reviewer(uid,user,d);
    const finish=(status,writes=[],message='')=>({writes:[...writes,db.write(request.path,{status,reviewedBy:uid,reviewedAt:now(),decisionMessage:message},request.version,['status','reviewedBy','reviewedAt','decisionMessage'])],result:{status}});
    if(body.decision==='reject')return finish('rejected',[],String(body.reason||'').slice(0,1000));
    const requester=await actor(db,d.requester,tx);
    if(requester.role!==d.requesterRole)fail(409,'Requester role changed.');
    const kind=correction(d.path,d.field,d.operation,d.value);
    const saved=await db.get(d.path,tx);
    if(!saved||saved.version!==d.version)return finish('conflict',[],'Record removed or changed since request. Submit a new request.');
    const current=await target(db,requester,d.path,tx);
    if(current.version!==d.version)return finish('conflict',[],'Record changed since request. Submit a new request.');
    await validateValue(db,kind,current,d.field,d.value,tx,d.operation);
    const next=d.operation==='delete'?(kind==='attendance'?'unmarked':kind==='work'?false:undefined):d.value;
    const update=next===undefined?{}:{[d.field]:next};
    const writes=[];
    if(kind==='mark'&&d.operation==='delete'){
      const p=d.path.split('/'),paper=await db.get(p.slice(0,2).join('/'),tx);
      writes.push(db.remove(d.path,current.version));
      if(paper.data.cycleId){
        const marked=(paper.data.markedStudentIds||[]).filter(id=>id!==p[3]);
        const patch={markedStudentIds:marked,lastMarkedStudentId:paper.data.lastMarkedStudentId===p[3]?'':paper.data.lastMarkedStudentId||''};
        writes.push(db.write(paper.path,patch,paper.version,Object.keys(patch)));
      }
    }else{
      if(kind==='personal'&&d.field==='fullName'&&Object.hasOwn(current.data,'searchName'))update.searchName=String(next).trim().toLowerCase();
      const mask=[...new Set([d.field,...Object.keys(update)])];
      writes.push(db.write(d.path,update,current.version,mask));
    }
    if(kind==='attendance'){
      const p=d.path.split('/'),mirror='parent_attendance/'+p[3]+'/days/'+p[1];
      // Invalidate the cached register in the same transaction as an approved correction.
      const day=await db.get(p.slice(0,2).join('/'),tx);
      if(day)writes.push(db.write(day.path,{lastEditedBy:uid},day.version,['lastEditedBy'],['lastEditedAt']));
      const old=await db.get(mirror,tx);
      if(old)writes.push(db.write(mirror,{status:next},old.version,['status']));
      else writes.push(db.write(mirror,{studentId:p[3],classId:current.data.classId,date:current.data.date,status:next}));
    }
    // Name corrections also update existing safe projections, without
    // changing relationship IDs. No raw edit of ledger or access controls.
    if(kind==='personal'&&d.path.startsWith('students/')&&['fullName','guardianName'].includes(d.field)){
      const id=d.path.split('/')[1];
      for(const path of ['parent_children/'+id,'parent_profiles/'+id,'inventory_student_directory/'+id,'student_photo_directory/'+id,'class_rosters/'+current.data.classId+'/students/'+id]){
        const old=await db.get(path,tx);
        if(old&&Object.hasOwn(old.data,d.field))writes.push(db.write(path,{[d.field]:next},old.version,[d.field]));
      }
    }
    if(kind==='personal'){
      const after={...current.data,...update};
      if(next===undefined)delete after[d.field];
      writes.push(...await directoryMutationWrites(db,tx,d.path,current.data,after));
    }
    return finish('applied',writes);
  });
}
export function wakeLeaveDelivery(env,ctx){
  if(!env.SCHOOL_AUTOMATION||typeof ctx?.waitUntil!=='function')return;
  // A committed leave request is successful even if the wake fails.
  // The automation cron will retry the same durable event.
  ctx.waitUntil(Promise.resolve().then(async()=>{
    const r=await env.SCHOOL_AUTOMATION.fetch('https://school-automation.internal/leave-wake',{method:'POST'});
    if(!r.ok)console.warn('Leave delivery wake unavailable',r.status);
  }).catch(()=>console.warn('Leave delivery wake unavailable')));
}
async function handle(request,env,ctx){
  const url=new URL(request.url);
  if(request.method==='GET'&&url.pathname==='/health')return {status:'ok',release:'admin-approvals-v1'};
  if(request.method!=='POST'||url.pathname!=='/v1')fail(404,'Not found.');
  const uid=await identity(request,env);
  if(Number(request.headers.get('Content-Length'))>64000)fail(413,'Request too large.');
  const raw=await request.text();if(raw.length>64000)fail(413,'Request too large.');
  let b;try{b=JSON.parse(raw);}catch(_){fail(400,'Invalid JSON.');}
  // Old clients cannot initiate backups or poll their status while disabled.
  if(['productionDriveConnect','productionBackupStatus','productionBackupStart'].includes(b.action)){
    if(uid!==OWNER)fail(403,'Owner access only.');
    fail(410,'Google Drive backup is disabled. Manual exports remain available.');
  }
  const db=await database(env);
  // Parents may register a private school notice device without acquiring any
  // administration or messaging privileges. All other actions use actor().
  if(b.action==='registerParentNoticeDevice')return registerParentNoticeDevice(db,uid,b);
  if(b.action==='registerSchoolNoticeDevice')return registerSchoolNoticeDevice(db,uid,b);
  if(['leaveSubmit','leaveList','leaveReview','leaveNoticeList','leaveNoticeRead'].includes(b.action)){
    const result=await leaveAction(db,uid,b);
    if(b.action==='leaveSubmit'||b.action==='leaveReview')wakeLeaveDelivery(env,ctx);
    return result;
  }
  if(['staffLeaveList','staffLeaveSubmit','staffLeaveReview','staffAttendanceLoad','staffAttendanceSave','staffLinkAccount','staffAttendanceAnalytics'].includes(b.action)){
    const result=await staffAction(db,uid,b);
    if(b.action==='staffLeaveSubmit'||b.action==='staffLeaveReview')wakeLeaveDelivery(env,ctx);
    return result;
  }
  if(b.action==='cashbookRecorders')return cashbookRecorders(db,uid,b);
  if(['feeConcessionList','feeConcessionApprove'].includes(b.action))return feeConcessionAction(db,uid,b);
  const user=await actor(db,uid);
  const currentMode=await mode(db);
  if(user.role==='it_admin'&&!['development','production'].includes(currentMode))fail(403,'IT access has not been enabled by the owner.');
  const admin=uid===OWNER||user.role==='it_admin';
  if(['storageMetrics','storageBucketPage','notificationCleanupStart','notificationCleanupPage'].includes(b.action))return storageAction(db,uid,b,env,()=>token(env));
  if(b.action==='productionDriveDisconnect'){
    if(uid!==OWNER||user.role!=='owner')fail(403,'Owner access only.');
    return disconnectDrive(db,env);
  }
  if(libraryActions.includes(b.action))return libraryAction(db,uid,b);
  if(alumniActions.includes(b.action))return alumniAction(db,uid,b);
  if(yearClosingActions.includes(b.action))return yearClosingAction(db,uid,b);
  if(disciplineActions.includes(b.action))return disciplineAction(db,uid,b);
  if(adjustmentActions.includes(b.action))return feeAdjustmentAction(db,uid,b);
  if(exitActions.includes(b.action))return studentExitAction(db,uid,b);
  if(directoryActions.includes(b.action))return directoryManagement(db,uid,b);
  if(['financeReconciliationStatus','financeReconciliationOpen','financeReconciliationPreview','financeReconciliationClose','financeReconciliationHistory'].includes(b.action))return reconciliationAction(db,uid,b);
  if(['financeCorrectionList','financeCorrectionSubmit','financeCorrectionReview'].includes(b.action))return financeCorrectionAction(db,uid,b);
  if(b.action==='quickPay')return quickPay(db,uid,b);
  if(b.action==='payEmployeeSalary'){
    const result=await payEmployeeSalary(db,uid,b);
    if(env.SCHOOL_AUTOMATION&&typeof ctx?.waitUntil==='function')ctx.waitUntil(Promise.resolve().then(async()=>{
      const r=await env.SCHOOL_AUTOMATION.fetch('https://school-automation.internal/salary-wake',{method:'POST'});
      if(!r.ok)console.warn('Salary delivery wake unavailable',r.status);
    }).catch(()=>console.warn('Salary delivery wake unavailable')));
    return result;
  }
  if(b.action==='issueDmc')return issueDmc(db,uid,b);
  if(b.action==='status')return {mode:currentMode,role:user.role};
  if(b.action==='catalog'){
    if(!admin)fail(403,'IT or owner only.');
    return {collections:[...roots],groups,buckets:['suffah-school-files'],mode:currentMode};
  }
  if(b.action==='browse'){
    if(!admin)fail(403,'IT or owner only.');
    validPath(b.path,false);
    const page=await db.list(b.path,{cursor:String(b.cursor||'').slice(0,5000)});
    return page;
  }
  if(b.action==='children'){
    if(!admin)fail(403,'IT or owner only.');
    validPath(b.path);
    return {collections:await db.children(b.path)};
  }
  if(b.action==='bucket'){
    if(!admin)fail(403,'IT or owner only.');
    const page=await env.STUDENT_FILES.list({limit:50,...(b.cursor?{cursor:String(b.cursor)}:{})});
    return {rows:page.objects.map(o=>({key:o.key,size:o.size,uploaded:o.uploaded.toISOString()})),cursor:page.truncated?page.cursor:''};
  }
  if(user.role==='teacher'&&['teacherItems','teacherMarks','teacherAttendance'].includes(b.action)){
    if(!safeId(user.staffId))fail(403,'No linked teacher.');
    const staff=await db.get('staff/'+user.staffId);
    if(staff?.data.active!==true||staff.data.roleType!=='teacher')fail(403,'Inactive teacher.');
  }
  if(b.action==='teacherAttendance'){
    if(user.role!=='teacher'||user.permissions?.teacher_attendance===false)fail(403,'Attendance permission required.');
    if(typeof b.date!=='string'||!/^\d{4}-\d{2}-\d{2}$/.test(b.date)||!Number.isFinite(Date.parse(b.date)))fail(400,'Choose a date.');
    const link=await db.get('attendance_teacher_links/'+user.staffId);
    if(link?.data.active!==true||!safeId(link.data.classId))fail(403,'No assigned attendance class.');
    const assignment=await db.get('attendance_class_assignments/'+link.data.classId);
    if(assignment?.data.active!==true||assignment.data.staffId!==user.staffId)fail(403,'Attendance assignment changed.');
    const path='attendance_days/'+link.data.classId+'_'+b.date.replace(/-/g,'')+'/marks';
    const parent=await db.get(path.split('/').slice(0,2).join('/'));
    if(!parent)return {path,rows:[],cursor:''};
    if(parent.data.classId!==link.data.classId||parent.data.date!==b.date)fail(403,'Invalid attendance register.');
    return {path,...await db.list(path)};
  }
  if(b.action==='teacherItems'){
    if(user.role!=='teacher'||!safeId(user.staffId))fail(403,'Teacher only.');
    const collection=b.collection;
    if(!['examinations','classwork'].includes(collection))fail(400,'Choose examinations or classwork.');
    if(user.permissions?.[collection==='classwork'?'teacher_classwork':'teacher_academics']===false)fail(403,'Permission disabled.');
    return {rows:(await db.query(collection,'staffId',user.staffId)).filter(r=>r.data.active===true)};
  }
  if(b.action==='teacherMarks'){
    if(user.role!=='teacher')fail(403,'Teacher only.');
    const path=b.path,p=validPath(path,false);
    if(p.length!==3||!((['examinations','attendance_days'].includes(p[0])&&p[2]==='marks')||(p[0]==='classwork'&&p[2]==='grade_scores')))fail(403,'Invalid marks collection.');
    const parent=await db.get(p.slice(0,2).join('/'));
    if(!parent)fail(404,'No saved register.');
    if(p[0]==='examinations'||p[0]==='classwork'){
      const permission=p[0]==='examinations'?'teacher_academics':'teacher_classwork';
      if(parent.data.staffId!==user.staffId||parent.data.active!==true||user.permissions?.[permission]===false)fail(403,'Not your assigned assessment.');
      const a=await db.get('teacher_assignments/'+parent.data.assignmentId),klass=await db.get('classes/'+parent.data.classId);
      if(a?.data.active!==true||a.data.staffId!==user.staffId||a.data.classId!==parent.data.classId||a.data.subject!==parent.data.subject||klass?.data.active!==true)fail(403,'Teaching assignment changed.');
    }else{
      const link=await db.get('attendance_teacher_links/'+user.staffId);
      const assignment=await db.get('attendance_class_assignments/'+parent.data.classId);
      if(link?.data.active!==true||link.data.classId!==parent.data.classId||assignment?.data.active!==true||assignment.data.staffId!==user.staffId||user.permissions?.teacher_attendance===false)fail(403,'Not your attendance class.');
    }
    return db.list(path,{cursor:String(b.cursor||'').slice(0,5000)});
  }
  if(['developmentResetPreview','developmentResetCommit'].includes(b.action))fail(403,'Bulk reset is unavailable.');
  if(b.action==='submit')return submit(db,uid,b);
  if(b.action==='decide')return decide(db,uid,b);
  if(b.action==='requests')return correctionRequests(db,uid,user);
  fail(404,'Unknown administration action.');
}
// The inbox uses the same reviewer policy as approval. A bounded full
// pending query avoids the old unordered 100-row cap hiding new requests.
// Historical lists retain the existing bounded query behaviour.
export async function correctionRequests(db,uid,user){
  active(uid,user);
  const mine=await db.queryAll('school_change_requests','requester',uid,undefined,2000);
  const canReview=uid===OWNER||user.role==='principal';
  const pending=canReview?await db.queryAll('school_change_requests','status','pending',undefined,2000):[];
  const incoming=pending.filter(row=>{
    if(row.data.requester===uid)return false;
    try{reviewer(uid,user,row.data);return true;}catch(e){if(e instanceof Denied)return false;throw e;}
  });
  const reviewed=canReview?await db.query('school_change_requests','reviewedBy',uid):[];
  const sort=(a,b)=>String(b.data.createdAt).localeCompare(String(a.data.createdAt))||a.path.localeCompare(b.path);
  return {mine:mine.sort(sort),incoming:incoming.sort(sort),reviewed:reviewed.sort(sort),limit:2000};
}
export default {async fetch(request,env,ctx){
  try{
    if(new URL(request.url).pathname==='/drive/oauth/callback'){
      return new Response('Google Drive backup is disabled.',{status:410,headers:{'Cache-Control':'no-store','Referrer-Policy':'no-referrer'}});
    }
    return Response.json(await handle(request,env,ctx),{headers:{'Cache-Control':'no-store','X-Content-Type-Options':'nosniff'}});}
  catch(e){return Response.json({error:e instanceof Denied?e.message:'Administration service unavailable.'},{status:e instanceof Denied?e.status:503,headers:{'Cache-Control':'no-store'}});}
}};
