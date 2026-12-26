'use strict';
const {TenantAccessError}=require('./tenant_authorization');
const limit=2500;
const fail=(m,status=400)=>{throw new TenantAccessError(m,status);};
const safe=v=>Number.isSafeInteger(v)&&v>=0;
const add=(a,b)=>{const n=a+b;if(!Number.isSafeInteger(n))fail('Report exceeds numeric limits',409);return n;};
const date=v=>v instanceof Date?v:v&&typeof v.toDate==='function'?v.toDate():null;
const local=v=>{const d=date(v);return d&&Number.isFinite(d.getTime())?new Date(d.getTime()+18000000).toISOString().slice(0,10):null;};
function periodInput(b){
 if(!['canteen','stationery'].includes(b.department)||!['day','month','year','all'].includes(b.period)||!Number.isInteger(b.year)||b.year<2019||b.year>2100||!Number.isInteger(b.month)||b.month<1||b.month>12)fail('Invalid report period');
 const day=b.period==='day'?b.day:1;
 if(!Number.isInteger(day)||day<1||day>new Date(Date.UTC(b.year,b.month,0)).getUTCDate())fail('Invalid report day');
 const start=b.period==='all'?null:new Date(Date.UTC(b.year,b.period==='year'?0:b.month-1,day)-18000000);
 const end=b.period==='all'?null:new Date((b.period==='year'?Date.UTC(b.year+1,0,1):b.period==='month'?Date.UTC(b.year,b.month,1):Date.UTC(b.year,b.month-1,day+1))-18000000);
 return {department:b.department,period:b.period,year:b.year,month:b.month,day,start,end};
}
function calculate(p,items,costs,sales,saleCosts,purchases,payments,limited=false){
 const dep=p.department, byItem=new Map(items.map(r=>[r.id,r])),costBy=new Map(costs.map(r=>[r.id,r])),historical=new Map(saleCosts.map(r=>[r.id,r]));
 const trend=new Map(),products=new Map();
 const result={stockUnits:0,stockValueMinor:0,uncostedStockUnits:0,soldUnits:0,salesMinor:0,purchaseMinor:0,estimatedProfitMinor:0,uncostedUnits:0,periodSaleOutstandingMinor:0,collectionMinor:0,initialPaidMinor:0,limited};
 const inside=v=>{const d=date(v);return d&&Number.isFinite(d.getTime())&&(!p.start||d>=p.start)&&(!p.end||d<p.end);};
 const bucket=v=>{const key=local(v).slice(0,p.period==='month'||p.period==='day'?10:7);if(!trend.has(key))trend.set(key,{key,label:key.length===10?String(Number(key.slice(-2))):key.slice(5,7)+'/'+key.slice(2,4),salesMinor:0,purchasesMinor:0,estimatedProfitMinor:0});return trend.get(key);};
 const product=(id,name)=>{if(!products.has(id))products.set(id,{id,name,soldUnits:0,salesMinor:0,costMinor:0,uncostedUnits:0});return products.get(id);};
 for(const item of items)if(item.department===dep&&item.active===true&&item.archived!==true){
  if(!safe(item.stockQty))fail('Invalid stock record',409);
  result.stockUnits=add(result.stockUnits,item.stockQty);
  const c=costBy.get(item.id)?.unitCostMinor;
  if(safe(c)&&c>0)result.stockValueMinor=add(result.stockValueMinor,item.stockQty*c);
  else result.uncostedStockUnits=add(result.uncostedStockUnits,item.stockQty);
 }
 for(const s of sales)if(s.department===dep&&inside(s.soldAt)){
  if(!safe(s.quantity)||!safe(s.totalMinor)||!safe(s.paidMinor)||s.paidMinor>s.totalMinor)fail('Invalid sale record',409);
  const t=bucket(s.soldAt),r=product(s.itemId,s.itemName);
  for(const x of [result,r]){x.soldUnits=add(x.soldUnits,s.quantity);x.salesMinor=add(x.salesMinor,s.totalMinor);}
  t.salesMinor=add(t.salesMinor,s.totalMinor);
  result.periodSaleOutstandingMinor=add(result.periodSaleOutstandingMinor,s.totalMinor-s.paidMinor);
  if(s.paymentMethod!=='Unpaid')result.initialPaidMinor=add(result.initialPaidMinor,s.totalMinor);
  const c=historical.get(s.id);
  if(c&&c.department===dep&&c.orderId===s.orderId&&safe(c.totalCostMinor)&&c.totalCostMinor>0){
   const profit=s.totalMinor-c.totalCostMinor;
   result.estimatedProfitMinor=add(result.estimatedProfitMinor,profit);
   t.estimatedProfitMinor=add(t.estimatedProfitMinor,profit);r.costMinor=add(r.costMinor,c.totalCostMinor);
  }else{result.uncostedUnits=add(result.uncostedUnits,s.quantity);r.uncostedUnits=add(r.uncostedUnits,s.quantity);}
 }
 for(const r of purchases)if(byItem.get(r.itemId)?.department===dep&&inside(r.purchasedAt)){
  if(!safe(r.totalCostMinor))fail('Invalid purchase record',409);
  result.purchaseMinor=add(result.purchaseMinor,r.totalCostMinor);const t=bucket(r.purchasedAt);t.purchasesMinor=add(t.purchasesMinor,r.totalCostMinor);
 }
 for(const r of payments)if(r.department===dep&&inside(r.collectedAt)){
  if(!safe(r.amountMinor))fail('Invalid payment record',409);
  result.collectionMinor=add(result.collectionMinor,r.amountMinor);
 }
 if(p.period==='month'||p.period==='day'){
  const days=p.period==='day'?[p.day]:Array.from({length:new Date(Date.UTC(p.year,p.month,0)).getUTCDate()},(_,i)=>i+1);
  for(const d of days)bucket(new Date(Date.UTC(p.year,p.month-1,d)));
 }else if(p.period==='year')for(let m=0;m<12;m++)bucket(new Date(Date.UTC(p.year,m,1)));
 return {...result,cashReceivedMinor:add(result.initialPaidMinor,result.collectionMinor),completeCostCoverage:result.uncostedUnits===0&&!limited,trend:[...trend.values()].sort((a,b)=>a.key.localeCompare(b.key)),products:[...products.values()].sort((a,b)=>b.salesMinor-a.salesMinor)};
}
async function inventoryReport(scope,body){
 const p=periodInput(body);
 return scope.runTransaction(async(tx,school)=>{
  const query=(name,field)=>{let q=school.collection(name);if(field&&p.start)q=q.where(field,'>=',p.start).where(field,'<',p.end);return q.limit(limit+1);};
  const names=[['inventory_items'],['inventory_costs'],['inventory_sales','soldAt'],['inventory_sale_costs','soldAt'],['inventory_purchases','purchasedAt'],['inventory_payments','collectedAt']];
  const snaps=await Promise.all(names.map(([n,f])=>tx.get(query(n,f))));
  const limited=snaps.some(s=>s.docs.length>limit);
  const rows=snaps.map(s=>s.docs.slice(0,limit).map(d=>({...d.data(),id:d.id})));
  // Repayments created before department tagging are resolved via their sale, even outside the report period.
  const saleMap=new Map(rows[2].map(s=>[s.id,s]));
  const unresolved=[...new Set(rows[5].filter(r=>!saleMap.has(r.saleId)).map(r=>r.saleId))];
  if(unresolved.some(id=>typeof id!=='string'||!/^[A-Za-z0-9_-]{1,128}$/.test(id)))fail('Invalid payment linkage',409);
  const linked=await Promise.all(unresolved.map(id=>tx.get(school.collection('inventory_sales').doc(id))));
  linked.forEach((s,i)=>{if(s.exists)saleMap.set(unresolved[i],s.data());});
  rows[5]=rows[5].map(r=>({...r,department:saleMap.get(r.saleId)?.department}));
  return calculate(p,...rows,limited||rows[5].some(r=>!r.department)||rows[4].some(r=>!rows[0].some(i=>i.id===r.itemId)));
 });
}
module.exports={periodInput,calculate,inventoryReport};
