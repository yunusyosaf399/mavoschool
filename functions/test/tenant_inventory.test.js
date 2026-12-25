'use strict';
const {test}=require('node:test');
const assert=require('node:assert/strict');
const {inventoryAction}=require('../tenant_inventory');
const product={name:'Water',unit:'bottle',department:'canteen',category:'drinks',subcategory:'water',quantity:10,priceMinor:5000,purchaseCostMinor:3000,reorderPoint:2,active:true};
function fake(){
 const data=new Map();
 function collection(path){return {doc:id=>({id,path:path+'/'+id,collection:name=>collection(path+'/'+id+'/'+name)})};}
 function scope(schoolId){
  const school=collection('schools').doc(schoolId);
  return {uid:'owner',schoolId,runTransaction:async fn=>{
   const pending=new Map();let writing=false;
   const tx={get:async ref=>{assert.equal(writing,false,'reads must precede writes');return {exists:data.has(ref.path),data:()=>data.get(ref.path)};},
    create:(ref,value)=>{writing=true;assert.equal(data.has(ref.path)||pending.has(ref.path),false);pending.set(ref.path,value);},
    update:(ref,value)=>{writing=true;assert.ok(data.has(ref.path));pending.set(ref.path,{...data.get(ref.path),...value});}};
   const result=await fn(tx,school);for(const [k,v] of pending)data.set(k,v);return result;
  }};
 }
 const call=(school,action,requestId,body={})=>inventoryAction(scope(school),{action,requestId,...body},()=>123);
 return {data,call};
}
test('registration, opening ledger, isolation and replay',async()=>{
 const {data,call}=fake();
 const a=await call('a','inventoryCreateProduct','request-0001',{product});
 const b=await call('b','inventoryCreateProduct','request-0001',{product});
 assert.equal(a.id,b.id);
 const path='schools/a/inventory_items/'+a.id;
 assert.equal(data.get(path).stockQty,10);
 assert.equal(Object.hasOwn(data.get(path),'purchaseCostMinor'),false);
 assert.equal(data.get('schools/a/inventory_costs/'+a.id).unitCostMinor,3000);
 assert.equal([...data.keys()].filter(k=>k.startsWith('schools/a/inventory_adjustments/')).length,1);
 assert.equal([...data.keys()].filter(k=>k.startsWith('schools/a/inventory_purchases/')).length,1);
 const count=data.size;
 assert.deepEqual(await call('a','inventoryCreateProduct','request-0001',{product}),a);
 assert.equal(data.size,count);
 await assert.rejects(call('a','inventoryCreateProduct','request-0001',{product:{...product,quantity:11}}),{status:409});
 await call('a','inventoryReceiveStock','request-0002',{sku:a.id,quantity:5,unitCostMinor:2000,supplier:'Supplier',invoice:''});
 assert.equal(data.get(path).stockQty,15);
 assert.equal(data.get('schools/b/inventory_items/'+b.id).stockQty,10);
});
test('stock bounds, stale edits, archive and restore',async()=>{
 const {data,call}=fake();
 const {id:sku}=await call('a','inventoryCreateProduct','request-0001',{product});
 const path='schools/a/inventory_items/'+sku;
 const before=data.size;
 await assert.rejects(call('a','inventoryAdjustStock','request-0002',{sku,delta:-11,reason:'damage',notes:''}));
 assert.equal(data.size,before);
 await assert.rejects(call('a','inventorySaveProduct','request-0003',{sku,expectedStock:9,product}),{status:409});
 await call('a','inventoryAdjustStock','request-0004',{sku,delta:-2,reason:'damage',notes:''});
 assert.equal(data.get(path).stockQty,8);
 await call('a','inventorySaveProduct','request-0005',{sku,expectedStock:8,product:{...product,quantity:9}});
 assert.equal(data.get(path).stockQty,9);
 await call('a','inventoryArchiveProduct','request-0006',{sku});
 assert.equal(data.get(path).archived,true);
 await assert.rejects(call('a','inventoryAdjustStock','request-0007',{sku,delta:1,reason:'correction',notes:''}),{status:409});
 await call('a','inventoryRestoreProduct','request-0008',{sku});
 assert.equal(data.get(path).archived,false);
 assert.equal(data.get(path).active,false);
 assert.equal(data.get(path).stockQty,9);
});
test('reject unsafe purchase totals and invalid identifiers',async()=>{
 const {data,call}=fake();
 await assert.rejects(call('a','inventoryCreateProduct','request-0001',{product:{...product,quantity:100000,purchaseCostMinor:100000000000}}));
 await assert.rejects(call('a','inventoryArchiveProduct','request-0002',{sku:'../other'}));
 assert.equal(data.size,0);
});
