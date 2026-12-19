const {test}=require('node:test');
const assert=require('node:assert/strict');
const {schoolDate,deadlineState,alertId}=require('../academic_notices');
test('Pakistan academic day',()=>assert.equal(schoolDate(new Date('2027-01-01T20:00:00Z')),'2027-01-02'));
test('deadline states',()=>{
  assert.equal(deadlineState('2027-01-01','2027-01-02'),'overdue');
  assert.equal(deadlineState('2027-01-09','2027-01-02'),'upcoming');
  assert.equal(deadlineState('2027-01-10','2027-01-02'),null);
  assert.equal(deadlineState('','2027-01-02'),null);
});
test('notice identities are stable and distinct',()=>{
  assert.equal(alertId(['a','b']),alertId(['a','b']));
  assert.notEqual(alertId(['a','b']),alertId(['a','c']));
});
