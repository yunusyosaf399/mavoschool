'use strict';
const {TenantAccessError}=require('./tenant_authorization');
const {stockAfter}=require('./tenant_inventory_validation');
const {createHash}=require('node:crypto');
const checkoutActions=['inventoryCheckout','inventoryCollectPayment'];
const fail=(m,status=400)=>{throw new TenantAccessError(m,status);};
const id=v=>typeof v==='string'&&/^[A-Za-z0-9_-]{1,128}$/.test(v);
const int=(v,min,max)=>Number.isSafeInteger(v)&&v>=min&&v<=max;
const methods=['Cash','Easypaisa','JazzCash','Bank Transfer','Other'];
const labels={student:'Student',teacher:'Teacher',other:'Other'};
const hash=v=>createHash('sha256').update(JSON.stringify(v)).digest('hex');
const str=v=>typeof v==='string'?v:'';
function normalize(b){
 if(!checkoutActions.includes(b.action)||!id(b.requestId)||b.requestId.length<8)fail('Invalid request');
 if(b.action==='inventoryCollectPayment'){
  if(!id(b.orderId)||!int(b.amountMinor,1,Number.MAX_SAFE_INTEGER)||!methods.includes(b.method))fail('Invalid payment');
  return {orderId:b.orderId,amountMinor:b.amountMinor,method:b.method};
 }
 if(!['canteen','stationery'].includes(b.department)||typeof b.paid!=='boolean'||(b.paid&&!methods.includes(b.paymentMethod)))fail('Invalid checkout');
 if(!Array.isArray(b.lines)||b.lines.length<1||b.lines.length>6||b.lines.some(l=>!l||!id(l.sku)||!int(l.quantity,1,100))||new Set(b.lines.map(l=>l.sku)).size!==b.lines.length)fail('Choose 1–6 distinct products');
 const c=b.customer;
 if(!c||!Object.hasOwn(labels,c.type))fail('Invalid customer');
 const customer={type:c.type,id:'',name:'',phone:''};
 if(b.department==='canteen'){
  if(!b.paid||c.id)fail('Fast canteen sales must be paid');
  customer.name=labels[c.type];
 }else if(c.type==='student'){
  if(!id(c.id))fail('Select a student');customer.id=c.id;
 }else if(c.type==='other'){
  customer.name=str(c.name).trim();customer.phone=str(c.phone).trim();
  if(customer.name.length<2||customer.name.length>100||customer.phone.length>30||(!b.paid&&!customer.phone))fail('Invalid customer details');
 }else fail('Invalid stationery customer');
 return {department:b.department,paid:b.paid,paymentMethod:b.paid?b.paymentMethod:'Unpaid',customer,lines:b.lines.map(l=>({sku:l.sku,quantity:l.quantity}))};
}
async function checkoutAction(scope,body,stamp){
 const input=normalize(body),action=body.action,actor=scope.uid;
 const operationId=hash([actor,body.requestId]),fingerprint=hash([action,input]);
 return scope.runTransaction(async(tx,school)=>{
  const operation=school.collection('inventory_operations').doc(operationId);
  const old=await tx.get(operation);
  if(old.exists){if(old.data().fingerprint!==fingerprint)fail('Request ID already used',409);return old.data().result;}
  const now=stamp(),sales=school.collection('inventory_sales'),orders=school.collection('inventory_orders');
  let result;
  if(action==='inventoryCheckout'){
   const orderId=operationId,order=orders.doc(orderId);
   const itemRefs=input.lines.map(l=>school.collection('inventory_items').doc(l.sku));
   const costRefs=input.lines.map(l=>school.collection('inventory_costs').doc(l.sku));
   const snapshots=await Promise.all(itemRefs.map(r=>tx.get(r)));
   const costs=await Promise.all(costRefs.map(r=>tx.get(r)));
   const customer=input.customer;
   let name=customer.name,klass='',roll='';
   if(customer.id){
    const student=(await tx.get(school.collection('students').doc(customer.id))).data();
    if(!student||student.status!=='admitted'||student.active!==true||str(student.fullName).trim().length<2)fail('Student is not active',409);
    name=student.fullName;klass=str(student.classId);roll=str(student.rollNo);
   }
   let totalMinor=0;
   const rows=input.lines.map((l,i)=>{
    const item=snapshots[i].data(),cost=costs[i].data();
    if(!item||item.department!==input.department||item.active!==true||item.archived===true||!int(item.priceMinor,1,100000000000))fail('Product unavailable',409);
    if(!cost||!int(cost.unitCostMinor,1,100000000000))fail('Purchase cost unavailable',409);
    const next=stockAfter(item.stockQty,-l.quantity),amount=item.priceMinor*l.quantity;
    totalMinor+=amount;
    const saleId=orderId+'-'+(i+1);
    return {next,saleId,cost:cost.unitCostMinor,row:{saleId,orderId,lineNumber:i+1,itemId:l.sku,itemName:item.name,department:item.department,quantity:l.quantity,stockBefore:item.stockQty,unitPriceMinor:item.priceMinor,totalMinor:amount,currency:'PKR',sellerUid:actor,customerType:customer.type,customerId:customer.id,customerName:name,customerPhone:customer.phone,customerClass:klass,customerRollNo:roll,paidMinor:input.paid?amount:0,paymentStatus:input.paid?'paid':'borrowed',paymentMethod:input.paymentMethod,lastPaymentId:'',soldAt:now}};
   });
   for(let i=0;i<rows.length;i++){
    const r=rows[i];
    tx.update(itemRefs[i],{stockQty:r.next,lastMovementId:r.saleId,lastMovementType:'sale',updatedBy:actor,updatedAt:now});
    tx.create(sales.doc(r.saleId),r.row);
    tx.create(school.collection('inventory_sale_costs').doc(r.saleId),{saleId:r.saleId,orderId,department:input.department,unitCostMinor:r.cost,totalCostMinor:r.cost*r.row.quantity,soldAt:now});
   }
   tx.create(order,{orderId,department:input.department,sellerUid:actor,lineIds:rows.map(r=>r.saleId),totalMinor,paidMinor:input.paid?totalMinor:0,soldAt:now});
   result={orderId,totalMinor,paidMinor:input.paid?totalMinor:0};
  }else{
   const orderRef=orders.doc(input.orderId),order=(await tx.get(orderRef)).data();
   if(!order||!Array.isArray(order.lineIds)||order.lineIds.length<1||order.lineIds.length>6||!order.lineIds.every(id)||new Set(order.lineIds).size!==order.lineIds.length)fail('Order not found',404);
   if(scope.role==='canteen_seller'&&order.sellerUid!==actor)fail('Order not found',404);
   const refs=order.lineIds.map(v=>sales.doc(v)),snaps=await Promise.all(refs.map(r=>tx.get(r))),rows=snaps.map(s=>s.data());
   if(rows.some(r=>!r||r.orderId!==input.orderId||r.sellerUid!==order.sellerUid||!int(r.totalMinor,1,Number.MAX_SAFE_INTEGER)||!int(r.paidMinor,0,r.totalMinor)))fail('Order changed',409);
   const due=rows.reduce((s,r)=>s+r.totalMinor-r.paidMinor,0),paid=rows.reduce((s,r)=>s+r.paidMinor,0);
   if(paid!==order.paidMinor||due+paid!==order.totalMinor||input.amountMinor>due)fail('Outstanding balance changed',409);
   let remaining=input.amountMinor;
   for(let i=0;i<rows.length&&remaining;i++){
    const r=rows[i],applied=Math.min(remaining,r.totalMinor-r.paidMinor);if(!applied)continue;
    remaining-=applied;const after=r.paidMinor+applied,paymentId=operationId+'-'+(i+1);
    tx.update(refs[i],{paidMinor:after,paymentStatus:after===r.totalMinor?'paid':'partially_paid',lastPaymentId:paymentId,lastPaymentAt:now});
    tx.create(school.collection('inventory_payments').doc(paymentId),{paymentId,saleId:r.saleId,orderId:input.orderId,sellerUid:r.sellerUid,customerId:r.customerId,customerName:r.customerName,amountMinor:applied,paidBeforeMinor:r.paidMinor,balanceAfterMinor:r.totalMinor-after,method:input.method,collectedBy:actor,collectedAt:now});
   }
   tx.update(orderRef,{paidMinor:paid+input.amountMinor,lastPaymentAt:now});
   result={orderId:input.orderId,paidMinor:paid+input.amountMinor,dueMinor:due-input.amountMinor};
  }
  tx.create(operation,{fingerprint,result,actor,action,createdAt:now});
  return result;
 });
}
module.exports={checkoutActions,checkoutAction,normalize};
