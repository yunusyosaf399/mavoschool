import {fail,safeId} from './policy.js';
import {reviewAllowed} from './leave.js';

// Never grant client reads of private user documents. Only return the
// current name and role of actual recorders on verified finance entries.
export async function cashbookRecorders(db,uid,b){
  const u=(await db.get('users/'+uid))?.data;
  if(!reviewAllowed(uid,u))fail(403,'Cashbook access required.');
  if(!Array.isArray(b.entryIds)||b.entryIds.length<1||b.entryIds.length>100||!b.entryIds.every(safeId))fail(400,'Choose 1–100 transaction references.');
  const entries=await db.batchGet([...new Set(b.entryIds)].map(id=>'finance_ledger/'+id));
  const ids=[...new Set([...entries.values()].map(r=>r.data.createdBy).filter(safeId))];
  const accounts=await db.batchGet(ids.map(id=>'users/'+id));
  return {rows:ids.map(id=>{
    const d=accounts.get('users/'+id)?.data;
    return {uid:id,name:typeof d?.displayName==='string'?d.displayName.slice(0,200):'',role:typeof d?.role==='string'?d.role.slice(0,80):''};
  })};
}
