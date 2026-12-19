import {fail} from './policy.js';

const config={
  classes:{category:'Classes',limit:1000,fields:['name','section','active']},
  students:{category:'Students',limit:1000,fields:['admissionNo','fullName','classId','rollNo','status','active','enrollmentStatus']},
  staff:{category:'Staff',limit:500,fields:['staffNo','fullName','roleType','designation','active']},
};
const byteLength=value=>new TextEncoder().encode(value).length;
const validId=id=>typeof id==='string'&&id.length>0&&id!=='.'&&id!=='..'&&!id.includes('/')&&byteLength(id)<=1500;
const reject=()=>fail(409,'Directory synchronization needs reconciliation. No records were changed.');
const same=(a,b)=>JSON.stringify(a)===JSON.stringify(b);
function project(root,id,data){
  if(data===null)return null;
  if(!validId(id)||!data||typeof data!=='object')reject();
  const row={id};
  for(const key of config[root].fields){
    const value=data[key];
    if(typeof value==='string'||typeof value==='boolean'||typeof value==='number'&&Number.isFinite(value)){
      if(typeof value==='string'&&byteLength(value)>8192)reject();
      row[key]=value;
    }
  }
  return row;
}
function bucket(id){
  let n=0;
  for(let i=0;i<id.length;i++)n=(n*31+id.charCodeAt(i))%16;
  return n;
}
function validHead(root,h){
  return h.schemaVersion===1&&h.category===config[root].category&&validId(h.generation)&&
    Number.isSafeInteger(h.revision)&&Number.isSafeInteger(h.floor)&&h.floor>=0&&h.revision>=h.floor&&
    Number.isSafeInteger(h.rowCount)&&h.rowCount>=0&&h.rowCount<=config[root].limit;
}
function directoryRoot(path){
  const parts=path.split('/');
  return parts.length===2&&Object.hasOwn(config,parts[0])?parts[0]:null;
}
// Caller already authorized the business change and read the source in tx.
// Return writes for the SAME commit as source + existing domain projections.
// Never create or enable a feed from this path.
export async function directoryMutationWrites(db,tx,path,before,after){
  const root=directoryRoot(path);
  if(!root)return [];
  const id=path.split('/')[1];
  const old=project(root,id,before),next=project(root,id,after);
  if(same(old,next))return [];
  const headPath='school_sync_feeds/'+root;
  const head=await db.get(headPath,tx);
  if(!head)return [];
  const h=head.data;
  if(!validHead(root,h))reject();
  if(h.enabled===false&&h.mode==='staging_snapshot'){
    return h.dirty===true?[]:[db.write(headPath,{dirty:true},head.version,['dirty'])];
  }
  if(h.enabled!==true||h.mode!=='atomic_v1'||h.dirty===true||h.rebuildRequired===true)reject();
  const index=bucket(id),shardPath=headPath+'/snapshot/'+index;
  const shard=await db.get(shardPath,tx),s=shard?.data;
  if(!s||s.generation!==h.generation||s.index!==index||!Array.isArray(s.rows)||s.rows.length>config[root].limit)reject();
  const rows=new Map();
  for(const row of s.rows){
    if(!validId(row?.id)||bucket(row.id)!==index||rows.has(row.id))reject();
    const clean=project(root,row.id,row);
    // REST map ordering is not guaranteed; compare normalized fields and keys.
    if(Object.keys(clean).length!==Object.keys(row).length||!Object.keys(clean).every(k=>clean[k]===row[k]))reject();
    rows.set(row.id,clean);
  }
  if(!same(rows.get(id)??null,old))reject();
  if(next===null)rows.delete(id);else rows.set(id,next);
  const revision=h.revision+1,rowCount=h.rowCount+(old===null?1:0)-(next===null?1:0);
  if(!Number.isSafeInteger(revision)||rowCount<0||rowCount>config[root].limit)reject();
  const sorted=[...rows.values()].sort((a,b)=>a.id<b.id?-1:a.id>b.id?1:0);
  if(byteLength(JSON.stringify(sorted))>350000)reject();
  const event={generation:h.generation,revision,recordId:id,operation:next===null?'delete':'upsert'};
  if(next!==null){const {id:unused,...row}=next;event.row=row;}
  return [
    db.write(shardPath,{generation:h.generation,index,rows:sorted},shard.version),
    db.write(headPath+'/changes/'+String(revision).padStart(16,'0'),event),
    db.write(headPath,{revision,rowCount},head.version,['revision','rowCount']),
  ];
}
// A destructive reset can delete several records from the same shard.
// Invalidate rather than emit an incomplete sequence or leave an active
// snapshot describing deleted records. Reconciliation is mandatory.
export async function directoryResetWrites(db,tx,paths){
  const writes=[];
  for(const root of new Set(paths.map(directoryRoot).filter(Boolean))){
    const path='school_sync_feeds/'+root,head=await db.get(path,tx);
    if(head)writes.push(db.write(path,{enabled:false,dirty:true,mode:'staging_snapshot'},head.version,['enabled','dirty','mode']));
  }
  return writes;
}
