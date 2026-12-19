import {OWNER,fail} from './policy.js';

export const notificationGroups=Object.freeze(['message_alerts','notices','academic_notices']);
export function notificationPath(group,path){
  if(typeof path!=='string')return false;
  const p=path.split('/');
  if(!p.every(x=>x.length>0&&x!=='.'&&x!=='..'))return false;
  return group==='message_alerts'?p.length===2&&p[0]===group:
    group==='notices'?p.length===4&&p[0]==='automation_inboxes'&&p[2]===group:
    group==='academic_notices'?p.length===4&&p[0]==='academic_inboxes'&&p[2]===group:false;
}
export function notificationPageSpec(group,cursor,prefix){
  if(!notificationGroups.includes(group)||typeof cursor!=='string'||cursor.length>4000)fail(400,'Invalid notification page.');
  if(cursor&&cursor.split('/').at(-2)!==group)fail(400,'Invalid notification cursor.');
  return {from:[{collectionId:group,allDescendants:group!=='message_alerts'}],
    select:{fields:[{fieldPath:'createdAt'}]},orderBy:[{field:{fieldPath:'__name__'},direction:'ASCENDING'}],limit:100,
    ...(cursor?{startAt:{values:[{referenceValue:prefix+cursor}],before:false}}:{})};
}
export function deletableNotices(rows,group,cutoff){
  return rows.filter(row=>notificationPath(group,row.path)&&typeof row.version==='string'&&row.version.length>0
    && Number.isFinite(Date.parse(row.data.createdAt))&&Date.parse(row.data.createdAt)<=cutoff);
}
export function metricPoint(series){
  let latest=null;
  for(const s of series||[])for(const point of s.points||[]){
    const bytes=Number(point.value?.int64Value),at=point.interval?.endTime;
    if(!Number.isSafeInteger(bytes)||bytes<0||!Number.isFinite(Date.parse(at)))continue;
    if(!latest||Date.parse(at)>Date.parse(latest.measuredAt))latest={bytes,measuredAt:at};
  }
  return latest;
}
async function metric(env,auth,name){
  const end=new Date(),start=new Date(end.getTime()-7*86400000);
  const params=new URLSearchParams({
    filter:'metric.type = "firestore.googleapis.com/storage/'+name+'" AND resource.type = "firestore.googleapis.com/Database" AND resource.labels.project_id = "'+env.FIREBASE_PROJECT_ID+'" AND resource.labels.database_id = "(default)"',
    'interval.startTime':start.toISOString(),'interval.endTime':end.toISOString(),view:'FULL',pageSize:'1000',
  });
  try{
    const res=await fetch('https://monitoring.googleapis.com/v3/projects/'+encodeURIComponent(env.FIREBASE_PROJECT_ID)+'/timeSeries?'+params,{headers:{Authorization:'Bearer '+auth},redirect:'manual'});
    if(!res.ok)return {error:res.status===403?'Grant Monitoring Viewer to the administration service account.':'Cloud Monitoring returned HTTP '+res.status+'.'};
    const data=await res.json();
    return metricPoint(data.timeSeries)??{error:'No reported storage measurement yet.'};
  }catch(_){return {error:'Cloud Monitoring unavailable.'};}
}
export async function storageAction(db,uid,b,env,auth){
  if(uid!==OWNER)fail(403,'School owner only.');
  if(b.action==='storageMetrics'){
    const credential=await auth();
    const [firestore,backups,pitr]=await Promise.all(['data_and_index_storage_bytes','backups_storage_bytes','pitr_storage_bytes'].map(n=>metric(env,credential,n)));
    return {firestore,backups,pitr,database:'(default)',project:env.FIREBASE_PROJECT_ID};
  }
  if(b.action==='storageBucketPage'){
    const cursor=b.cursor??'';
    if(typeof cursor!=='string'||cursor.length>10000)fail(400,'Invalid bucket cursor.');
    const page=await env.STUDENT_FILES.list({limit:1000,...(cursor?{cursor}:{})});
    if(page.truncated&&(!page.cursor||page.cursor===cursor))fail(503,'Incomplete bucket listing.');
    return {bytes:page.objects.reduce((sum,o)=>sum+o.size,0),objects:page.objects.length,cursor:page.truncated?page.cursor:'',bucket:'suffah-school-files'};
  }
  if(b.action==='notificationCleanupStart'){
    if(b.confirm!=='DELETE NOTIFICATIONS')fail(400,'Explicit confirmation required.');
    return {cutoff:new Date().toISOString(),groups:notificationGroups};
  }
  if(b.action==='notificationCleanupPage'){
    if(b.confirm!=='DELETE NOTIFICATIONS')fail(400,'Explicit confirmation required.');
    const cutoff=Date.parse(b.cutoff);
    if(typeof b.cutoff!=='string'||!Number.isFinite(cutoff)||cutoff>Date.now())fail(400,'Invalid cleanup cutoff.');
    const group=b.group,cursor=b.cursor??'';
    notificationPageSpec(group,cursor,'');
    const rows=await db.notificationPage(group,cursor);
    const selected=deletableNotices(rows,group,cutoff);
    await db.deleteNotifications(selected);
    return {deleted:selected.length,scanned:rows.length,skipped:rows.length-selected.length,cursor:rows.length===100?rows.at(-1).path:''};
  }
  fail(404,'Unknown storage action.');
}
