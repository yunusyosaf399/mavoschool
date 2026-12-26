'use strict';
const {test}=require('node:test');
const assert=require('node:assert/strict');
const {authorizeInventoryMember,inventoryMemberAction,inventoryRead,allowed}=require('../tenant_inventory_member');
const {permissions}=require('../tenant_accounts');
function setup(role='canteen_seller'){
 const records=new Map([
 ['schools/a',{status:'active'}],
 ['school_links/u',{schoolId:'a'}],
 ['schools/a/members/u',{role,active:true}],
 ['schools/a/users/u',{role,active:true,email:'user@example.com',permissions:{inventory_access:true}}],
 ]);
 const rows=new Map([
 ['schools/a/students',[{id:'s',fullName:'Student',guardianName:'Guardian',rollNo:'10001',classId:'one',status:'admitted',active:true,guardianPhone:'private',details:{health:{}}}]],
 ['schools/a/inventory_items',[{id:'p',name:'Pen',department:'stationery',stockQty:4,priceMinor:100,purchaseCostMinor:45,secret:'private'}]],
 ['schools/a/inventory_sales',[{id:'sale1',sellerUid:'u',paymentStatus:'borrowed',totalMinor:100,unitCostMinor:40},{id:'sale2',sellerUid:'another',paymentStatus:'paid',totalMinor:200}]],
 ]);
 function col(path){
  const q={path,filters:[],doc:id=>({path:path+'/'+id,collection:n=>col(path+'/'+id+'/'+n)}),where(k,op,v){this.filters.push([k,op,v]);return this;},orderBy(){return this;},limit(){return this;}};
  return q;
 }
 const db={collection:col,runTransaction:fn=>fn({get:async q=>{
  if(q.filters){return {docs:(rows.get(q.path)||[]).filter(r=>q.filters.every(([k,op,v])=>op==='in'?v.includes(r[k]):r[k]===v)).map(r=>({id:r.id,data:()=>r}))};}
  const value=records.get(q.path);return {exists:!!value,data:()=>value};
 }})};
 const auth={verifyIdToken:async()=>({uid:'u',email_verified:true,email:'user@example.com'})};
 const authorize=(action,patch={})=>authorizeInventoryMember({auth,db,token:'token',schoolId:'a',role,action,...patch});
 return {records,authorize};
}
test('roles and explicit permission grants',()=>{
 assert.equal(allowed('inventory_manager','inventoryReport'),true);
 assert.equal(allowed('canteen_seller','inventoryReport'),false);
 assert.equal(allowed('canteen_seller','inventoryListCosts'),false);
 assert.equal(allowed('canteen_seller','inventoryAdjustStock'),false);
 assert.equal(allowed('teacher','inventoryCheckout'),false);
 assert.deepEqual(permissions('canteen_seller',{inventory_access:true}),{inventory_access:true});
 assert.throws(()=>permissions('teacher',{inventory_access:true}));
});
test('seller sees only projected records and own sales',async()=>{
 const {authorize}=setup();
 const products=await authorize('inventoryListProducts');
 const p=await inventoryMemberAction(products,{action:'inventoryListProducts'},()=>123);
 assert.equal(p.rows[0].name,'Pen');assert.equal(Object.hasOwn(p.rows[0],'purchaseCostMinor'),false);
 const students=await authorize('inventoryListStudents');
 const s=await inventoryRead(students,{action:'inventoryListStudents'});
 assert.deepEqual(s.rows,[{id:'s',fullName:'Student',guardianName:'Guardian',rollNo:'10001',classId:'one'}]);
 const sales=await authorize('inventoryListSales');
 const r=await inventoryRead(sales,{action:'inventoryListSales'});
 assert.equal(r.rows.length,1);assert.equal(r.rows[0].id,'sale1');assert.equal(Object.hasOwn(r.rows[0],'unitCostMinor'),false);
 await assert.rejects(authorize('inventoryListCosts'),{status:403});
 await assert.rejects(inventoryMemberAction(sales,{action:'inventoryReport'},()=>123),{status:403});
});
test('membership, role, email and permission checked again per transaction',async()=>{
 const {authorize,records}=setup();
 const scope=await authorize('inventoryListProducts');
 const user=records.get('schools/a/users/u');
 for(const patch of [{active:false},{removed:true},{role:'inventory_manager'},{email:'wrong@example.com'},{permissions:{}}]){
  records.set('schools/a/users/u',{...user,...patch});
  await assert.rejects(inventoryRead(scope,{action:'inventoryListProducts'}),{status:403});
 }
 records.set('schools/a/users/u',user);
 await assert.rejects(authorize('inventoryListProducts',{schoolId:'b'}),{status:403});
 records.set('schools/a/members/u',{role:'canteen_seller',active:false});
 await assert.rejects(inventoryRead(scope,{action:'inventoryListProducts'}),{status:403});
});
