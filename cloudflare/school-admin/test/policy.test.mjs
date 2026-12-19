import test from 'node:test';
import assert from 'node:assert/strict';
import {OWNER,active,resetAllowed,reviewer,correction,validPath,roots} from '../src/policy.js';
const it={active:true,role:'it_admin',permissions:{it_reset:true}};
test('production cannot bulk reset even as owner',()=>{
  assert.doesNotThrow(()=>resetAllowed('it',it,'development'));
  for(const mode of ['production','unconfigured'])assert.throws(()=>resetAllowed('it',it,mode));
  assert.throws(()=>resetAllowed(OWNER,{role:'owner',active:true},'production'));
  assert.throws(()=>resetAllowed('it',{...it,permissions:{}},'development'));
});
test('protected roots and identity fields cannot be edited',()=>{
  for(const root of ['users','ai_credentials','school_admin_control','school_change_requests','development_reset_operations'])assert.equal(roots.has(root),false);
  assert.throws(()=>validPath('users/admin'));
  assert.throws(()=>correction('students/a','classId','update','other'));
  assert.throws(()=>correction('finance_ledger/a','amountMinor','update',0));
  assert.throws(()=>correction('students/a','fullName','delete',null));
  assert.equal(correction('students/a','fullName','update','Correct Name'),'personal');
  assert.equal(correction('attendance_days/a/marks/b','status','delete',null),'attendance');
  assert.equal(correction('examinations/a/marks/b','score','delete',null),'mark');
  assert.throws(()=>correction('staff/a','fullName','update','Name'));
  assert.throws(()=>correction('students/a','email','update','email@example.com'));
});
test('reviewers cannot self approve, principal cannot approve IT',()=>{
  const principal={active:true,role:'principal'};
  assert.throws(()=>reviewer('p',principal,{requester:'p',requesterRole:'teacher',path:'classwork/a'}));
  assert.throws(()=>reviewer('p',principal,{requester:'it',requesterRole:'it_admin',path:'students/a'}));
  assert.doesNotThrow(()=>reviewer('p',principal,{requester:'t',requesterRole:'teacher',path:'classwork/a'}));
  assert.throws(()=>active('it',{...it,removed:true}));
});
