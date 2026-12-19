import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/homework_submission_repository.dart';
void main(){
 test('answers must be meaningful bounded text',(){
  expect(homeworkAnswerProblem('  '),isNotNull);
  expect(homeworkAnswerProblem('Completed assignment'),isNull);
  expect(homeworkAnswerProblem(List.filled(12001,'x').join()),isNotNull);
 });
}
