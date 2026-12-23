import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/tenant_performance.dart';
void main(){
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
