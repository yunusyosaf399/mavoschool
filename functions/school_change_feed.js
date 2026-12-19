'use strict';

const {randomUUID} = require('node:crypto');
const {isDeepStrictEqual} = require('node:util');

// A manual, trusted publisher. It reads a consistent source transaction,
// publishes only allowlisted projections, and never modifies source records.
// The feed remains DISABLED until all production mutation paths participate
// atomically; this reconciler alone is not a live change-data-capture system.
const SCHEMA = 1;
const SHARDS = 16;
const MAX_EVENTS = 200;
const MAX_SHARD_BYTES = 350000;
const MAX_TRANSACTION_BYTES = 5000000;
const CONFIG = Object.freeze({
  classes: {category: 'Classes', limit: 1000, fields: ['name','section','active']},
  students: {category: 'Students', limit: 1000, fields: ['admissionNo','fullName','classId','rollNo','status','active','enrollmentStatus']},
  staff: {category: 'Staff', limit: 500, fields: ['staffNo','fullName','roleType','designation','active']},
});
function config(collection) {
  if (!Object.hasOwn(CONFIG, collection)) throw Error('Unsupported directory');
  return CONFIG[collection];
}
function validId(id) {
  return typeof id === 'string' && id.length > 0 && id !== '.' &&
    id !== '..' && !id.includes('/') && Buffer.byteLength(id) <= 1500;
}
function project(collection, id, data) {
  if (!validId(id) || !data || typeof data !== 'object') throw Error('Invalid source record');
  const row = {id};
  for (const field of config(collection).fields) {
    const value = data[field];
    if (typeof value === 'string' || typeof value === 'boolean' ||
        (typeof value === 'number' && Number.isFinite(value))) {
      if (typeof value === 'string' && Buffer.byteLength(value) > 8192) {
        throw Error('Projected field exceeds safe size');
      }
      row[field] = value;
    }
  }
  return row;
}
function bucket(id) {
  let value = 0;
  for (let i=0; i<id.length; i++) value = (value * 31 + id.charCodeAt(i)) % SHARDS;
  return value;
}
function shardRows(rows) {
  const shards = Array.from({length: SHARDS}, () => []);
  for (const row of rows) shards[bucket(row.id)].push(row);
  for (const shard of shards) {
    shard.sort((a,b) => a.id < b.id ? -1 : a.id > b.id ? 1 : 0);
    if (Buffer.byteLength(JSON.stringify(shard)) > MAX_SHARD_BYTES) {
      throw Error('Directory shard exceeds safe size');
    }
  }
  return shards;
}
function indexed(collection, rows) {
  const result = new Map();
  for (const row of rows) {
    if (!row || !validId(row.id) || result.has(row.id) ||
        result.size >= config(collection).limit ||
        !isDeepStrictEqual(project(collection, row.id, row), row)) {
      throw Error('Invalid projected directory');
    }
    result.set(row.id, row);
  }
  return result;
}
function validHead(collection, head) {
  return head && head.schemaVersion === SCHEMA &&
    head.category === config(collection).category &&
    head.enabled === false && head.mode === 'staging_snapshot' &&
    validId(head.generation) && Number.isSafeInteger(head.revision) &&
    Number.isSafeInteger(head.floor) && head.floor >= 0 &&
    head.revision >= head.floor && Number.isSafeInteger(head.rowCount) &&
    head.rowCount >= 0 && head.rowCount <= config(collection).limit;
}
function planDirectory(collection, previous, oldRows, sourceRows, newGeneration = randomUUID) {
  const cfg = config(collection);
  if (previous && !validHead(collection, previous)) throw Error('Incompatible or active feed; refusing to overwrite');
  if (!previous && oldRows.length) throw Error('Orphaned snapshot shards');
  const before = indexed(collection, oldRows);
  const after = indexed(collection, sourceRows);
  if (previous && before.size !== previous.rowCount) throw Error('Incomplete previous snapshot');
  const delta = [];
  for (const id of [...before.keys()].sort()) {
    if (!after.has(id)) delta.push({recordId:id,operation:'delete'});
  }
  for (const id of [...after.keys()].sort()) {
    if (!isDeepStrictEqual(before.get(id), after.get(id))) {
      const {id:_, ...row} = after.get(id);
      delta.push({recordId:id,operation:'upsert',row});
    }
  }
  const reset = !previous || previous.rebuildRequired === true || delta.length > MAX_EVENTS;
  const revision = (previous?.revision ?? 0) + (reset ? 1 : delta.length);
  if (!Number.isSafeInteger(revision)) throw Error('Journal revision exhausted');
  const generation = reset ? newGeneration() : previous.generation;
  if (!validId(generation) || (reset && previous && generation === previous.generation)) {
    throw Error('Invalid new generation');
  }
  const head = {
    schemaVersion:SCHEMA,category:cfg.category,enabled:false,
    mode:'staging_snapshot',generation,revision,
    floor:reset ? revision : previous.floor,rowCount:after.size,
  };
  const events = reset ? [] : delta.map((event,i) => ({
    ...event,generation,revision:previous.revision+i+1,
  }));
  const oldShards = shardRows([...before.values()]);
  const newShards = shardRows([...after.values()]);
  const shards = newShards.map((rows,index) => ({index,rows}))
    .filter(({index,rows}) => reset || !isDeepStrictEqual(rows,oldShards[index]));
  const changed = reset || delta.length > 0 || previous?.dirty === true;
  if (Buffer.byteLength(JSON.stringify({head,events,shards})) > MAX_TRANSACTION_BYTES) {
    throw Error('Publication exceeds safe transaction size');
  }
  return {head,events,shards,changed,reset,changes:delta.length};
}
async function publishDirectory(db, collection, {publish=false}={}) {
  const cfg = config(collection);
  const ref = db.collection('school_sync_feeds').doc(collection);
  const shardRefs = Array.from({length:SHARDS},(_,i)=>ref.collection('snapshot').doc(String(i)));
  return db.runTransaction(async tx => {
    // All reads precede writes. Firestore retries conflicting source changes.
    const headSnap = await tx.get(ref);
    const previous = headSnap.exists ? headSnap.data() : null;
    if (previous && !validHead(collection,previous)) throw Error('Incompatible or active feed');
    const stored = await tx.getAll(...shardRefs);
    const oldRows = [];
    for (let i=0; i<SHARDS; i++) {
      const snapshot=stored[i];
      if (!snapshot.exists) {
        if (previous) throw Error('Missing snapshot shard');
        continue;
      }
      const data=snapshot.data();
      if (!previous || data.generation !== previous.generation ||
          data.index !== i || !Array.isArray(data.rows) ||
          data.rows.some(row=>!validId(row?.id)||bucket(row.id)!==i)) {
        throw Error('Invalid snapshot shard');
      }
      oldRows.push(...data.rows);
    }
    const source=await tx.get(db.collection(collection).limit(cfg.limit+1));
    if (source.docs.length>cfg.limit) throw Error('Directory exceeds supported row limit');
    const rows=source.docs.map(doc=>project(collection,doc.id,doc.data()));
    const plan=planDirectory(collection,previous,oldRows,rows);
    if (publish && plan.changed) {
      for (const shard of plan.shards) {
        tx.set(shardRefs[shard.index],{
          generation:plan.head.generation,index:shard.index,rows:shard.rows,
        });
      }
      for (const event of plan.events) {
        tx.create(ref.collection('changes').doc(String(event.revision).padStart(16,'0')),event);
      }
      tx.set(ref,plan.head);
    }
    return {collection,rows:rows.length,changes:plan.changes,reset:plan.reset,
      revision:plan.head.revision,published:publish&&plan.changed,
      estimatedReads:1+SHARDS+Math.max(1,source.docs.length),
      writes:publish&&plan.changed?1+plan.shards.length+plan.events.length:0};
  },{maxAttempts:3});
}
// Atomic mutation primitive for trusted server callers only. Authorization
// and domain invariants belong to the caller. Not a public write endpoint.
// Active feeds are accepted only with an explicit atomic protocol marker;
// the staging publisher never creates such a marker.
function atomicHead(collection,head) {
  return head && head.enabled===true && head.mode==='atomic_v1' && head.dirty!==true && head.rebuildRequired!==true &&
    validHead(collection,{...head,enabled:false,mode:'staging_snapshot'});
}
async function mutateDirectoryRecord(db, collection, id, transform) {
  const cfg=config(collection);
  if (!validId(id) || typeof transform !== 'function') throw Error('Invalid mutation');
  const source = db.collection(collection).doc(id);
  const headRef = db.collection('school_sync_feeds').doc(collection);
  const index=bucket(id);
  const shardRef=headRef.collection('snapshot').doc(String(index));
  return db.runTransaction(async tx => {
    const before = await tx.get(source);
    const headSnap = await tx.get(headRef);
    const head = headSnap.exists ? headSnap.data() : null;
    const active=atomicHead(collection,head);
    if (head && !active && !validHead(collection, head)) throw Error('Unsupported feed state');
    const old = before.exists ? before.data() : null;
    const next = transform(old);
    if (next !== null && (!next || typeof next !== 'object' || Array.isArray(next))) {
      throw Error('Invalid mutation result');
    }
    if (next === null && !before.exists) return {changed:false};
    if (next !== null && isDeepStrictEqual(old,next)) return {changed:false};
    const projectedBefore = old === null ? null : project(collection,id,old);
    const projectedAfter = next === null ? null : project(collection,id,next);
    const projectionChanged=!isDeepStrictEqual(projectedBefore,projectedAfter);
    if (active && projectionChanged) {
      const snap=await tx.get(shardRef);
      const data=snap.exists?snap.data():null;
      if(!data||data.generation!==head.generation||data.index!==index||
          !Array.isArray(data.rows)||data.rows.some(row=>!validId(row?.id)||bucket(row.id)!==index)) {
        throw Error('Invalid atomic feed shard');
      }
      const rows=indexed(collection,data.rows);
      if(!isDeepStrictEqual(rows.get(id)??null,projectedBefore)) throw Error('Source and feed diverged');
      if(projectedAfter===null)rows.delete(id);else rows.set(id,projectedAfter);
      const revision=head.revision+1;
      const rowCount=head.rowCount+(old===null?1:0)-(next===null?1:0);
      if(!Number.isSafeInteger(revision)||rowCount<0||rowCount>cfg.limit)throw Error('Atomic feed limit exceeded');
      const sorted=shardRows([...rows.values()])[index];
      const event={generation:head.generation,revision,recordId:id,
        operation:next===null?'delete':'upsert'};
      if(projectedAfter!==null){const {id:_,...row}=projectedAfter;event.row=row;}
      tx.set(shardRef,{generation:head.generation,index,rows:sorted});
      tx.create(headRef.collection('changes').doc(String(revision).padStart(16,'0')),event);
      tx.set(headRef,{...head,revision,rowCount});
    }else if(head&&projectionChanged&&!head.dirty){
      tx.set(headRef,{...head,dirty:true});
    }
    if (next === null) tx.delete(source);
    else tx.set(source,next);
    return {changed:true,projectionChanged};
  },{maxAttempts:3});
}
module.exports={CONFIG,SHARDS,MAX_EVENTS,project,bucket,planDirectory,publishDirectory,mutateDirectoryRecord};
