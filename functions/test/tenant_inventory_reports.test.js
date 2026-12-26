'use strict';
const {test}=require('node:test');
const assert=require('node:assert/strict');
const {periodInput,calculate,inventoryReport}=require('../tenant_inventory_reports');
const input={department:'stationery',period:'month',year:2026,month:12};
const at=new Date('2026-12-10T10:00:00Z');
const items=[{id:'a',department:'stationery',active:true,stockQty:4},{id:'b',department:'canteen',active:true,stockQty:99}];
const costs=[{id:'a',unitCostMinor:400}];
const sales=[{id:'sale1',orderId:'order1',itemId:'a',itemName:'Book',department:'stationery',quantity:2,totalMinor:1000,paidMinor:300,paymentMethod:'Unpaid',soldAt:at},{id:'sale2',orderId:'order2',itemId:'a',itemName:'Book',department:'stationery',quantity:1,totalMinor:500,paidMinor:500,paymentMethod:'Cash',soldAt:at},{id:'other',department:'canteen',quantity:9,totalMinor:9999,paidMinor:9999,soldAt:at}];
const historical=[{id:'sale1',department:'stationery',orderId:'order1',totalCostMinor:400},{id:'sale2',department:'stationery',orderId:'order2',totalCostMinor:250}];
const purchases=[{itemId:'a',totalCostMinor:1600,purchasedAt:at}];
const payments=[{saleId:'sale1',department:'stationery',amountMinor:300,collectedAt:at},{saleId:'older',department:'stationery',amountMinor:100,collectedAt:at}];
test('historical margin, stock, outstanding and cash are distinct',()=>{
 const r=calculate(periodInput(input),items,costs,sales,historical,purchases,payments);
 assert.equal(r.stockUnits,4);assert.equal(r.stockValueMinor,1600);
 assert.equal(r.soldUnits,3);assert.equal(r.salesMinor,1500);assert.equal(r.estimatedProfitMinor,850);
 assert.equal(r.purchaseMinor,1600);assert.equal(r.periodSaleOutstandingMinor,700);
 assert.equal(r.collectionMinor,400);assert.equal(r.cashReceivedMinor,900);
 assert.equal(r.trend.length,31);assert.equal(r.trend[9].salesMinor,1500);
 assert.equal(r.products[0].costMinor,650);assert.equal(r.completeCostCoverage,true);
 assert.equal(calculate(periodInput(input),items,[{id:'a',unitCostMinor:900}],sales,historical,purchases,payments).estimatedProfitMinor,850);
});
test('Pakistan midnight and period validation',()=>{
 const p=periodInput({...input,period:'day',day:1});
 assert.equal(p.start.toISOString(),'2026-11-30T19:00:00.000Z');
 assert.equal(p.end.toISOString(),'2026-12-01T19:00:00.000Z');
 const rows=[{...sales[0],soldAt:new Date('2026-11-30T18:59:59Z')},{...sales[1],soldAt:new Date('2026-11-30T19:00:00Z')}];
 assert.equal(calculate(p,items,costs,rows,historical,[],[]).salesMinor,500);
 assert.throws(()=>periodInput({...input,period:'day',month:2,day:30}));
 assert.throws(()=>periodInput({...input,department:'all'}));
 assert.equal(calculate(periodInput({...input,period:'year'}),[],[],[],[],[],[]).trend.length,12);
});
test('missing historical costs and bounded reports are flagged',()=>{
 const r=calculate(periodInput(input),items,costs,sales,[],purchases,payments,true);
 assert.equal(r.uncostedUnits,3);assert.equal(r.completeCostCoverage,false);assert.equal(r.limited,true);
});
test('report queries only authorized school collections and resolves older repayments',async()=>{
 const tables={inventory_items:items,inventory_costs:costs,inventory_sales:sales,inventory_sale_costs:historical,inventory_purchases:purchases,inventory_payments:payments};
 const paths=[];
 const snap=(r,id)=>({id,exists:!!r,data:()=>r});
 const school={collection:name=>{
  paths.push('schools/a/'+name);
  const q={name,where:()=>q,limit:()=>q,doc:id=>({name,id})};return q;
 }};
 const scope={runTransaction:fn=>fn({get:async q=>q.id?snap(q.id==='older'?{department:'stationery'}:undefined,q.id):{docs:tables[q.name].map((r,i)=>snap(r,r.id??String(i)))}},school)};
 const r=await inventoryReport(scope,input);
 assert.equal(r.collectionMinor,400);assert.equal(r.limited,false);
 assert.ok(paths.every(p=>p.startsWith('schools/a/')));
});
