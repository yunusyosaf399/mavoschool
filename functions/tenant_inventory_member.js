'use strict';
const {TenantAccessError}=require('./tenant_authorization');
const {inventoryActions,inventoryAction}=require('./tenant_inventory');
const {checkoutActions,checkoutAction}=require('./tenant_inventory_checkout');
const {inventoryReport}=require('./tenant_inventory_reports');
const readActions=['inventoryListProducts','inventoryListSales','inventoryListBorrowed','inventoryListStudents'];
const managerActions=[...inventoryActions,...checkoutActions,...readActions,'inventoryReport','inventoryListCosts','inventoryListPurchases'];
const sellerActions=[...checkoutActions,...readActions];
const allowed=(role,action)=>(role==='inventory_manager'?managerActions:role==='canteen_seller'?sellerActions:[]).includes(action);
const fail=(m,status=403)=>{throw new TenantAccessError(m,status);};
async function authorizeInventoryMember({auth,db,token,schoolId,role,action}){
 if(typeof schoolId!=='string'||!/^[A-Za-z0-9_-]{1,128}$/.test(schoolId)||!allowed(role,action))fail('Inventory access unavailable');
 let identity;try{identity=await auth.verifyIdToken(token,true);}catch(_){fail('Invalid session',401);}
 if(!identity.email_verified||!identity.email)fail('Verified email required');
 const uid=identity.uid,school=db.collection('schools').doc(schoolId),link=db.collection('school_links').doc(uid),member=school.collection('members').doc(uid),user=school.collection('users').doc(uid);
 async function check(tx){
  const [s,l,m,u]=await Promise.all([tx.get(school),tx.get(link),tx.get(member),tx.get(user)]),p=u.data();
  if(s.data()?.status!=='active'||l.data()?.schoolId!==schoolId||m.data()?.active!==true||m.data()?.role!==role||p?.role!==role||p.active!==true||p.removed===true||p.email?.toLowerCase()!==identity.email.toLowerCase()||p.permissions?.inventory_access!==true)fail('Inventory access unavailable');
 }
 await db.runTransaction(check);
 return Object.freeze({uid,schoolId,role,runTransaction:operation=>db.runTransaction(async tx=>{await check(tx);return operation(tx,school);})});
}
const productFields=['sku','name','department','unit','description','priceMinor','stockQty','reorderPoint','active','archived','category','subcategory','customType','classLevel','bookSeries','subject','publisher','brand','variant','expiryDate','currency'];
const saleFields=['saleId','orderId','lineNumber','itemId','itemName','department','quantity','unitPriceMinor','totalMinor','currency','sellerUid','customerType','customerId','customerName','customerPhone','customerClass','customerRollNo','paidMinor','paymentStatus','paymentMethod','soldAt','lastPaymentAt'];
const pick=(r,keys)=>Object.fromEntries(keys.filter(k=>r[k]!==undefined).map(k=>[k,r[k]]));
const iso=v=>v&&typeof v.toDate==='function'?v.toDate().toISOString():v instanceof Date?v.toISOString():null;
async function inventoryRead(scope,body){
 const action=body.action,seller=scope.role==='canteen_seller';
 if(seller&&!sellerActions.includes(action))fail('Inventory access unavailable');
 if(![...readActions,'inventoryListCosts','inventoryListPurchases'].includes(action))fail('Invalid inventory read',400);
 return scope.runTransaction(async(tx,school)=>{
  const max=action==='inventoryListStudents'?1000:500;
  let q,project;
  if(action==='inventoryListProducts'){
   q=school.collection('inventory_items').orderBy('name');
   project=r=>pick(r,productFields);
  }else if(action==='inventoryListStudents'){
   q=school.collection('students').where('status','==','admitted').where('active','==',true);
   project=r=>pick(r,['fullName','guardianName','rollNo','classId']);
  }else if(action==='inventoryListCosts'){
   q=school.collection('inventory_costs');project=r=>pick(r,['sku','department','unitCostMinor']);
  }else if(action==='inventoryListPurchases'){
   q=school.collection('inventory_purchases').orderBy('recordedAt','desc');
   project=r=>({...pick(r,['purchaseId','itemId','itemName','quantity','stockBefore','unitCostMinor','totalCostMinor','supplier','invoice','source','currency','recordedBy']),recordedAt:iso(r.recordedAt),purchasedAt:iso(r.purchasedAt)});
  }else{
   q=school.collection('inventory_sales');
   if(seller)q=q.where('sellerUid','==',scope.uid);
   if(action==='inventoryListBorrowed')q=q.where('paymentStatus','in',['borrowed','partially_paid']);
   else if(!seller)q=q.orderBy('soldAt','desc');
   project=r=>({...pick(r,saleFields),soldAt:iso(r.soldAt),lastPaymentAt:iso(r.lastPaymentAt)});
  }
  const snap=await tx.get(q.limit(max+1));
  const rows=snap.docs.slice(0,max).map(d=>({...project(d.data()),id:d.id}));
  return {rows,limited:snap.docs.length>max};
 });
}
async function inventoryMemberAction(scope,body,stamp){
 if(!allowed(scope.role,body.action))fail('Inventory access unavailable');
 if(checkoutActions.includes(body.action))return checkoutAction(scope,body,stamp);
 if(inventoryActions.includes(body.action))return inventoryAction(scope,body,stamp);
 if(body.action==='inventoryReport')return inventoryReport(scope,body);
 return inventoryRead(scope,body);
}
module.exports={authorizeInventoryMember,inventoryMemberAction,inventoryRead,readActions,allowed};
