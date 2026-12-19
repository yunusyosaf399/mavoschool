import test from 'node:test';
import assert from 'node:assert/strict';
import {financeLocalTime,dueFinanceSchedule,runMonthlyFinance,applyRecurringScholarship,scholarshipPath} from '../src/monthly-finance.js';
const ts=s=>Date.parse(s),config=(extra={})=>({schedulerBackend:'cloudflare_v1',automaticEnabled:true,scheduleDay:1,scheduleMinute:480,scheduleTimeZone:'Asia/Riyadh',...extra});
test('local month, time, fractional offsets and month-end clamping',()=>{
 assert.equal(dueFinanceSchedule(config(),ts('2026-12-01T04:59:00Z')),null);
 assert.equal(dueFinanceSchedule(config(),ts('2026-12-01T05:00:00Z')).month,'2026-12');
 assert.equal(financeLocalTime(ts('2026-11-30T21:05:00Z'),'Asia/Riyadh').month,'2026-12');
 assert.equal(financeLocalTime(ts('2026-12-01T00:00:00Z'),'Asia/Kathmandu').minute,345);
 assert.equal(financeLocalTime(ts('2026-12-01T00:00:00Z'),'Asia/Kolkata').minute,330);
 assert.equal(dueFinanceSchedule(config({scheduleDay:31}),ts('2027-02-27T06:00:00Z')),null);
 assert.equal(dueFinanceSchedule(config({scheduleDay:31}),ts('2027-02-28T05:00:00Z')).day,28);
 assert.equal(dueFinanceSchedule(config({scheduleDay:31}),ts('2028-02-29T05:00:00Z')).day,29);
 assert.equal(dueFinanceSchedule(config({scheduleDay:3}),ts('2026-12-04T00:00:00Z')).day,4);
 assert.equal(dueFinanceSchedule(config({scheduleTimeZone:'Invalid/Zone'}),Date.now()),null);
 assert.equal(dueFinanceSchedule(config({automaticEnabled:false}),Date.now()),null);
 assert.equal(dueFinanceSchedule({automaticEnabled:true,scheduleDay:1},Date.now()),null);
 assert.equal(financeLocalTime(ts('2026-03-29T01:00:00Z'),'Europe/Vienna').minute,180);
});
function fixture(seed){
 let ver=0;const docs=new Map(),budget={count:0};
 const row=(p,data)=>({id:p.split('/').at(-1),path:p,data,updateTime:String(++ver)});
 for(const [p,d] of Object.entries(seed))docs.set(p,row(p,d));
 const decode=v=>v.stringValue??(v.integerValue!==undefined?Number(v.integerValue):v.booleanValue??v.timestampValue);
 const db={
  get:async p=>{budget.count++;return docs.get(p)||null;},
  query:async(c,o={})=>{budget.count++;return [...docs.values()].filter(r=>r.path.startsWith(c+'/')&&r.path.split('/').length===2&&r.path>(o.after||'')&&(!o.filters?.length||o.filters.every(({fieldFilter:f})=>r.data[f.field.fieldPath]===decode(f.value)))).sort((a,b)=>a.path.localeCompare(b.path)).slice(0,o.pageSize||o.limit||1000);},
  batchGet:async paths=>{budget.count+=Math.ceil(paths.length/100);return new Map(paths.filter(p=>docs.has(p)).map(p=>[p,docs.get(p).data]));},
  patch:async(p,fields,old)=>{budget.count++;assert.equal(docs.get(p)?.updateTime,old?.updateTime);const r=row(p,Object.fromEntries(Object.entries(fields).map(([k,v])=>[k,decode(v)])));docs.set(p,r);return r;},
  createFinanceBills:async(c,bills)=>{budget.count++;let created=0,existing=0;for(const b of bills){const p=c+'/'+b.id;if(docs.has(p))existing++;else{const data=c==='finance_fee_bills'?applyRecurringScholarship(b.data,docs.get(scholarshipPath(b.data))?.data):b.data;docs.set(p,row(p,data));created++;}}return {created,existing};}
 };
 return {db,docs,budget,async run(now){budget.count=0;return runMonthlyFinance(db,budget,now);}};
}
test('all four types create unpaid bills once, preserve existing partial payment and skip invalid or disabled setup',async()=>{
 const x=fixture({
 'finance_generation_settings/tuition':config(),
 'finance_generation_settings/transport':config(),
 'finance_generation_settings/salary':config(),
 'finance_recurring_plans/rent':config({active:true,name:'Rent',category:'Building',subcategory:'Rent',amountMinor:8500000}),
 'finance_recurring_plans/off':config({active:true,automaticEnabled:false,amountMinor:900}),
 'classes/c':{active:true,name:'Grade 1',section:'A'},
 'students/s':{active:true,status:'admitted',classId:'c',fullName:'Student',rollNo:'10001'},
 'students/draft':{active:true,status:'draft',classId:'c'},
 'students/no-rate':{active:true,classId:'c2'},
 'finance_tuition_rates/c':{amountMinor:50000},
 'finance_transport_rates/s':{amountMinor:25000,active:true},
 'staff/t':{active:true,roleType:'teacher',fullName:'Teacher'},
 'finance_salary_rates/t':{amountMinor:100000,basicMinor:80000,allowanceMinor:10000,bonusMinor:10000},
 'finance_fee_bills/FEE-202612-tuition-s':{amountMinor:40000,paidMinor:10000,status:'partial'}
 });
 await x.run(ts('2026-12-01T04:59:00Z'));
 assert.equal(x.docs.has('finance_salary_bills/SAL-202612-t'),false);
 for(let i=0;i<5;i++)await x.run(ts('2026-12-01T05:00:00Z')+i*300000);
 for(const p of ['finance_fee_bills/FEE-202612-transport-s','finance_salary_bills/SAL-202612-t','finance_recurring_bills/EXP-202612-rent']){
  const d=x.docs.get(p).data;assert.equal(d.status,'unpaid');assert.equal(d.paidMinor,0);
 }
 assert.equal(x.docs.get('finance_fee_bills/FEE-202612-tuition-s').data.paidMinor,10000);
 assert.equal(x.docs.get('finance_fee_bills/FEE-202612-tuition-s').data.amountMinor,40000);
 assert.equal(x.docs.has('finance_fee_bills/FEE-202612-tuition-draft'),false);
 assert.equal(x.docs.has('finance_recurring_bills/EXP-202612-off'),false);
 assert.equal([...x.docs.keys()].some(p=>p.startsWith('finance_ledger/')),false);
 for(const cat of ['tuition','transport','salary','expense_rent'])assert.equal(x.docs.get('finance_scheduler_runs/202612_'+cat).data.status,'success');
 const size=x.docs.size;await x.run(ts('2026-12-02T05:00:00Z'));assert.equal(x.docs.size,size);
});
test('large generation resumes after budget checkpoint without duplicates',async()=>{
 const seed={'finance_generation_settings/tuition':config(),'classes/c':{active:true,name:'C'},'finance_tuition_rates/c':{amountMinor:1000}};
 for(let i=0;i<750;i++)seed['students/s'+String(i).padStart(4,'0')]={active:true,status:'admitted',classId:'c'};
 for(let i=0;i<100;i++)seed['students/archived'+i]={active:false,status:'admitted',classId:'c'};
 const x=fixture(seed);const start=ts('2026-12-01T05:00:00Z');
 await x.run(start);assert.ok(x.budget.count<43);
 assert.notEqual(x.docs.get('finance_scheduler_runs/202612_tuition').data.status,'success');
 for(let i=1;i<5;i++)await x.run(start+i*300000);
 const audit=x.docs.get('finance_scheduler_runs/202612_tuition').data;
 assert.equal(audit.status,'success');assert.equal(audit.created,750);assert.equal(audit.checked,750);
 assert.equal([...x.docs.keys()].filter(p=>p.startsWith('finance_fee_bills/')).length,750);
});

