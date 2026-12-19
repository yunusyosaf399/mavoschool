import test from 'node:test';
import assert from 'node:assert/strict';
import {OWNER} from '../src/policy.js';
import {oauthConfig,oauthConfigurationIssues,startDriveConnection,driveCallback,driveConnectionStatus,disconnectDrive} from '../src/drive-oauth.js';
const env={DRIVE_OAUTH_CLIENT_ID:'fixture.apps.googleusercontent.com',DRIVE_OAUTH_CLIENT_SECRET:'fixture-secret',DRIVE_OAUTH_REDIRECT_URI:'https://example.invalid/drive/oauth/callback',DRIVE_TOKEN_KEY:btoa('k'.repeat(32))};
function fixture(){
 const docs=new Map();let v=0;
 function put(path,data){docs.set(path,{path,data,version:'v'+(++v)});}
 put('users/'+OWNER,{role:'owner',active:true});
 const db={get:async p=>docs.get(p),write:(path,data,version,mask)=>({path,data,version,mask}),remove:(path,version)=>({path,version,remove:true}),transaction:async fn=>{
  const {writes,result}=await fn('tx');
  for(const w of writes){assert.equal(docs.get(w.path)?.version,w.version);}
  for(const w of writes){if(w.remove)docs.delete(w.path);else put(w.path,{...(w.mask?docs.get(w.path).data:{}),...w.data});}
  return result;
 }};
 return {db,docs,put};
}
test('OAuth configured only with fixed HTTPS callback and 32-byte key',()=>{
 assert.equal(oauthConfig({}),null);assert.equal(oauthConfig({...env,DRIVE_TOKEN_KEY:'bad'}),null);
 assert.equal(oauthConfig({...env,DRIVE_OAUTH_REDIRECT_URI:'http://example.invalid/drive/oauth/callback'}),null);
 assert.ok(oauthConfig(env));
});
test('owner browser flow is one-use, scoped, encrypted and never exposes refresh token',async()=>{
 const f=fixture(),start=await startDriveConnection(f.db,env),url=new URL(start.authorizationUrl);
 assert.equal(url.host,'accounts.google.com');
 assert.equal(url.searchParams.get('access_type'),'offline');
 assert.equal(url.searchParams.get('scope'),'https://www.googleapis.com/auth/drive.file');
 assert.equal(url.searchParams.get('code_challenge_method'),'S256');
 const state=url.searchParams.get('state');
 assert.ok(!JSON.stringify([...f.docs.values()]).includes(state));
 let calls=0;
 const fetcher=async(u,o)=>{
  calls++;
  assert.equal(o.redirect,'manual');
  if(u==='https://oauth2.googleapis.com/token'){
   assert.equal(o.headers['Content-Type'],'application/x-www-form-urlencoded');
   const body=new URLSearchParams(o.body);
   assert.ok(body.get('code_verifier'));assert.equal(body.get('code'),'fixture-code');assert.equal(body.get('grant_type'),'authorization_code');
   return Response.json({refresh_token:'fixture-refresh',access_token:'fixture-access',scope:'https://www.googleapis.com/auth/drive.file'});
  }
  if(u.includes('/about?'))return Response.json({user:{emailAddress:'backup@example.invalid'}});
  assert.ok(u.includes('/files?'));assert.equal(JSON.parse(o.body).name,'Suffah School Backups');return Response.json({id:'fixtureFolder123'});
 };
 const callback=s=>new Request(env.DRIVE_OAUTH_REDIRECT_URI+'?'+new URLSearchParams({state:s,code:'fixture-code'}));
 assert.equal((await driveCallback(callback('a'.repeat(43)),env,f.db,fetcher)).status,400);
 assert.equal(calls,0);
 assert.equal((await driveCallback(callback(state),env,f.db,fetcher)).status,200);
 assert.equal(calls,3);
 assert.equal((await driveCallback(callback(state),env,f.db,fetcher)).status,400);
 assert.equal(calls,3);
 const privateRow=f.docs.get('production_backup_private/drive').data;
 assert.ok(privateRow.cipher);assert.ok(!JSON.stringify(privateRow).includes('fixture-refresh'));
 const status=await driveConnectionStatus(f.db,env);assert.equal(status.driveConnected,true);assert.equal(status.driveAccount,'backup@example.invalid');
 assert.ok(!('cipher' in status));assert.ok(!('iv' in status));
 await assert.rejects(startDriveConnection(f.db,env),e=>e.status===409);
 await disconnectDrive(f.db);assert.equal((await driveConnectionStatus(f.db,env)).driveConnected,false);
});
test('expired/denied consent and active backup cannot change connection',async()=>{
 const f=fixture(),start=await startDriveConnection(f.db,env),state=new URL(start.authorizationUrl).searchParams.get('state');
 f.put('production_backup_status/current',{state:'running',leaseUntil:new Date(Date.now()+60000).toISOString()});
 await assert.rejects(disconnectDrive(f.db),e=>e.status===409);
 const cb=new Request(env.DRIVE_OAUTH_REDIRECT_URI+'?'+new URLSearchParams({state,error:'access_denied'}));
 assert.equal((await driveCallback(cb,env,f.db,()=>{throw Error('Must not call Google');})).status,400);
 f.put('production_backup_status/current',{state:'verified'});
 assert.equal((await driveCallback(cb,env,f.db,()=>{throw Error('Must not call Google');})).status,400);
 assert.equal((await driveConnectionStatus(f.db,env)).driveConnected,false);
});

