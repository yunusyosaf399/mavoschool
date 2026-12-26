'use strict';
const {test}=require('node:test');
const assert=require('node:assert/strict');
const {checkoutAction}=require('../tenant_inventory_checkout');
function setup(){
 const data=new Map();
 function collection(path){return {doc:id=>({id,path:path+'/'+id,collection:name=>collection(path+'/'+id+'/'+name)})};}
 const scope=schoolId=>({uid:'owner',runTransaction:async fn=>{
  const writes=new Map();let writing=false;
  const tx={get:async r=>{assert.equal(writing,false);return {exists:data.has(r.path),data:()=>data.get(r.path)};},
   create:(r,v)=>{writing=true;assert.ok(!data.has(r.path)&&!writes.has(r.path));writes.set(r.path,v);},
   update:(r,v)=>{writing=true;assert.ok(data.has(r.path));writes.set(r.path,{...data.get(r.path),...v});}};
  const result=await fn(tx,collection('schools').doc(schoolId));for(const [k,v] of writes)data.set(k,v);return result;
 }});
 for(const s of ['a','b'])for(const [sku,department] of [['CN-00000001','canteen'],['ST-00000001','stationery'],['ST-00000002','stationery']]){
  data.set('schools/'+s+'/inventory_items/'+sku,{name:sku,department,active:true,archived:false,stockQty:10,priceMinor:500});
  data.set('schools/'+s+'/inventory_costs/'+sku,{unitCostMinor:200});
 }
 data.set('schools/a/students/ST-2026-0001',{fullName:'Student A',status:'admitted',active:true,classId:'class-1',rollNo:'10001',guardianPhone:'private'});
 const call=(school,body)=>checkoutAction(scope(school),body,()=>123);
 return {data,call};
}
const quick={action:'inventoryCheckout',requestId:'request-0001',department:'canteen',paid:true,paymentMethod:'Cash',customer:{type:'teacher'},lines:[{sku:'CN-00000001',quantity:2,priceMinor:1}]};
const credit={action:'inventoryCheckout',requestId:'request-0002',department:'stationery',paid:false,customer:{type:'student',id:'ST-2026-0001',name:'Fake'},lines:[{sku:'ST-00000001',quantity:2},{sku:'ST-00000002',quantity:1}]};
test('canteen uses server price, isolates stock and replays safely',async()=>{
 const {data,call}=setup();const r=await call('a',quick);
 assert.equal(r.totalMinor,1000);assert.equal(r.paidMinor,1000);
 assert.equal(data.get('schools/a/inventory_items/CN-00000001').stockQty,8);
 assert.equal(data.get('schools/b/inventory_items/CN-00000001').stockQty,10);
 const sale=data.get('schools/a/inventory_sales/'+r.orderId+'-1');
 assert.equal(sale.customerName,'Teacher');assert.equal(Object.hasOwn(sale,'unitCostMinor'),false);
 assert.equal(data.get('schools/a/inventory_sale_costs/'+r.orderId+'-1').totalCostMinor,400);
 assert.deepEqual(await call('a',quick),r);
 assert.equal(data.get('schools/a/inventory_items/CN-00000001').stockQty,8);
 await assert.rejects(call('a',{...quick,lines:[{sku:'CN-00000001',quantity:3}]}),{status:409});
});
test('student credit and partial/full collections are atomic and scoped',async()=>{
 const {data,call}=setup();
 await assert.rejects(call('b',credit),{status:409});
 const r=await call('a',credit);assert.equal(r.totalMinor,1500);assert.equal(r.paidMinor,0);
 const sale=data.get('schools/a/inventory_sales/'+r.orderId+'-1');
 assert.equal(sale.customerName,'Student A');assert.equal(Object.hasOwn(sale,'guardianPhone'),false);
 const p={action:'inventoryCollectPayment',requestId:'request-0003',orderId:r.orderId,amountMinor:1200,method:'Cash'};
 await assert.rejects(call('b',p),{status:404});
 const first=await call('a',p);assert.equal(first.dueMinor,300);
 assert.deepEqual(await call('a',p),first);
 assert.equal(data.get('schools/a/inventory_sales/'+r.orderId+'-1').paymentStatus,'paid');
 assert.equal(data.get('schools/a/inventory_sales/'+r.orderId+'-2').paymentStatus,'partially_paid');
 await assert.rejects(call('a',{...p,requestId:'request-0004',amountMinor:301}),{status:409});
 assert.equal((await call('a',{...p,requestId:'request-0005',amountMinor:300})).dueMinor,0);
});
test('invalid carts and insufficient stock leave no writes',async()=>{
 const {data,call}=setup();const count=data.size;
 for(const b of [{...quick,paid:false},{...quick,lines:[{sku:'ST-00000001',quantity:1}]},{...quick,lines:[{sku:'CN-00000001',quantity:11}]},{...quick,lines:[...quick.lines,...quick.lines]},{...credit,lines:[credit.lines[0],{sku:'ST-00000002',quantity:11}]},{...credit,customer:{type:'other',name:'Customer',phone:''}}])await assert.rejects(call('a',b));
 assert.equal(data.size,count);assert.equal(data.get('schools/a/inventory_items/ST-00000001').stockQty,10);
});