test('monthly scheduler applies approved rate by month and category, including full waiver and rate changes',async()=>{
 const empty={id:'',from:0,to:0,bps:0,note:''};
 const policy=(category,bps)=>({studentId:'s',category,current:{id:category+'-policy',from:202612,to:202701,bps,note:'Approved'},previous:empty});
 const x=fixture({
 'finance_generation_settings/tuition':config(),
 'finance_generation_settings/transport':config(),
 'classes/c':{active:true,name:'Grade 1'},
 'students/s':{active:true,status:'admitted',classId:'c'},
 'finance_tuition_rates/c':{amountMinor:400000},
 'finance_transport_rates/s':{amountMinor:100000,active:true},
 'finance_recurring_scholarships/s_tuition':policy('tuition',2500),
 'finance_recurring_scholarships/s_transport':policy('transport',10000)
 });
 const run=async month=>{for(let i=0;i<4;i++)await x.run(ts(month+'-01T05:00:00Z')+i*300000);};
 const bill=(month,kind)=>x.docs.get('finance_fee_bills/FEE-'+month+'-'+kind+'-s').data;
 await run('2026-12');
 assert.equal(bill('202612','tuition').amountMinor,300000);
 assert.equal(bill('202612','tuition').originalAmountMinor,400000);
 assert.equal(bill('202612','tuition').adjustmentMinor,100000);
 assert.equal(bill('202612','transport').amountMinor,0);
 assert.equal(bill('202612','transport').status,'paid');
 assert.equal(bill('202612','transport').paidMinor,0);
 x.docs.get('finance_tuition_rates/c').data.amountMinor=500000;
 await run('2027-01');assert.equal(bill('202701','tuition').amountMinor,375000);
 await run('2027-02');assert.equal(bill('202702','tuition').amountMinor,500000);
 assert.equal(bill('202702','transport').amountMinor,100000);
 assert.equal(bill('202612','tuition').amountMinor,300000);
 assert.equal([...x.docs.keys()].some(p=>p.startsWith('finance_ledger/')),false);
});
test('previous effective month is preserved when a new scholarship replaces it',()=>{
 const data={studentId:'s',category:'tuition',month:'2026-12',amountMinor:10001,status:'unpaid'};
 const policy={studentId:'s',category:'tuition',previous:{id:'old',from:202611,to:202612,bps:2500,note:'Old'},current:{id:'new',from:202701,to:999912,bps:5000,note:'New'}};
 assert.equal(applyRecurringScholarship(data,policy).adjustmentMinor,2500);
 assert.equal(applyRecurringScholarship({...data,month:'2027-01'},policy).adjustmentMinor,5001);
 assert.throws(()=>applyRecurringScholarship(data,{...policy,current:{...policy.current,from:202612}}),/Overlapping/);
});
