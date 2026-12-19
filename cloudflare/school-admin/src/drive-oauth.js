import {OWNER,active,fail} from './policy.js';
const PRIVATE='production_backup_private/drive',PENDING='production_backup_private/oauth',STATUS='production_backup_status/current';
const SCOPE='https://www.googleapis.com/auth/drive.file';
const AAD=new TextEncoder().encode('suffah-drive-refresh-v1');
const enc=new TextEncoder();
const b64=b=>btoa(String.fromCharCode(...new Uint8Array(b))).replace(/=/g,'').replace(/\+/g,'-').replace(/\//g,'_');
const random=()=>b64(crypto.getRandomValues(new Uint8Array(32)));
const digest=async s=>b64(await crypto.subtle.digest('SHA-256',enc.encode(s)));
const live=d=>d?.state==='running'&&Date.parse(d.leaseUntil)>Date.now();
const configuredValue=v=>typeof v==='string'&&v.trim()!==''&&v.trim()!=='disabled';
export function oauthConfigurationIssues(env){
 const issues=[];
 const id=env.DRIVE_OAUTH_CLIENT_ID,secret=env.DRIVE_OAUTH_CLIENT_SECRET,redirect=env.DRIVE_OAUTH_REDIRECT_URI,key=env.DRIVE_TOKEN_KEY;
 if(!configuredValue(id))issues.push('DRIVE_OAUTH_CLIENT_ID is missing.');
 else if(!/^[A-Za-z0-9_-]+\.apps\.googleusercontent\.com$/.test(id.trim()))issues.push('DRIVE_OAUTH_CLIENT_ID must be the Google Web application client ID.');
 if(!configuredValue(secret))issues.push('DRIVE_OAUTH_CLIENT_SECRET is missing.');
 if(!configuredValue(redirect))issues.push('DRIVE_OAUTH_REDIRECT_URI is missing.');
 else {try{
  const uri=new URL(redirect.trim());
  if(uri.protocol!=='https:'||uri.pathname!=='/drive/oauth/callback'||uri.search||uri.hash||uri.username||uri.password)throw Error();
 }catch(_){issues.push('DRIVE_OAUTH_REDIRECT_URI must be the exact HTTPS Worker callback ending in /drive/oauth/callback.');}}
 if(!configuredValue(key))issues.push('DRIVE_TOKEN_KEY is missing.');
 else {try{if(atob(key.trim()).length!==32)throw Error();}catch(_){issues.push('DRIVE_TOKEN_KEY must be a Base64-encoded 32-byte key.');}}
 return issues;
}
export function oauthConfig(env){
 if(oauthConfigurationIssues(env).length)return null;
 return {id:env.DRIVE_OAUTH_CLIENT_ID.trim(),secret:env.DRIVE_OAUTH_CLIENT_SECRET.trim(),uri:new URL(env.DRIVE_OAUTH_REDIRECT_URI.trim()).href,key:Uint8Array.from(atob(env.DRIVE_TOKEN_KEY.trim()),c=>c.charCodeAt(0))};
}
async function owner(db,tx){const u=active(OWNER,(await db.get('users/'+OWNER,tx))?.data);if(u.role!=='owner')fail(403,'Owner only.');}
export async function sealRefreshToken(token,key){
 const iv=crypto.getRandomValues(new Uint8Array(12));
 const aes=await crypto.subtle.importKey('raw',key,'AES-GCM',false,['encrypt']);
 const cipher=await crypto.subtle.encrypt({name:'AES-GCM',iv,additionalData:AAD},aes,enc.encode(token));
 return {iv:b64(iv),cipher:b64(cipher)};
}
export async function driveConnectionStatus(db,env){
 const row=(await db.get(PRIVATE))?.data,pending=(await db.get(PENDING))?.data;
 return {oauthConfigured:!!oauthConfig(env),oauthIssues:oauthConfigurationIssues(env),driveConnected:row?.connected===true,
  driveFolderId:row?.connected===true?row.folderId:null,driveAccount:row?.connected===true?row.account:null,
  drivePending:pending?.phase==='pending'&&pending.expiresAt>Date.now()};
}
export async function startDriveConnection(db,env){
 const c=oauthConfig(env);if(!c)fail(503,'Google Drive OAuth configuration: '+oauthConfigurationIssues(env).join(' '));
 const state=random(),verifier=random(),stateHash=await digest(state),challenge=await digest(verifier);
 await db.transaction(async tx=>{
  await owner(db,tx);
  const old=await db.get(PENDING,tx),connection=await db.get(PRIVATE,tx),status=await db.get(STATUS,tx);
  if(connection?.data.connected===true)fail(409,'Disconnect the current Drive account before connecting another.');
  if(live(status?.data))fail(409,'A backup is running.');
  if(old?.data.phase==='exchanging'&&old.data.expiresAt>Date.now())fail(409,'Authorization is already completing. Try again shortly.');
  return {writes:[db.write(PENDING,{stateHash,verifier,phase:'pending',expiresAt:Date.now()+600000},old?.version)],result:null};
 },{retryAborted:true});
 const url=new URL('https://accounts.google.com/o/oauth2/v2/auth');
 url.search=new URLSearchParams({client_id:c.id,redirect_uri:c.uri,response_type:'code',scope:SCOPE,
  access_type:'offline',prompt:'consent select_account',state,code_challenge:challenge,code_challenge_method:'S256'}).toString();
 return {authorizationUrl:url.href};
}
export async function disconnectDrive(db){
 return db.transaction(async tx=>{
  await owner(db,tx);
  const row=await db.get(PRIVATE,tx),pending=await db.get(PENDING,tx),status=await db.get(STATUS,tx);
  if(live(status?.data))fail(409,'Wait until the current backup finishes.');
  const writes=[];
  if(row)writes.push(db.remove(PRIVATE,row.version));
  if(pending)writes.push(db.remove(PENDING,pending.version));
  return {writes,result:{driveConnected:false}};
 },{retryAborted:true});
}
// Only fixed diagnostic labels reach the browser or Worker logs. Never
// expose Google's raw response, callback URL, code, state, or credentials.
const messages={
 callback:'The callback address or request method is incorrect. Check the registered redirect URI.',
 state:'Authorization expired or was replaced by another attempt. Close old consent tabs and connect again.',
 consent:'Google permission was denied. Select your approved account and allow Drive access.',
 token_network:'The server could not reach the Google token endpoint. Try a new connection.',
 token_redirect:'Google returned an unexpected redirect. The server refused to forward credentials.',
 invalid_request:'Google rejected the token request format. Contact the administrator.',
 unauthorized_client:'Google rejected the client authorization type. Verify the Web application OAuth client.',
 token:'Google could not exchange the authorization code. Start a fresh connection.',
 invalid_client:'Google rejected the OAuth client credentials. Check that the deployed client secret belongs to the registered client ID.',
 invalid_grant:'The authorization code expired or was already used. Start a new connection.',
 offline:'Google did not grant offline access. Remove the old app authorization from your Google account and reconnect.',
 scope:'Google did not grant the required Drive file permission. Approve the requested permission.',
 api_disabled:'Google Drive API is not enabled for the OAuth client project. Enable Google Drive API in Google Cloud, then reconnect.',
 drive_forbidden:'Google denied Drive access. Check the selected account permissions and organization policies.',
 drive_identity:'Google Drive could not return account information. Try again.',
 folder:'Google Drive could not create the backup folder. Check account access and storage quota.',
 encryption:'The server could not protect the authorization credential. Contact the administrator.',
 save:'Google authorization succeeded, but the server could not save the connection. Contact the administrator.',
 database:'The server could not validate the connection request. Try again.',
};
const page=(ok,reason='state')=>new Response('<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>Suffah School backup</title><body><h1>'+(ok?'Google Drive connected':'Google Drive not connected')+'</h1><p>'+(ok?'Return to the school app and refresh Backup &amp; Export.':(messages[reason]||messages.database)+'</p><p>Diagnostic: '+(Object.hasOwn(messages,reason)?reason:'database')+'</p><p>Return to the school app and start a new connection.')+'</p></body></html>',{status:ok?200:400,headers:{'Content-Type':'text/html; charset=utf-8','Cache-Control':'no-store','Referrer-Policy':'no-referrer','Content-Security-Policy':"default-src 'none'; frame-ancestors 'none'; base-uri 'none'",'X-Content-Type-Options':'nosniff'}});
async function googleFailure(response,stage){
 const data=await response.json().catch(()=>null);
 if(stage==='token'){
  if(response.status>=300&&response.status<400)return 'token_redirect';
  return ['invalid_client','invalid_grant','invalid_request','unauthorized_client'].includes(data?.error)?data.error:stage;
 }
 const reasons=[...(Array.isArray(data?.error?.errors)?data.error.errors:[]),...(Array.isArray(data?.error?.details)?data.error.details:[])].map(e=>e?.reason);
 if(reasons.some(r=>['accessNotConfigured','SERVICE_DISABLED','API_DISABLED'].includes(r)))return 'api_disabled';
 if(response.status===403)return 'drive_forbidden';
 return stage;
}
export async function driveCallback(request,env,db,fetcher=fetch){
 const c=oauthConfig(env),url=new URL(request.url);
 if(!c||url.origin+url.pathname!==c.uri||request.method!=='GET')return page(false,'callback');
 const state=url.searchParams.get('state'),code=url.searchParams.get('code');
 if(!state||!/^[A-Za-z0-9_-]{43}$/.test(state))return page(false);
 const stateHash=await digest(state);
 let pending,stage='database';
 try{
  pending=await db.transaction(async tx=>{
   await owner(db,tx);
   const old=await db.get(PENDING,tx),connection=await db.get(PRIVATE,tx),status=await db.get(STATUS,tx);
   stage='state';
   if(!old||old.data.phase!=='pending'||old.data.stateHash!==stateHash||old.data.expiresAt<=Date.now()||connection?.data.connected===true||live(status?.data))fail(409,'Authorization expired.');
   stage='database';
   return {writes:[db.write(PENDING,{phase:'exchanging'},old.version,['phase'])],result:old.data};
  },{retryAborted:true});
  stage='consent';
  if(url.searchParams.has('error')||!code||code.length>4096)throw Error('Authorization denied');
  // Older Workers reject redirect:'error' before sending the request.
  // manual plus a non-2xx rejection preserves the no-redirect security policy.
  stage='token_network';
  const res=await fetcher('https://oauth2.googleapis.com/token',{method:'POST',redirect:'manual',signal:AbortSignal.timeout(15000),headers:{'Content-Type':'application/x-www-form-urlencoded','Accept':'application/json'},body:new URLSearchParams({client_id:c.id,client_secret:c.secret,code,code_verifier:pending.verifier,redirect_uri:c.uri,grant_type:'authorization_code'}).toString()});
  stage='token';
  if(!res.ok){stage=await googleFailure(res,'token');throw Error('Token exchange failed');}
  const t=await res.json();
  if(typeof t.refresh_token!=='string'||!t.refresh_token||typeof t.access_token!=='string'||!t.access_token){stage='offline';throw Error('Offline access not granted');}
  if(!(t.scope||'').split(/\s+/).includes(SCOPE)){stage='scope';throw Error('Drive permission missing');}
  const headers={Authorization:'Bearer '+t.access_token,'Content-Type':'application/json'};
  stage='drive_identity';
  const accountResponse=await fetcher('https://www.googleapis.com/drive/v3/about?fields=user(emailAddress,displayName)',{headers,redirect:'manual',signal:AbortSignal.timeout(15000)});
  if(!accountResponse.ok){stage=await googleFailure(accountResponse,'drive_identity');throw Error('Drive identity unavailable');}
  const identity=(await accountResponse.json()).user;
  // The email is display metadata only, never an authorization decision.
  // A missing email must not reject otherwise valid Drive access.
  const account=typeof identity?.emailAddress==='string'&&identity.emailAddress.length>0&&identity.emailAddress.length<=320?identity.emailAddress:'Authorized Google Drive account';
  stage='folder';
  const folderResponse=await fetcher('https://www.googleapis.com/drive/v3/files?fields=id',{method:'POST',headers,redirect:'manual',signal:AbortSignal.timeout(15000),body:JSON.stringify({name:'Suffah School Backups',mimeType:'application/vnd.google-apps.folder'})});
  if(!folderResponse.ok){stage=await googleFailure(folderResponse,'folder');throw Error('Drive folder creation failed');}
  const folderId=(await folderResponse.json()).id;
  if(!/^[A-Za-z0-9_-]{10,200}$/.test(folderId||''))throw Error('Invalid folder ID');
  stage='encryption';
  const sealed=await sealRefreshToken(t.refresh_token,c.key);
  stage='save';
  await db.transaction(async tx=>{
   await owner(db,tx);
   const old=await db.get(PENDING,tx),connection=await db.get(PRIVATE,tx),status=await db.get(STATUS,tx);
   if(old?.data.phase!=='exchanging'||old.data.stateHash!==stateHash||old.data.expiresAt<=Date.now()||connection?.data.connected===true||live(status?.data))fail(409,'Connection changed.');
   return {writes:[db.write(PRIVATE,{connected:true,folderId,account,clientId:c.id,...sealed},connection?.version,undefined,['connectedAt']),db.remove(PENDING,old.version)],result:null};
  },{retryAborted:true});
  return page(true);
 }catch(_){
  if(pending)try{await db.transaction(async tx=>{
   const old=await db.get(PENDING,tx);
   return {writes:old?.data.stateHash===stateHash?[db.remove(PENDING,old.version)]:[],result:null};
  });}catch(_){}
  console.warn('Google Drive connection failed: '+stage);
  return page(false,stage);
 }
}
