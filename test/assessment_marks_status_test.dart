import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/assessment_marks_status.dart';
void main(){
 test('classwork counts only confirmed saved individual scores',(){
  expect(assessmentMarksStatus(classwork:true,count:0).saved,false);
  final status=assessmentMarksStatus(classwork:true,count:2);
  expect(status.label,'2 marks saved & locked');
  expect(status.locked,true);
  expect(assessmentMarksStatus(classwork:true).label,'Marks status unavailable');
 });
 test('draft test marks are saved but register remains open',(){
  final status=assessmentMarksStatus(classwork:false,resultStatus:'draft',count:3);
  expect(status.saved,true);
  expect(status.locked,false);
  expect(status.label,'3 marks saved · draft, not submitted');
 });
 test('submitted and released tests use the authoritative result status',(){
  expect(assessmentMarksStatus(classwork:false,resultStatus:'submitted').locked,true);
  expect(assessmentMarksStatus(classwork:false,resultStatus:'released').label,'Marks released & locked');
  expect(assessmentMarksStatus(classwork:false,resultStatus:'draft',count:0).saved,false);
 });
}
