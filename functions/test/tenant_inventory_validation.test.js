'use strict';
const {test}=require('node:test');
const assert=require('node:assert/strict');
const {productInput,stockAfter}=require('../tenant_inventory_validation');
const input={name:'Water',unit:'bottle',department:'canteen',category:'drinks',subcategory:'water',quantity:10,priceMinor:5000,purchaseCostMinor:3000,reorderPoint:2,active:true};
test('original product fields and confidential cost remain separate',()=>{
 const result=productInput({...input,brand:'Example',schoolId:'other',stockQty:999});
 assert.equal(result.metadata.brand,'Example');assert.equal(result.quantity,10);
 assert.equal(result.purchaseCostMinor,3000);
 for(const key of ['schoolId','stockQty','purchaseCostMinor'])assert.equal(Object.hasOwn(result.metadata,key),false);
});
test('reject invalid stock, prices, categories and dates',()=>{
 for(const patch of [{quantity:-1},{quantity:1.5},{priceMinor:0},{purchaseCostMinor:0},{department:'constructor'},{category:'toString'},{subcategory:'textbook'},{expiryDate:'2026-02-30'},{active:'true'}])assert.throws(()=>productInput({...input,...patch}));
 assert.equal(stockAfter(10,-10),0);assert.throws(()=>stockAfter(10,-11));assert.throws(()=>stockAfter(100000000,1));
});
test('stationery class and custom category requirements',()=>{
 assert.throws(()=>productInput({...input,department:'stationery',category:'books',subcategory:'textbook'}));
 assert.equal(productInput({...input,department:'stationery',category:'books',subcategory:'textbook',classLevel:'Class 1'}).metadata.classLevel,'Class 1');
 assert.throws(()=>productInput({...input,category:'other',subcategory:'other'}));
});