test('OAuth diagnostics reject deployment placeholders and never echo credentials',()=>{
 assert.equal(oauthConfigurationIssues(env).length,0);
 for(const name of ['DRIVE_OAUTH_CLIENT_ID','DRIVE_OAUTH_CLIENT_SECRET','DRIVE_OAUTH_REDIRECT_URI','DRIVE_TOKEN_KEY']){
  const broken={...env,[name]:'disabled'};
  assert.equal(oauthConfig(broken),null);
  assert.deepEqual(oauthConfigurationIssues(broken),[name+' is missing.']);
 }
 const invalid={...env,DRIVE_TOKEN_KEY:'confidential-invalid-key'};
 assert.equal(oauthConfig(invalid),null);
 assert.ok(!JSON.stringify(oauthConfigurationIssues(invalid)).includes(invalid.DRIVE_TOKEN_KEY));
 assert.ok(oauthConfig({...env,DRIVE_TOKEN_KEY:env.DRIVE_TOKEN_KEY+'\n'}));
});

test('callback safely distinguishes invalid client and disabled Drive API',async()=>{
 for(const reason of ['invalid_client','api_disabled','offline','scope']){
  const f=fixture(),start=await startDriveConnection(f.db,env),state=new URL(start.authorizationUrl).searchParams.get('state');
  const response=await driveCallback(new Request(env.DRIVE_OAUTH_REDIRECT_URI+'?'+new URLSearchParams({state,code:'sensitive-code'})),env,f.db,async(u)=>{
   if(u.includes('/token')){
    if(reason==='invalid_client')return Response.json({error:'invalid_client',error_description:'sensitive-value'},{status:401});
    return Response.json({refresh_token:reason==='offline'?undefined:'sensitive-refresh',access_token:'sensitive-access',scope:reason==='scope'?'other':'https://www.googleapis.com/auth/drive.file'});
   }
   assert.ok(u.includes('/about?'));
   return Response.json({error:{details:[{reason:'SERVICE_DISABLED'}],message:'sensitive-value'}},{status:403});
  });
  assert.equal(response.status,400);
  const html=await response.text();
  assert.ok(html.includes('Diagnostic: '+reason));
  assert.ok(!html.includes('sensitive-'));assert.ok(!html.includes(state));
  assert.equal((await driveConnectionStatus(f.db,env)).driveConnected,false);
  assert.equal(f.docs.has('production_backup_private/oauth'),false);
 }
});
test('valid Drive access does not depend on optional account email metadata',async()=>{
 const f=fixture(),start=await startDriveConnection(f.db,env),state=new URL(start.authorizationUrl).searchParams.get('state');
 const response=await driveCallback(new Request(env.DRIVE_OAUTH_REDIRECT_URI+'?'+new URLSearchParams({state,code:'fixture-code'})),env,f.db,async(u)=>{
  if(u.includes('/token'))return Response.json({refresh_token:'fixture-refresh',access_token:'fixture-access',scope:'https://www.googleapis.com/auth/drive.file'});
  if(u.includes('/about?'))return Response.json({user:{displayName:'Fixture'}});
  return Response.json({id:'fixtureFolder123'});
 });
 assert.equal(response.status,200);
 assert.equal((await driveConnectionStatus(f.db,env)).driveConnected,true);
});

test('token exchange never follows redirects and reports transport failure separately',async()=>{
 for(const reason of ['token_redirect','token_network','invalid_request','unauthorized_client']){
  const f=fixture(),start=await startDriveConnection(f.db,env),state=new URL(start.authorizationUrl).searchParams.get('state');
  let calls=0;
  const response=await driveCallback(new Request(env.DRIVE_OAUTH_REDIRECT_URI+'?'+new URLSearchParams({state,code:'fixture-code'})),env,f.db,async(u,o)=>{
   calls++;assert.equal(u,'https://oauth2.googleapis.com/token');assert.equal(o.redirect,'manual');
   if(reason==='token_network')throw new TypeError('fixture transport failure');
   if(reason==='token_redirect')return new Response(null,{status:302,headers:{Location:'https://example.invalid/'}});
   return Response.json({error:reason},{status:400});
  });
  assert.equal(calls,1);assert.equal(response.status,400);
  assert.ok((await response.text()).includes('Diagnostic: '+reason));
  assert.equal((await driveConnectionStatus(f.db,env)).driveConnected,false);
 }
});
