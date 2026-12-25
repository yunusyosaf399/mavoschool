'use strict';
const {TenantAccessError}=require('./tenant_authorization');
const taxonomy={"canteen":{"snacks":["chips","biscuits","wafers","nimko","popcorn","nuts","other"],"drinks":["water","juice","milk","soft_drink","lassi","tea","other"],"bakery":["bun","bread","cake","pastry","patties","samosa","roll","other"],"meals":["sandwich","burger","wrap","rice","noodles","lunch_box","other"],"sweets":["chocolate","candy","toffee","lollipop","other"],"fruits":["apple","banana","orange","dates","fruit_cup","other"],"dairy":["yogurt","ice_cream","custard","cheese","other"],"packaged":["cereal","instant","juice_box","cracker","other"],"other":["other"]},"stationery":{"books":["textbook","workbook","guide","reading","reference","exam_prep","religious","other"],"notebooks":["single_line","double_line","four_line","plain","graph","practical","drawing","register","assignment","diary","other"],"writing":["ball_pen","gel_pen","fountain_pen","pencil","mechanical","marker","whiteboard_marker","highlighter","eraser","sharpener","ink","other"],"paper":["a4","a3","chart","colored","craft","card","loose","graph","other"],"art":["crayons","color_pencils","paint","brush","clay","glue","scissors","sketch","craft_kit","other"],"geometry":["geometry_box","ruler","compass","protractor","set_square","calculator","abacus","other"],"files":["folder","file","envelope","label","clip","stapler","staples","punch","tape","other"],"exam":["answer_sheet","test_pad","exam_board","admit_card","other"],"classroom":["whiteboard","duster","chalk","notice_board","teaching_aid","other"],"accessories":["badge","tie","belt","cap","socks","id_holder","water_bottle","bag","other"],"printing":["printer_paper","toner","cartridge","lamination","other"],"other":["other"]}};
const classes=["Playgroup","Nursery","KG / Prep","Class 1","Class 2","Class 3","Class 4","Class 5","Class 6","Class 7","Class 8","Class 9","Class 10","Class 11","Class 12","O Level","A Level","Other"];
const fail=message=>{throw new TenantAccessError(message,400);};
const integer=(v,min,max)=>Number.isSafeInteger(v)&&v>=min&&v<=max;
function productInput(input){
 if(!input||typeof input!=='object'||Array.isArray(input))fail('Invalid product');
 const {department,category,subcategory,quantity,priceMinor,purchaseCostMinor,reorderPoint,active}=input;
 if(!Object.hasOwn(taxonomy,department)||!Object.hasOwn(taxonomy[department],category)||!taxonomy[department][category].includes(subcategory))fail('Invalid category');
 if(!integer(quantity,0,100000)||!integer(priceMinor,1,100000000000)||!integer(purchaseCostMinor,1,100000000000)||!integer(reorderPoint,0,100000000)||typeof active!=='boolean')fail('Invalid quantity or price');
 const limits={name:100,unit:24,customType:80,classLevel:32,bookSeries:100,subject:80,publisher:100,brand:100,variant:80,expiryDate:10,description:250};
 const metadata={department,category,subcategory,priceMinor,reorderPoint,active};
 for(const [key,limit] of Object.entries(limits)){
  const value=input[key]??'';
  if(typeof value!=='string'||value.length>limit)fail('Invalid '+key);
  metadata[key]=value.trim();
 }
 if(metadata.name.length<2||!metadata.unit||((category==='other'||subcategory==='other')&&!metadata.customType))fail('Missing product details');
 if(department==='stationery'&&category==='books'&&!classes.includes(metadata.classLevel))fail('Choose book class');
 if(metadata.expiryDate){
  const date=new Date(metadata.expiryDate+'T00:00:00Z');
  if(!/^\d{4}-\d{2}-\d{2}$/.test(metadata.expiryDate)||!Number.isFinite(date.getTime())||date.toISOString().slice(0,10)!==metadata.expiryDate)fail('Invalid expiry date');
 }
 return {metadata,quantity,purchaseCostMinor};
}
function stockAfter(stock,delta){
 if(!integer(stock,0,100000000)||!integer(delta,-100000,100000)||!integer(stock+delta,0,100000000))fail('Invalid stock movement');
 return stock+delta;
}
module.exports={productInput,stockAfter};
