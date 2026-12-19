import {periodsOn,isClosure,scheduleFor} from './teacher-tasks.js';
const S=stringValue=>({stringValue}),B=booleanValue=>({booleanValue}),T=timestampValue=>({timestampValue});
const F=(fieldPath,op,value)=>({fieldFilter:{field:{fieldPath},op,value}});
const day=(date,n)=>new Date(Date.parse(date+'T00:00:00Z')+n*86400000).toISOString().slice(0,10);
const validId=v=>typeof v==='string'&&v.length>0&&v.length<=250&&!v.includes('/')&&v!=='.'&&v!=='..';
const validDate=v=>typeof v==='string'&&/^\d{4}-\d{2}-\d{2}$/.test(v)&&Number.isFinite(Date.parse(v))&&day(v,0)===v;
const allowed=(u,key)=>u.permissions?.[key]!==false;
const money=n=>'PKR '+(n/100).toFixed(2);
const safeMoney=n=>Number.isSafeInteger(n)&&n>=0;
const detail=(...parts)=>parts.filter(x=>typeof x==='string'&&x.trim()).join(' · ');
const summary=(rows,render,max=3)=>rows.slice(0,max).map(render).join(' | ')+(rows.length>max?' | +'+(rows.length-max)+' more':'');
const dateStart=d=>new Date(Date.parse(d+'T00:00:00Z')-5*3600000).toISOString();
const stageKeys={
 finance:['feeDue','feeOverdue','salaryGenerated','salaryPaid'],
 attendance:['absence'],exams:['examPublished','examReminder','resultReleased'],
 operations:['lowStock','contractExpiry'],syllabus:['syllabusDeadline','syllabusRevision'],approvals:[],
};
export function adminRole(uid,u,owner){
 if(u?.active!==true||u.removed===true)return '';
 if(uid===owner)return 'owner';
 if(u.role==='owner')return '';
 return ['principal','examiner','inventory_manager','canteen_seller'].includes(u.role)?u.role:'';
}
export function adminStages(role,u,settings){
 const stages=role==='owner'?['finance','attendance','exams','operations','approvals','syllabus']:
 role==='principal'?['finance','attendance',...(allowed(u,'principal_exams')?['exams']:[]),'operations','approvals',...(allowed(u,'principal_syllabus')?['syllabus']:[])]:
 role==='examiner'?['exams']:['inventory_manager','canteen_seller'].includes(role)?['operations']:[];
 return stages.filter(s=>s==='approvals'||stageKeys[s].some(k=>settings.categories[k]===true&&
  (s!=='operations'||role==='owner'||(role==='principal'?k==='contractExpiry':k==='lowStock'))));
}
export function stageSettings(settings,stage){
 return {...settings,categories:Object.fromEntries(Object.keys(settings.categories).map(k=>[k,stageKeys[stage]?.includes(k)&&settings.categories[k]===true]))};
}
export function nextAdminStage(stages,previous){
 if(!stages.length)return null;
 if(!previous)return stages[0];
 const all=['finance','attendance','exams','operations','approvals','syllabus'];
 return stages.find(s=>all.indexOf(s)>all.indexOf(previous))??null;
}
export function reviewerAllowed(role,u,uid,request){
 if(request.requester===uid)return false;
 if(role==='owner')return true;
 if(role!=='principal'||request.requesterRole!=='teacher'||typeof request.path!=='string')return false;
 return request.path.startsWith('attendance_days/')||
  (allowed(u,'principal_exams')&&(request.path.startsWith('examinations/')||request.path.startsWith('classwork/')));
}
export function ledgerSummary(rows){
 let fee=0,feeCount=0,salary=0,salaryCount=0;
 for(const {data:d} of rows){
  if(d.currency!=='PKR'||!safeMoney(d.amountMinor)||d.amountMinor===0)continue;
  if(d.sourceType==='fee'&&d.direction==='credit'){fee+=d.amountMinor;feeCount++;}
  if(d.sourceType==='salary'&&d.direction==='debit'){salary+=d.amountMinor;salaryCount++;}
 }
 if(!safeMoney(fee)||!safeMoney(salary))throw Error('Ledger total exceeds integer precision');
 return {fee,feeCount,salary,salaryCount};
}
async function liability(db,collection){
 // Separate single-field aggregates at the same server read time avoid a
 // composite index and prevent a concurrent payment skewing the difference.
 const a=await db.sum(collection,'amountMinor');
 const b=await db.sum(collection,'paidMinor',a.readTime);
 if(!safeMoney(a.total)||!safeMoney(b.total)||b.total>a.total)throw Error('Invalid bill totals: '+collection);
 return a.total-b.total;
}
async function finance(db,settings,today,interval,add){
 const enabled=k=>settings.categories[k]===true;
 if(enabled('feeDue')||enabled('salaryPaid')){
  const date=day(today,-1);
  const rows=await db.query('finance_ledger',{filters:[F('createdAt','GREATER_THAN_OR_EQUAL',T(dateStart(date))),F('createdAt','LESS_THAN',T(dateStart(today)))],
   orderField:'createdAt',orderType:'timestampValue',fields:['createdAt','currency','sourceType','direction','amountMinor']});
  const totals=ledgerSummary(rows.filter(r=>typeof r.data.createdAt==='string'&&Date.parse(r.data.createdAt)>=Date.parse(dateStart(date))&&Date.parse(r.data.createdAt)<Date.parse(dateStart(today))));
  if(totals.feeCount)add('adminFeeCollections',date,'feeDue','adminFeeCollections',detail(date,totals.feeCount+' fee payments','Collected '+money(totals.fee)));
  if(totals.salaryCount)add('adminSalaryPayments',date,'salaryPaid','adminSalaryPayments',detail(date,totals.salaryCount+' salary payments','Paid '+money(totals.salary)));
 }
 if(enabled('feeOverdue')){
  const total=await liability(db,'finance_fee_bills');
  if(total>0)add('adminFeeOutstanding',interval,'feeOverdue','adminFeeOutstanding','Total outstanding fee bills (all months): '+money(total)+'. Includes bills not yet due.');
 }
 if(enabled('salaryGenerated')){
  const total=await liability(db,'finance_salary_bills');
  if(total>0)add('adminSalaryLiability',interval,'salaryGenerated','adminSalaryLiability','Total unpaid salary bill balances (all months): '+money(total)+'.');
 }
}
async function attendance(db,today,add){
 const years=(await db.query('academic_years',{filters:[F('status','EQUAL',S('active'))],fields:['start','end']})).filter(y=>y.data.start<=today&&today<=y.data.end);
 if(years.length!==1)return;
 const year=years[0],schedule=await scheduleFor(db,year);
 if(!schedule)return;
 const closures=await db.query('closures',{parent:schedule.root,fields:['startDate','endDate']});
 const periods=await db.query(schedule.collection,{parent:schedule.parent,fields:['classId','weekday','startMinute','endMinute']});
 const classes=(await db.query('classes',{filters:[F('active','EQUAL',B(true))],fields:['active','name','section']})).filter(r=>r.data.active===true&&validId(r.id));
 const dates=new Map();
 for(const c of classes){
  const own=periods.filter(r=>r.data.classId===c.id);
  for(let offset=1;offset<=7;offset++){
   const date=day(today,-offset);
   if(date<year.data.start)break;
   if(!isClosure(date,closures)&&periodsOn(own,schedule,date).length){dates.set(c.id,date);break;}
  }
 }
 if(!dates.size)return;
 // Current admitted student roster, projected to identifiers only. Batch-get
 // expected marks across classes instead of issuing a query for every class.
 const students=(await db.query('students',{filters:[F('active','EQUAL',B(true))],fields:['active','status','classId'],limit:1200}))
  .filter(r=>r.data.active===true&&(r.data.status??'admitted')==='admitted'&&dates.has(r.data.classId)&&validId(r.id));
 const expected=students.map(r=>({id:r.id,classId:r.data.classId,date:dates.get(r.data.classId)})).map(r=>({...r,path:'attendance_days/'+r.classId+'_'+r.date.replaceAll('-','')+'/marks/'+r.id}));
 const marks=await db.batchGet(expected.map(r=>r.path));
 const missing=new Map();
 for(const r of expected){
  const m=marks.get(r.path);
  if(m?.classId===r.classId&&m.studentId===r.id&&m.date===r.date&&['present','absent','late','leave'].includes(m.status))continue;
  const entry=missing.get(r.classId)??{classId:r.classId,date:r.date,count:0};entry.count++;missing.set(r.classId,entry);
 }
 const rows=[...missing.values()].sort((a,b)=>b.count-a.count||a.classId.localeCompare(b.classId));
 if(rows.length){
  const labels=new Map(classes.map(c=>[c.id,detail(c.data.name,c.data.section)||c.id]));
  add('adminAttendance',today,'absence','adminAttendance',detail(rows.length+' classes; '+rows.reduce((s,r)=>s+r.count,0)+' unmarked students',
   summary(rows,r=>detail(labels.get(r.classId),r.date,r.count+' missing'))));
 }
}
async function exams(db,settings,today,add){
 const enabled=k=>settings.categories[k]===true;
 const rows=(await db.query('examinations',{filters:[F('examDate','GREATER_THAN_OR_EQUAL',S(day(today,-30))),F('examDate','LESS_THAN_OR_EQUAL',S(day(today,settings.examLead)))],
   orderField:'examDate',fields:['active','title','subject','className','classId','examDate','resultStatus','cycleId','startMinute','endMinute']}))
  .filter(r=>r.data.active===true&&validDate(r.data.examDate)&&r.data.examDate>=day(today,-30)&&r.data.examDate<=day(today,settings.examLead));
 const terms=await db.batchGet([...new Set(rows.filter(r=>validId(r.data.cycleId)).map(r=>'exam_term_cycles/'+r.data.cycleId))]);
 const papers=rows.filter(r=>{const d=r.data;if(!d.cycleId)return true;const c=terms.get('exam_term_cycles/'+d.cycleId);return c?.status==='active'&&!Object.hasOwn(c.excludedDates||{},d.examDate);});
 const render=r=>detail(r.data.title||'Exam',r.data.subject,r.data.className||r.data.classId,r.data.examDate);
 const drafts=papers.filter(r=>r.data.examDate<today&&(r.data.resultStatus??'draft')==='draft');
 const submitted=papers.filter(r=>r.data.examDate<today&&r.data.resultStatus==='submitted');
 const upcoming=papers.filter(r=>r.data.examDate>=today);
 if(enabled('examReminder')&&drafts.length)add('adminMarksPending',today,'examReminder','adminMarksPending',detail(drafts.length+' draft papers awaiting submission',summary(drafts,render)));
 if(enabled('resultReleased')&&submitted.length)add('adminResultsReview',today,'resultReleased','adminResultsReview',detail(submitted.length+' submitted papers awaiting review/release',summary(submitted,render)));
 if(enabled('examPublished')&&upcoming.length)add('adminExamSchedule',today,'examPublished','adminExamSchedule',detail(upcoming.length+' upcoming papers',summary(upcoming,render)));
}
async function operations(db,role,settings,today,interval,add){
 if(settings.categories.lowStock&&['owner','inventory_manager','canteen_seller'].includes(role)){
  const rows=(await db.query('inventory_items',{filters:[F('active','EQUAL',B(true))],fields:['active','archived','name','department','stockQty','reorderPoint']}))
    .filter(r=>r.data.active===true&&r.data.archived!==true&&['canteen','stationery'].includes(r.data.department)&&
     (role!=='canteen_seller'||r.data.department==='canteen')&&safeMoney(r.data.stockQty)&&safeMoney(r.data.reorderPoint)&&r.data.stockQty<=r.data.reorderPoint);
  for(const department of ['canteen','stationery']){
   const stock=rows.filter(r=>r.data.department===department).sort((a,b)=>a.data.stockQty-b.data.stockQty||a.id.localeCompare(b.id));
   if(stock.length){
    const cat=department==='canteen'?'lowStockCanteen':'lowStockStationery';
    add(cat,department+'|'+interval,'lowStock',cat,detail(stock.length+' low-stock '+department+' items',summary(stock,r=>detail(r.data.name||r.id,'Stock '+r.data.stockQty+' / reorder '+r.data.reorderPoint))));
   }
  }
 }
 if(settings.categories.contractExpiry&&['owner','principal'].includes(role)){
  const rows=(await db.query('staff_contracts',{fields:['endDate']})).filter(r=>validId(r.id)&&validDate(r.data.endDate)&&r.data.endDate<=day(today,settings.contractLead));
  const staff=await db.batchGet(rows.map(r=>'staff/'+r.id));
  const due=rows.filter(r=>staff.get('staff/'+r.id)?.active===true);
  if(due.length)add('contractExpiry',interval,'contractExpiry','contractExpiry',detail(due.length+' active staff contracts expired or nearing expiry',summary(due,r=>detail(staff.get('staff/'+r.id)?.fullName||'Staff member',r.data.endDate,r.data.endDate<today?'Expired':'Expiring'))));
 }
}
async function approvals(db,role,u,uid,today,add){
 const pending=(await db.query('school_change_requests',{filters:[F('status','EQUAL',S('pending'))],fields:['status','requester','requesterRole','path']}))
  .filter(r=>r.data.status==='pending'&&reviewerAllowed(role,u,uid,r.data));
 // Do not include requester names, correction values, or reasons.
 if(pending.length)add('adminChangesPending',today,null,'adminChangesPending',pending.length+' change requests awaiting your review.');
 const leave=await db.count('school_leave_requests',[F('status','EQUAL',S('pending'))]);
 if(leave>0)add('adminLeavePending',today,null,'adminLeavePending',leave+' student leave requests awaiting a decision.');
}
export async function collectAdminTasks(db,uid,u,role,settings,today,interval,add,stage='all'){
 if(!role)return;
 const enabled=s=>stage==='all'||stage===s;
 const manager=role==='owner'||role==='principal';
 if(manager&&enabled('finance'))await finance(db,settings,today,interval,add);
 if(manager&&enabled('attendance')&&settings.categories.absence)await attendance(db,today,add);
 if(enabled('exams')&&(role==='owner'||role==='examiner'||role==='principal'&&allowed(u,'principal_exams'))&&['examPublished','examReminder','resultReleased'].some(k=>settings.categories[k]))await exams(db,settings,today,add);
 if(enabled('operations'))await operations(db,role,settings,today,interval,add);
 if(manager&&enabled('approvals')&&settings.enabled)await approvals(db,role,u,uid,today,add);
}
