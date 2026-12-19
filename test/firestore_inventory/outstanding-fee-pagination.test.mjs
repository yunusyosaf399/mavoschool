import {readFileSync} from 'node:fs';
import {test} from 'node:test';
import assert from 'node:assert/strict';
import {initializeTestEnvironment,assertFails} from '@firebase/rules-unit-testing';
import {collection,doc,writeBatch,query,where,orderBy,documentId,limit,startAfter,getDocsFromServer,getCountFromServer} from 'firebase/firestore';

test('outstanding pages cover old, partial and undated bills without returning paid records',async()=>{
 const env=await initializeTestEnvironment({projectId:'demo-suffah-inventory',firestore:{host:'127.0.0.1',port:8080,rules:readFileSync('../../firestore.rules','utf8')}});
 try{
  await env.clearFirestore();
  await env.withSecurityRulesDisabled(async ctx=>{
   const db=ctx.firestore(),batch=writeBatch(db);
   for(let i=0;i<137;i++){
    const paid=i%5===0,partial=!paid&&i%3===0;
    batch.set(doc(db,'finance_fee_bills','F'+String(i).padStart(3,'0')),{
      studentId:'S'+(i%9),amountMinor:10000,paidMinor:paid?10000:partial?2500:0,
      category:i>=110?'one_time':i%2===0?'tuition':'transport',
      subcategory:i>=110?(i%2===0?'Certificate Fee':'Admission Fee'):'',
      status:paid?'paid':partial?'partial':'unpaid',
      ...(i===136?{}:{month:i%2===0?'2022-01':'2026-12'})
    });
   }
   await batch.commit();
  });
  const owner=env.authenticatedContext('tQt6vca2zuagZipvknBwcmSRcrc2').firestore();
  const base=db=>query(collection(db,'finance_fee_bills'),where('status','in',['unpaid','partial']),orderBy(documentId()));
  const count=await getCountFromServer(base(owner));
  assert.equal(count.data().count,109);
  const seen=new Map(),sizes=[];
  let cursor;
  do{
   const page=await getDocsFromServer(cursor?query(base(owner),startAfter(cursor),limit(50)):query(base(owner),limit(50)));
   sizes.push(page.size);
   for(const row of page.docs){
    assert.ok(!seen.has(row.id));
    assert.ok(['unpaid','partial'].includes(row.data().status));
    seen.set(row.id,row.data());
   }
   if(page.size<50)break;
   cursor=page.docs.at(-1);
  }while(true);
  assert.deepEqual(sizes,[50,50,9]);
  assert.equal(seen.size,109);
  assert.equal(seen.get('F136').month,undefined);
  assert.ok([...seen.values()].some(d=>d.month==='2022-01'));
  assert.ok([...seen.values()].some(d=>d.status==='partial'));
  assert.ok(!seen.has('F000'));
  // The missing composite index fallback reads only raw documents in the
  // selected billing period and advances by the raw cursor, even when a page
  // contains no matching paid rows.
  const monthBase=db=>query(collection(db,'finance_fee_bills'),
    where('month','>=','2026-12'),where('month','<=','2026-12'),
    orderBy('month'),orderBy(documentId()));
  const paid=new Set(),rawSizes=[];
  let rawCursor;
  do{
    const page=await getDocsFromServer(rawCursor?query(monthBase(owner),startAfter(rawCursor),limit(50)):query(monthBase(owner),limit(50)));
    rawSizes.push(page.size);
    for(const row of page.docs){
      assert.equal(row.data().month,'2026-12');
      if(row.data().status==='paid'){
        assert.equal(row.data().paidMinor,row.data().amountMinor);
        assert.ok(!paid.has(row.id));paid.add(row.id);
      }
    }
    if(page.size<50)break;
    rawCursor=page.docs.at(-1);
  }while(true);
  assert.deepEqual(rawSizes,[50,18]);
  assert.deepEqual([...paid],[...Array(137).keys()].filter(i=>i%5===0&&i%2===1).map(i=>'F'+String(i).padStart(3,'0')));
  // Collections month-name search uses a month equality and ID cursor:
  // paid/outstanding and category are filtered only within that month.
  const monthSearch=db=>query(collection(db,'finance_fee_bills'),where('month','==','2026-12'),orderBy(documentId()));
  const monthRows=new Map();let monthCursor;
  do{
    const page=await getDocsFromServer(monthCursor?query(monthSearch(owner),startAfter(monthCursor),limit(50)):query(monthSearch(owner),limit(50)));
    for(const row of page.docs){
      assert.equal(row.data().month,'2026-12');
      assert.ok(!monthRows.has(row.id));monthRows.set(row.id,row.data());
    }
    if(page.size<50)break;
    monthCursor=page.docs.at(-1);
  }while(true);
  assert.equal(monthRows.size,68);
  assert.equal([...monthRows.values()].filter(d=>d.status==='paid').length,14);
  assert.equal([...monthRows.values()].filter(d=>d.status!=='paid').length,54);
  assert.equal([...monthRows.values()].filter(d=>d.category==='one_time').length,13);
  const categories=db=>query(collection(db,'finance_fee_bills'),where('category','==','one_time'),orderBy(documentId()),limit(50));
  const oneTime=await getDocsFromServer(categories(owner));
  assert.equal(oneTime.size,27);
  assert.equal(oneTime.docs.filter(d=>d.data().status!=='paid').length,21);
  assert.ok(oneTime.docs.every(d=>Number(d.id.slice(1))>=110));
  const subtype=await getDocsFromServer(query(collection(owner,'finance_fee_bills'),
    where('subcategory','==','Certificate Fee'),orderBy(documentId()),limit(50)));
  assert.equal(subtype.size,14);
  assert.ok(subtype.docs.every(d=>d.data().category==='one_time'));
  const stranger=env.authenticatedContext('unknown-account').firestore();
  await assertFails(getDocsFromServer(categories(stranger)));
  await assertFails(getDocsFromServer(query(monthSearch(stranger),limit(50))));
  await assertFails(getDocsFromServer(query(monthBase(stranger),limit(50))));
  await assertFails(getDocsFromServer(query(base(stranger),limit(50))));
  await assertFails(getCountFromServer(base(stranger)));
 }finally{await env.cleanup();}
});
