import {OWNER,active,fail,safeId} from './policy.js';
import {enrollmentStatus} from './student-status.js';

export const libraryActions=['libraryList','libraryStudent','libraryHistory','libraryRegister','libraryBorrow','libraryReturn','libraryIncident','libraryResolve','libraryRecover'];
const outstanding=['borrowed','lost','damaged'];
const states=['available','borrowed','lost','damaged','retired'];
const day=()=>new Date(Date.now()+5*3600000).toISOString().slice(0,10);
const date=v=>typeof v==='string'&&/^\d{4}-\d{2}-\d{2}$/.test(v)&&Number.isFinite(Date.parse(v))&&new Date(v).toISOString().slice(0,10)===v;
const string=(v,max,required=false)=>{
 if(typeof v!=='string'||v.trim().length>max||required&&!v.trim())fail(400,'Enter valid library details.');
 return v.trim();
};
const validId=v=>{if(!safeId(v))fail(400,'Invalid library reference.');return v;};
const bookPath=id=>'library_books/'+id;
const loanPath=id=>'library_loans/'+id;
const borrowerPath=id=>'library_borrowers/'+id;
const publicLoan=l=>({id:l.id,bookId:l.bookId,title:l.title,studentId:l.studentId,studentName:l.studentName,status:l.status,borrowedDate:l.borrowedDate,dueDate:l.dueDate,closedDate:l.closedDate??'',incidentNote:l.incidentNote??'',resolutionNote:l.resolutionNote??''});
async function borrower(db,tx,studentId){
 const path=borrowerPath(studentId),row=await db.get(path,tx),ids=row?.data.loanIds??[];
 if(row&&(row.data.studentId!==studentId||!Array.isArray(ids)||ids.length>20||ids.some(x=>!safeId(x))||new Set(ids).size!==ids.length))fail(409,'Library borrower register is inconsistent. Contact the owner.');
 const loans=await db.batchGet(ids.map(loanPath),tx);
 for(const id of ids){
  const loan=loans.get(loanPath(id))?.data;
  if(!loan||loan.id!==id||loan.studentId!==studentId||!outstanding.includes(loan.status))fail(409,'Library loan register is inconsistent. Contact the owner.');
 }
 return {path,row,ids,loans};
}
export async function libraryClearance(db,tx,studentId){
 const b=await borrower(db,tx,studentId);
 return {outstandingCount:b.ids.length,loans:b.ids.map(id=>publicLoan(b.loans.get(loanPath(id)).data))};
}
export async function requireLibraryClearance(db,tx,studentId){
 const state=await libraryClearance(db,tx,studentId);
 if(state.outstandingCount)fail(409,'Library clearance blocked: '+state.outstandingCount+' outstanding loan(s), including unresolved lost or damaged books. Return or resolve them first.');
 return state;
}
function payload(b){
 switch(b.action){
  case 'libraryRegister':return {title:string(b.title,200,true),author:string(b.author??'',150),isbn:string(b.isbn??'',40),category:string(b.category??'',100),shelf:string(b.shelf??'',80)};
  case 'libraryBorrow':return {bookId:validId(b.bookId),studentId:validId(b.studentId),dueDate:string(b.dueDate,10,true)};
  case 'libraryReturn':return {bookId:validId(b.bookId),loanId:validId(b.loanId)};
  case 'libraryIncident':if(!['lost','damaged'].includes(b.condition))fail(400,'Choose lost or damaged.');return {bookId:validId(b.bookId),loanId:validId(b.loanId),condition:b.condition,note:string(b.note,1000,true)};
  case 'libraryResolve':return {bookId:validId(b.bookId),loanId:validId(b.loanId),note:string(b.note,1000,true)};
  case 'libraryRecover':return {bookId:validId(b.bookId),note:string(b.note,1000,true),condition:b.condition==='retired'?'retired':b.condition==='available'?'available':fail(400,'Choose available or retired.')};
  default:fail(400,'Unsupported library action.');
 }
}
export async function libraryAction(db,uid,b){
 return db.transaction(async tx=>{
  const user=active(uid,(await db.get('users/'+uid,tx))?.data);
  if(!['owner','principal'].includes(user.role))fail(403,'Library access is restricted to owner and principal.');
  if(b.action==='libraryList'){
   const rows=await db.promotionQuery('library_books',tx,{limit:2000});
   return {writes:[],result:{today:day(),rows:rows.map(r=>r.data).sort((a,b)=>String(a.id).localeCompare(String(b.id)))}};
  }
  if(b.action==='libraryStudent'){
   const studentId=validId(b.studentId),d=(await db.get('students/'+studentId,tx))?.data;
   if(!d||d.active===false||enrollmentStatus(d)!=='active')fail(404,'No active student matches this admission ID.');
   const clearance=await libraryClearance(db,tx,studentId),exit=(await db.get('student_exit_clearances/'+studentId,tx))?.data;
   return {writes:[],result:{studentId,name:d.fullName??'',admissionNo:d.admissionNo??studentId,classId:d.classId??'',...clearance,exitPending:exit?.state==='pending'}};
  }
  if(b.action==='libraryHistory'){
   const field=b.studentId!==undefined?'studentId':'bookId',value=validId(b[field]);
   const rows=await db.queryAll('library_loans',field,value,tx,500);
   return {writes:[],result:{rows:rows.map(r=>publicLoan(r.data)).sort((a,b)=>b.borrowedDate.localeCompare(a.borrowedDate)||b.id.localeCompare(a.id))}};
  }
  const input=payload(b),op=validId(b.operationId),opPath='library_operations/'+op;
  const signature=JSON.stringify({action:b.action,...input}),prior=await db.get(opPath,tx);
  if(prior){
   if(prior.data.by!==uid||prior.data.signature!==signature)fail(409,'Library operation reference already used.');
   return {writes:[],result:{...prior.data.result,alreadyCompleted:true}};
  }
  const today=day(),writes=[];
  const finish=result=>({writes:[...writes,db.write(opPath,{by:uid,signature,result},undefined,undefined,['recordedAt'])],result});
  if(b.action==='libraryRegister'){
   const path='library_control/accession',counter=await db.get(path,tx),last=counter?.data.last??0;
   if(!Number.isSafeInteger(last)||last<0||last>=999999999)fail(409,'Library accession counter is invalid.');
   const next=last+1,id='LIB-'+String(next).padStart(6,'0');
   if(await db.get(bookPath(id),tx))fail(409,'Accession already exists. Reconcile the counter.');
   writes.push(db.write(path,{last:next},counter?.version,undefined,['updatedAt']),db.write(bookPath(id),{id,...input,status:'available',registeredDate:today,registeredBy:uid,currentLoanId:'',studentId:'',studentName:'',dueDate:''},undefined,undefined,['createdAt']));
   return finish({bookId:id});
  }
  const book=await db.get(bookPath(input.bookId),tx),d=book?.data;
  if(!d||d.id!==input.bookId||!states.includes(d.status))fail(404,'Library copy not found or invalid.');
  const patchBook=patch=>writes.push(db.write(book.path,patch,book.version,Object.keys(patch),['updatedAt']));
  if(b.action==='libraryBorrow'){
   if(d.status!=='available'||d.currentLoanId)fail(409,'This copy is not available.');
   if(!date(input.dueDate)||input.dueDate<today||input.dueDate>new Date(Date.parse(today)+90*86400000).toISOString().slice(0,10))fail(400,'Choose a due date from today to 90 days ahead.');
   const student=(await db.get('students/'+input.studentId,tx))?.data;
   if(!student||student.active===false||enrollmentStatus(student)!=='active')fail(409,'Only active admitted students may borrow.');
   if((await db.get('student_exit_clearances/'+input.studentId,tx))?.data.state==='pending')fail(409,'Borrowing is blocked during pending exit clearance.');
   const register=await borrower(db,tx,input.studentId);
   if(register.ids.length>=10)fail(409,'Maximum 10 outstanding books per student.');
   if(await db.get(loanPath(op),tx))fail(409,'Loan reference already used.');
   const l={id:op,bookId:d.id,title:d.title,studentId:input.studentId,studentName:student.fullName??'',status:'borrowed',borrowedDate:today,dueDate:input.dueDate,borrowedBy:uid};
   writes.push(db.write(loanPath(op),l,undefined,undefined,['createdAt']),db.write(register.path,{studentId:input.studentId,loanIds:[...register.ids,op]},register.row?.version,undefined,['updatedAt']));
   patchBook({status:'borrowed',currentLoanId:op,studentId:input.studentId,studentName:l.studentName,dueDate:l.dueDate});
   return finish({bookId:d.id,loanId:op});
  }
  if(b.action==='libraryRecover'){
   if(uid!==OWNER)fail(403,'Only the owner may restore or retire a copy.');
   if(d.currentLoanId||!['lost','damaged','available'].includes(d.status)||d.status==='available'&&input.condition!=='retired')fail(409,'Resolve any loan first. Only lost or damaged copies can be restored.');
   patchBook({status:input.condition,lastConditionNote:input.note});
   return finish({bookId:d.id,status:input.condition});
  }
  if(d.currentLoanId!==input.loanId||!safeId(d.studentId))fail(409,'Loan changed. Refresh the library.');
  const loan=await db.get(loanPath(input.loanId),tx),l=loan?.data;
  if(!l||l.bookId!==d.id||l.studentId!==d.studentId||l.status!==d.status||!outstanding.includes(l.status))fail(409,'Loan and book state do not match.');
  const register=await borrower(db,tx,l.studentId);
  if(!register.ids.includes(l.id))fail(409,'Borrower register is inconsistent.');
  const patchLoan=patch=>writes.push(db.write(loan.path,patch,loan.version,Object.keys(patch),['updatedAt']));
  if(b.action==='libraryIncident'){
   if(l.status!=='borrowed')fail(409,'Only an open borrowed copy can be marked lost or damaged.');
   patchLoan({status:input.condition,incidentNote:input.note,incidentDate:today,incidentBy:uid});
   patchBook({status:input.condition});
   return finish({bookId:d.id,loanId:l.id,status:input.condition});
  }
  if(b.action==='libraryReturn'&&l.status!=='borrowed')fail(409,'Lost or damaged loans require owner resolution.');
  if(b.action==='libraryResolve'){
   if(uid!==OWNER)fail(403,'Only the owner may resolve lost or damaged loans.');
   if(!['lost','damaged'].includes(l.status))fail(409,'No incident to resolve.');
  }
  const returned=b.action==='libraryReturn';
  patchLoan({status:returned?'returned':'resolved',closedDate:today,closedBy:uid,...(returned?{}:{resolutionNote:input.note})});
  patchBook({status:returned?'available':d.status,currentLoanId:'',studentId:'',studentName:'',dueDate:''});
  writes.push(db.write(register.path,{studentId:l.studentId,loanIds:register.ids.filter(x=>x!==l.id)},register.row.version,undefined,['updatedAt']));
  return finish({bookId:d.id,loanId:l.id,status:returned?'returned':'resolved'});
 },{retryAborted:true});
}
