// Cloudflare triggers a fixed private Cloud Run job, never handles school
// records, Google Drive tokens, or the recovery private key.
const PROJECT='suffah-high-school';
const enc=new TextEncoder();
const b64=bytes=>btoa(String.fromCharCode(...new Uint8Array(bytes))).replace(/=/g,'').replace(/\+/g,'-').replace(/\//g,'_');
export const backupCron='30 21 * * *'; // 02:30 PKT
export function backupConfig(env){
 if(env.BACKUP_ENABLED!=='true')return null;
 if(!/^[a-z]+(?:-[a-z0-9]+)+$/.test(env.BACKUP_RUN_REGION||''))return null;
 let a;
 try{a=JSON.parse(env.BACKUP_TRIGGER_SERVICE_ACCOUNT||'{}');}catch(_){return null;}
 if(a?.project_id!==PROJECT||!a.client_email?.endsWith('@'+PROJECT+'.iam.gserviceaccount.com')||!a.private_key)return null;
 return {a,region:env.BACKUP_RUN_REGION};
}
async function accessToken(a,fetcher){
 const now=Math.floor(Date.now()/1000),aud='https://oauth2.googleapis.com/token';
 const payload=b64(enc.encode(JSON.stringify({alg:'RS256',typ:'JWT'})))+'.'+b64(enc.encode(JSON.stringify({iss:a.client_email,scope:'https://www.googleapis.com/auth/cloud-platform',aud,iat:now,exp:now+300})));
 const pem=a.private_key.replace(/-----[^-]+-----/g,'').replace(/\s/g,'');
 const key=await crypto.subtle.importKey('pkcs8',Uint8Array.from(atob(pem),c=>c.charCodeAt(0)),{name:'RSASSA-PKCS1-v1_5',hash:'SHA-256'},false,['sign']);
 const assertion=payload+'.'+b64(await crypto.subtle.sign('RSASSA-PKCS1-v1_5',key,enc.encode(payload)));
 const response=await fetcher(aud,{method:'POST',redirect:'manual',signal:AbortSignal.timeout(15000),headers:{'Content-Type':'application/x-www-form-urlencoded','Accept':'application/json'},body:new URLSearchParams({grant_type:'urn:ietf:params:oauth:grant-type:jwt-bearer',assertion}).toString()});
 if(!response.ok)throw Error('Backup trigger authorization failed');
 const data=await response.json();
 if(typeof data.access_token!=='string')throw Error('Backup trigger authorization unavailable');
 return data.access_token;
}
export async function triggerBackup(env,fetcher=fetch,token=accessToken){
 const c=backupConfig(env);
 if(!c)return {configured:false,accepted:false};
 const auth=await token(c.a,fetcher);
 // No client-controlled target, overrides or arbitrary URL.
 const url='https://run.googleapis.com/v2/projects/'+PROJECT+'/locations/'+c.region+'/jobs/suffah-drive-backup:run';
 const result=await fetcher(url,{method:'POST',redirect:'manual',signal:AbortSignal.timeout(20000),headers:{Authorization:'Bearer '+auth,'Content-Type':'application/json'},body:'{}'});
 if(!result.ok)throw Error('Cloud Run backup trigger rejected ('+result.status+')');
 const operation=await result.json();
 if(typeof operation.name!=='string')throw Error('Cloud Run did not return an operation');
 return {configured:true,accepted:true};
}

// A scheduled event can be tested without reading school data or contacting
// Google. Never report a skipped or accepted trigger as a completed backup.
export async function runScheduledBackup(env,scheduledTime,{trigger=triggerBackup,log=console.log}={}){
 const scheduledAt=new Date(scheduledTime).toISOString();
 try{
  const result=await trigger(env);
  const state=!result.configured?'skipped_not_configured':result.accepted?'trigger_accepted':'trigger_not_accepted';
  log(JSON.stringify({event:'school_backup_schedule',scheduledAt,state}));
  if(result.configured&&!result.accepted)throw Error('Backup trigger not accepted');
  return {state,scheduledAt};
 }catch(_){
  log(JSON.stringify({event:'school_backup_schedule',scheduledAt,state:'trigger_failed'}));
  throw Error('Scheduled backup trigger failed');
 }
}
