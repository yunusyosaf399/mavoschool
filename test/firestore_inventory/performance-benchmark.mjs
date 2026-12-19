import {readFileSync,writeFileSync,mkdirSync} from 'node:fs';
import {performance} from 'node:perf_hooks';
import assert from 'node:assert/strict';
import {initializeTestEnvironment} from '@firebase/rules-unit-testing';
import {collection,doc,writeBatch,getDocs,getDoc,query,where,orderBy,documentId,limit,startAfter} from 'firebase/firestore';

const project='demo-suffah-benchmark';
if(process.env.FIRESTORE_EMULATOR_HOST!=='127.0.0.1:8080'||process.env.GCLOUD_PROJECT&&process.env.GCLOUD_PROJECT!==project){
  throw Error('Benchmark requires the isolated loopback Firestore emulator.');
}
const students=1000,staff=100,months=60,classes=20;
const monthKey=i=>new Date(Date.UTC(2022,i,1)).toISOString().slice(0,7);
const studentId=i=>'S'+String(i).padStart(4,'0');
const staffId=i=>'T'+String(i).padStart(3,'0');
const classId=i=>'C'+String(i%classes).padStart(2,'0');
const owner='tQt6vca2zuagZipvknBwcmSRcrc2';
const report={project,fixture:{students,staff,months,classes,attendanceSampling:'one marked day per student per month; not full daily attendance',examSampling:'one paper per class per year'},seed:{},queries:[],limitations:['Emulator latency is not production latency.','Document counts exclude index-entry reads, rules-dependent reads, network retries and backend billing.','Synthetic records are not a full school database or a Flutter UI benchmark.']};
const env=await initializeTestEnvironment({projectId:project,firestore:{host:'127.0.0.1',port:8080,rules:readFileSync('../../firestore.rules','utf8')}});

