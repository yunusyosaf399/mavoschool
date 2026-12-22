'use strict';
const {makeStore,fail}=require('./tenant_student_store');
const {studentStatusMutation}=require('./tenant_student_status');
const {exitActions,studentExitAction}=require('./tenant_student_exit');
const {disciplineActions,disciplineAction}=require('./tenant_student_discipline');
const studentActions=['directorySetStudentStatus',...exitActions,...disciplineActions];
async function studentAction(scope,b){
 if(!studentActions.includes(b.action))fail(400,'Invalid student action.');
 return scope.runTransaction(async(tx,school)=>{
  const db=makeStore(scope,tx,school),uid=scope.uid;
  if(exitActions.includes(b.action))return studentExitAction(db,uid,b);
  if(disciplineActions.includes(b.action))return disciplineAction(db,uid,b);
  // Public status route is reinstatement only. No caller-supplied approval flag.
  if(b.status!=='active')fail(409,'Complete Student exit clearance before changing enrollment status.');
  return db.transaction(t=>studentStatusMutation(db,t,uid,db.account,b,false));
 });
}
module.exports={studentActions,studentAction};
