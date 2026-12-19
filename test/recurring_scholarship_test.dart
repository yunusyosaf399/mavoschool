import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/recurring_scholarship.dart';
void main(){
 test('percentage applies to the actual monthly rate and keeps gross and net',(){
  final bill={'studentId':'s','category':'tuition','month':'2026-12','amountMinor':400000};
  final period={'id':'p','from':202612,'to':202701,'bps':2500,'note':'Approved'};
  final policy={'studentId':'s','category':'tuition','current':period,'previous':{'id':'','from':0,'to':0,'bps':0,'note':''}};
  final applied=recurringScholarshipFields(bill,recurringScholarshipPeriod(bill,policy)!);
  expect(applied['amountMinor'],300000);expect(applied['originalAmountMinor'],400000);expect(applied['adjustmentMinor'],100000);
  expect(recurringScholarshipPeriod({...bill,'month':'2027-02'},policy),isNull);
  expect(recurringScholarshipFields(bill,{...period,'bps':10000})['status'],'paid');
  expect(recurringScholarshipFields({...bill,'amountMinor':10001},{...period,'bps':5000})['adjustmentMinor'],5001);
 });
}
