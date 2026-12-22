'use strict';
// Ported from the original school-admin module. Owner identity and data paths
// are provided by the verified tenant transaction, never legacy constants.
const {safeId,fail}=require('./tenant_student_store');

const libraryActions=['libraryList','libraryStudent','libraryHistory','libraryRegister','libraryBorrow','libraryReturn','libraryIncident','libraryResolve','libraryRecover'];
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
 // Reconcile authoritative outstanding loans as well as the borrower index.
 const actual=(await db.queryAll('library_loans','studentId',studentId,tx,500)).filter(r=>outstanding.includes(r.data.status));
 if(actual.length!==ids.length||actual.some(r=>!ids.includes(r.data.id)||r.path!==loanPath(r.data.id)))fail(409,'Library borrower register is inconsistent. Contact the owner.');
 for(const id of ids){
  const loan=loans.get(loanPath(id))?.data;
  if(!loan||loan.id!==id||loan.studentId!==studentId||!outstanding.includes(loan.status))fail(409,'Library loan register is inconsistent. Contact the owner.');
 }
 return {path,row,ids,loans};
}
async function libraryClearance(db,tx,studentId){
 const b=await borrower(db,tx,studentId);
 return {outstandingCount:b.ids.length,loans:b.ids.map(id=>publicLoan(b.loans.get(loanPath(id)).data))};
}
async function requireLibraryClearance(db,tx,studentId){
 const state=await libraryClearance(db,tx,studentId);
 if(state.outstandingCount)fail(409,'Library clearance blocked: '+state.outstandingCount+' outstanding loan(s), including unresolved lost or damaged books. Return or resolve them first.');
 return state;
}

module.exports={libraryClearance,requireLibraryClearance};
