import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/daily_lesson_repository.dart';
void main(){
 test('lesson date, topic, periods and objectives are required',(){
  final year={'start':'2026-04-01','end':'2027-03-31'};
  final plan={'date':'2026-12-15','topicId':'t','topic':'Numbers','objective':'Addition','periods':2};
  expect(dailyLessonProblem(plan,year),isNull);
  expect(dailyLessonProblem({...plan,'date':'2028-01-01'},year),isNotNull);
  expect(dailyLessonProblem({...plan,'date':'2026-02-31'},year),isNotNull);
  expect(dailyLessonProblem({...plan,'periods':0},year),isNotNull);
  expect(dailyLessonProblem({...plan,'objective':''},year),isNotNull);
 });
}
