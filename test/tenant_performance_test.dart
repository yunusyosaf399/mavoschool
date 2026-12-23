import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/tenant_performance.dart';
void main(){
 test('individual results use recorded scores and do not infer missing marks or attendance',(){
  final p={'resultStatus':'released','expectedStudentIds':['a'],'maxMarks':100,'classId':'c','subject':'Math'};
  final row=studentPaperResult('p','a',p,{'studentId':'a','examId':'p','classId':'c','score':0});
  final report=StudentPerformanceReport([row],{'present':3,'late':1,'leave':1,'unmarked':4},[]);
  expect(report.percentage,0);expect(report.attendanceRate,80);
  expect(const StudentPerformanceReport([],{},[]).percentage,isNull);
  expect(const StudentPerformanceReport([],{},[]).attendanceRate,isNull);
  expect(()=>studentPaperResult('p','a',p,null),throwsStateError);
 });
 final paper={'resultStatus':'released','expectedStudentIds':['a','b'],'maxMarks':100,'classId':'c','subjectId':'math','className':'Grade 1','subject':'Math'};
 Map<String,dynamic> mark(String id,num score)=>{'studentId':id,'examId':'p','classId':'c','score':score};
 test('verified released scores retain zero and use full roster denominator',(){
  final result=verifiedPaperPerformance('p',paper,{'a':mark('a',0),'b':mark('b',80)});
  expect(result.percentage,40);expect(result.count,2);
 });
 test('missing, foreign and out-of-range marks are never treated as zero',(){
  expect(()=>verifiedPaperPerformance('p',paper,{'a':mark('a',0)}),throwsStateError);
  expect(()=>verifiedPaperPerformance('p',paper,{'a':mark('a',0),'b':{...mark('b',80),'examId':'foreign'}}),throwsStateError);
  expect(()=>verifiedPaperPerformance('p',paper,{'a':mark('a',0),'b':mark('b',101)}),throwsStateError);
 });
}
