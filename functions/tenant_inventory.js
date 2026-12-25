'use strict';
const {TenantAccessError}=require('./tenant_authorization');
const {productInput,stockAfter}=require('./tenant_inventory_validation');
const {createHash}=require('node:crypto');
const inventoryActions=['inventoryCreateProduct','inventorySaveProduct','inventoryArchiveProduct','inventoryRestoreProduct','inventoryReceiveStock','inventoryAdjustStock'];
const fail=(m,status=400)=>{throw new TenantAccessError(m,status);};
const id=v=>typeof v==='string'&&/^[A-Za-z0-9_-]{8,80}$/.test(v);
const int=(v,min,max)=>Number.isSafeInteger(v)&&v>=min&&v<=max;
const text=(v,max,min=0)=>{if(typeof v!=='string'||v.trim().length<min||v.length>max)fail('Invalid stock details');return v.trim();};
const total=(q,c)=>{const n=q*c;if(!Number.isSafeInteger(n))fail('Purchase total exceeds supported limit');return n;};
function normalize(body){
 const action=body.action;
 if(!inventoryActions.includes(action)||!id(body.requestId))fail('Invalid inventory action or request ID');
 if(action==='inventoryCreateProduct')return productInput(body.product);
 if(!id(body.sku))fail('Invalid product code');
 if(action==='inventorySaveProduct'){
  if(!int(body.expectedStock,0,100000000))fail('Expected stock required');
  return {sku:body.sku,expectedStock:body.expectedStock,...productInput(body.product)};
 }
 if(action==='inventoryReceiveStock'){
  if(!int(body.quantity,1,100000)||!int(body.unitCostMinor,1,100000000000))fail('Invalid purchase');
  return {sku:body.sku,quantity:body.quantity,unitCostMinor:body.unitCostMinor,totalCostMinor:total(body.quantity,body.unitCostMinor),supplier:text(body.supplier,100,1),invoice:text(body.invoice,80)};
 }
 if(action==='inventoryAdjustStock'){
  if(!int(body.delta,-100000,100000)||body.delta===0||!['damage','expired','wastage','return','correction'].includes(body.reason))fail('Invalid adjustment');
  return {sku:body.sku,delta:body.delta,reason:body.reason,notes:text(body.notes,250)};
 }
 return {sku:body.sku};
}
async function inventoryAction(scope,body,stamp){
 const input=normalize(body),action=body.action;
 const fingerprint=createHash('sha256').update(JSON.stringify([action,input])).digest('hex');
 const operationId=createHash('sha256').update(JSON.stringify([scope.uid,body.requestId])).digest('hex');
 return scope.runTransaction(async(tx,school)=>{
  const operation=school.collection('inventory_operations').doc(operationId);
  const oldOperation=await tx.get(operation);
  if(oldOperation.exists){
   const old=oldOperation.data();
   if(old.fingerprint!==fingerprint)fail('Request ID already used for different operation',409);
   return old.result;
  }
  const creating=action==='inventoryCreateProduct';
  const sku=creating?(input.metadata.department==='stationery'?'ST-':'CN-')+operationId.slice(0,15).toUpperCase():input.sku;
  const item=school.collection('inventory_items').doc(sku),cost=school.collection('inventory_costs').doc(sku);
  const [itemSnap,costSnap]=await Promise.all([tx.get(item),tx.get(cost)]);
  const current=itemSnap.data(),now=stamp(),actor=scope.uid;
  const audit={updatedBy:actor,updatedAt:now};
  const adjustment=school.collection('inventory_adjustments').doc(operationId);
  const purchase=school.collection('inventory_purchases').doc(operationId);
  const recordAdjustment=(delta,before,reason,notes,name)=>tx.create(adjustment,{adjustmentId:adjustment.id,itemId:sku,itemName:name,delta,stockBefore:before,reason,notes,recordedBy:actor,recordedAt:now});
  const recordPurchase=(quantity,before,unitCostMinor,supplier,invoice,source,name)=>tx.create(purchase,{purchaseId:purchase.id,itemId:sku,itemName:name,quantity,stockBefore:before,unitCostMinor,totalCostMinor:total(quantity,unitCostMinor),supplier,invoice,source,currency:'PKR',recordedBy:actor,purchasedAt:now,recordedAt:now});
  const saveCost=(unitCostMinor,department)=>{
   const fields={sku,department,unitCostMinor,currency:'PKR',...audit};
   if(costSnap.exists)tx.update(cost,fields);else tx.create(cost,{...fields,createdBy:actor,createdAt:now});
  };
  if(creating){
   if(itemSnap.exists||costSnap.exists)fail('Product code conflict',409);
   if(input.quantity)total(input.quantity,input.purchaseCostMinor);
   tx.create(item,{sku,...input.metadata,active:true,archived:false,currency:'PKR',stockQty:input.quantity,lastMovementType:input.quantity?'opening':'',lastMovementId:input.quantity?adjustment.id:'',createdBy:actor,createdAt:now,...audit});
   saveCost(input.purchaseCostMinor,input.metadata.department);
   if(input.quantity){
    recordAdjustment(input.quantity,0,'opening','Opening quantity entered on new product',input.metadata.name);
    recordPurchase(input.quantity,0,input.purchaseCostMinor,'Opening stock','','opening',input.metadata.name);
   }
  }else{
   if(!itemSnap.exists)fail('Product not found',404);
   if(action==='inventoryArchiveProduct'||action==='inventoryRestoreProduct'){
    const archive=action==='inventoryArchiveProduct';
    tx.update(item,{archived:archive,active:false,archivedBy:archive?actor:'',archivedAt:archive?now:null,...audit});
   }else{
    if(current.archived===true)fail('Restore product before editing stock',409);
    if(action==='inventorySaveProduct'){
     if(current.stockQty!==input.expectedStock)fail('Stock changed. Reopen product.',409);
     const delta=input.quantity-current.stockQty;
     stockAfter(current.stockQty,delta);
     if(input.metadata.department!==current.department)fail('Product department cannot change',409);
     saveCost(input.purchaseCostMinor,current.department);
     tx.update(item,{...input.metadata,stockQty:input.quantity,...(delta?{lastMovementType:'adjustment',lastMovementId:adjustment.id}:{}),...audit});
     if(delta)recordAdjustment(delta,current.stockQty,'correction','Authorized user entered a new stock quantity',current.name);
    }else if(action==='inventoryReceiveStock'){
     const next=stockAfter(current.stockQty,input.quantity);
     saveCost(input.unitCostMinor,current.department);
     tx.update(item,{stockQty:next,lastMovementType:'purchase',lastMovementId:purchase.id,...audit});
     recordPurchase(input.quantity,current.stockQty,input.unitCostMinor,input.supplier,input.invoice,'receipt',current.name);
    }else{
     const next=stockAfter(current.stockQty,input.delta);
     tx.update(item,{stockQty:next,lastMovementType:'adjustment',lastMovementId:adjustment.id,...audit});
     recordAdjustment(input.delta,current.stockQty,input.reason,input.notes,current.name);
    }
   }
  }
  const result={id:sku};
  tx.create(operation,{fingerprint,result,actor,action,createdAt:now});
  return result;
 });
}
module.exports={inventoryActions,inventoryAction,normalize};