function* fixtures(){
  for(let i=0;i<classes;i++)yield ['classes/'+classId(i),{name:'Class '+i,active:true,sortKey:classId(i)}];
  for(let i=0;i<students;i++)yield ['students/'+studentId(i),{fullName:'Synthetic '+studentId(i),admissionNo:studentId(i),classId:classId(i),active:true,status:'admitted'}];
  for(let i=0;i<staff;i++)yield ['staff/'+staffId(i),{staffNo:staffId(i),fullName:'Synthetic '+staffId(i),searchName:staffId(i),active:true,roleType:'teacher'}];
  for(let m=0;m<months;m++){
    const month=monthKey(m),date=month+'-15';
    let feeTotal=0,feePaid=0;
    for(let i=0;i<students;i++){
      const id=studentId(i),paid=(i+m)%10!==0,amount=100000;
      feeTotal+=amount;feePaid+=paid?amount:0;
      yield ['finance_fee_bills/'+month+'_'+id,{studentId:id,studentName:'Synthetic '+id,classId:classId(i),category:'tuition',month,status:paid?'paid':'unpaid',amountMinor:amount,paidMinor:paid?amount:0}];
      yield ['parent_attendance/'+id+'/days/'+date,{studentId:id,classId:classId(i),date,status:(i+m)%8===0?'absent':'present'}];
    }
    for(let i=0;i<staff;i++){
      const id=staffId(i),paid=(i+m)%10!==0;
      yield ['finance_salary_bills/'+month+'_'+id,{staffId:id,staffName:'Synthetic '+id,category:'salary',month,status:paid?'paid':'unpaid',amountMinor:5000000,paidMinor:paid?5000000:0}];
    }
    yield ['school_analytics_months/'+month,{month,schemaVersion:1,complete:true,feeTotalMinor:feeTotal,feePaidMinor:feePaid}];
  }
  for(let y=0;y<5;y++)for(let c=0;c<classes;c++){
    const id='EX-'+y+'-'+c;
    yield ['examinations/'+id,{classId:classId(c),active:false,resultStatus:'released',maxMarks:100,title:'Synthetic exam'}];
    for(let i=c;i<students;i+=classes)yield ['examinations/'+id+'/marks/'+studentId(i),{studentId:studentId(i),classId:classId(c),examId:id,score:(i+y)%101}];
  }
}
async function seed(db){
  let batch=writeBatch(db),size=0,count=0;
  const begin=performance.now();
  for(const [path,data] of fixtures()){
    batch.set(doc(db,path),data);size++;count++;
    if(size===400){await batch.commit();batch=writeBatch(db);size=0;}
  }
  if(size)await batch.commit();
  report.seed={documents:count,elapsedMs:Math.round(performance.now()-begin)};
}
async function measure(name,run,expected){
  const begin=performance.now(),result=await run();
  const elapsedMs=Math.round(performance.now()-begin);
  assert.equal(result.documents,expected,name+' document count');
  report.queries.push({name,elapsedMs,...result});
  console.log(name,JSON.stringify({elapsedMs,...result}));
}
async function pages(base,pageSize,maxPages=1000){
  let cursor=null,documents=0,requests=0,done=false;
  const ids=new Set();
  while(requests<maxPages){
    const page=await getDocs(cursor?query(base,startAfter(cursor),limit(pageSize)):query(base,limit(pageSize)));
    requests++;
    for(const d of page.docs){assert.ok(!ids.has(d.id),'Duplicate document');ids.add(d.id);}
    documents+=page.size;
    if(page.size<pageSize){done=true;break;}
    cursor=page.docs.at(-1);
  }
  return {documents,requests,complete:done};
}
try{
  await env.clearFirestore();
  await env.withSecurityRulesDisabled(async ctx=>seed(ctx.firestore()));
  const db=env.authenticatedContext(owner).firestore();
  const fees=collection(db,'finance_fee_bills'),salary=collection(db,'finance_salary_bills');
  const paid2026=query(fees,where('status','==','paid'),where('month','>=','2026-01'),where('month','<=','2026-12'),orderBy('month'),orderBy(documentId()));
  await measure('Student directory',()=>pages(query(collection(db,'students'),orderBy('fullName'),orderBy(documentId())),400),1000);
  await measure('Staff directory',()=>pages(query(collection(db,'staff'),orderBy('searchName'),orderBy(documentId())),400),100);
  await measure('Paid fee history year, full scan',()=>pages(paid2026,400),10800);
  await measure('Paid fee history year, initial page',()=>pages(paid2026,50,1),50);
  await measure('Paid fee history year, two pages',()=>pages(paid2026,50,2),100);
  await measure('Outstanding fees, all five years',()=>pages(query(fees,where('status','in',['unpaid','partial']),orderBy(documentId())),400),6000);
  const outstandingFees=query(fees,where('status','in',['unpaid','partial']),orderBy(documentId()));
  await measure('Outstanding fee register, initial page',()=>pages(outstandingFees,50,1),50);
  await measure('Outstanding fee register, two pages',()=>pages(outstandingFees,50,2),100);
  await measure('Outstanding salaries, all five years',()=>pages(query(salary,where('status','in',['unpaid','partial']),orderBy(documentId())),400),600);
  await measure('Paid salary history, initial page',()=>pages(query(salary,where('status','==','paid'),orderBy(documentId())),50,1),50);
  const attendance=query(collection(db,'parent_attendance',studentId(0),'days'),orderBy('date','desc'),orderBy(documentId(),'desc'));
  await measure('Attendance all-time full history',()=>pages(attendance,250),60);
  await measure('Attendance first daily page',()=>pages(attendance,50,1),50);
  await measure('Attendance selected year',()=>pages(query(attendance,where('date','>=','2026-01-01'),where('date','<=','2026-12-31')),50),12);
  await measure('Historical monthly aggregate documents',async()=>{
    const rows=await Promise.all(Array.from({length:12},(_,i)=>getDoc(doc(db,'school_analytics_months',monthKey(48+i)))));
    assert.ok(rows.every(d=>d.exists()));return {documents:rows.length,requests:rows.length,complete:true};
  },12);
  report.status='passed';
}catch(error){
  report.status='failed';report.error=String(error);throw error;
}finally{
  mkdirSync('benchmark-results',{recursive:true});
  writeFileSync('benchmark-results/report.json',JSON.stringify(report,null,2));
  await env.cleanup();
}
