import { readFile } from 'node:fs/promises';
import { pathToFileURL } from 'node:url';

const project='suffah-high-school';
const projectPath='projects/'+project;
const releaseName=projectPath+'/releases/cloud.firestore';
const api='https://firebaserules.googleapis.com/v1/';
const sameSource=(data,source)=>Array.isArray(data?.source?.files)&&data.source.files.length===1&&
  data.source.files[0].name==='firestore.rules'&&data.source.files[0].content===source;
function validRuleset(name){
  return typeof name==='string'&&name.startsWith(projectPath+'/rulesets/')&&
    /^[A-Za-z0-9_-]+$/.test(name.slice((projectPath+'/rulesets/').length));
}

/// Update the existing default Firestore release rather than trying to create
/// another release with the same name. The source must have passed CI first.
/// No delete, no database writes, and no create-release fallback.
export async function publishTestedRules(request,source){
  if(typeof source!=='string'||!source.trim()||Buffer.byteLength(source,'utf8')>=256*1024)
    throw Error('Invalid rules source or source exceeds the Firebase size limit.');
  const call=async(method,path,data)=>{
    const result=await request({method,url:api+path,...(data===undefined?{}:{data}),timeout:60000});
    return result.data;
  };
  const existing=await call('GET',releaseName);
  if(!validRuleset(existing?.rulesetName))throw Error('Existing default Firestore release does not reference a recognized project ruleset.');
  const previous=await call('GET',existing.rulesetName);
  if(sameSource(previous,source))return {ruleset:existing.rulesetName,changed:false};
  const created=await call('POST',projectPath+'/rulesets',{source:{files:[{name:'firestore.rules',content:source}]}});
  if(!validRuleset(created?.name))throw Error('Firebase did not return a valid new ruleset.');
  const compiled=await call('GET',created.name);
  if(!sameSource(compiled,source))throw Error('Uploaded ruleset does not match the tested source; release unchanged.');
  const before=await call('GET',releaseName);
  if(before.rulesetName!==existing.rulesetName)throw Error('Another deployment changed the release; rerun validation.');
  const updated=await call('PATCH',releaseName,{release:{name:releaseName,rulesetName:created.name},updateMask:'rulesetName'});
  if(updated?.rulesetName!==created.name)throw Error('Firebase did not confirm the intended ruleset.');
  const published=await call('GET',releaseName);
  if(published?.rulesetName!==created.name)throw Error('Published release verification failed.');
  return {ruleset:created.name,changed:true};
}

if(process.argv[1]&&pathToFileURL(process.argv[1]).href===import.meta.url){
  try{
    const {GoogleAuth}=await import('google-auth-library');
    const auth=new GoogleAuth({scopes:['https://www.googleapis.com/auth/cloud-platform']});
    const client=await auth.getClient();
    const source=await readFile(new URL('../../firestore.rules',import.meta.url),'utf8');
    const result=await publishTestedRules(options=>client.request(options),source);
    console.log(result.changed?'Verified updated Firestore release:':'Verified existing Firestore release:',result.ruleset);
  }catch(error){
    // Avoid logging request headers, credentials, or full HTTP error objects.
    const status=error?.response?.status;
    const message=error?.response?.data?.error?.message??error?.message??'Unknown error';
    console.error('Firestore publication failed'+(status?' (HTTP '+status+')':'')+': '+String(message).slice(0,600));
    process.exitCode=1;
  }
}
