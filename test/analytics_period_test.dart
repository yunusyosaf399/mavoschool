import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/analytics_period.dart';
void main(){
 test('specific month handles leap years and school time',(){
  const p=AnalyticsPeriod(AnalyticsScope.month,2024,2);
  expect(p.fromDay,'2024-02-01');expect(p.toDay,'2024-02-29');
  expect(p.includesDate('2024-02-29'),true);expect(p.includesDate('2024-03-01'),false);
  expect(p.startUtc,DateTime.utc(2024,1,31,19));expect(p.endUtc,DateTime.utc(2024,2,29,19));
 });
 test('year and all time do not truncate to the latest six months',(){
  const p=AnalyticsPeriod(AnalyticsScope.year,2025,12);
  expect(p.includesMonth('2025-01'),true);expect(p.includesMonth('2024-12'),false);
  expect(p.toDay,'2025-12-31');expect(const AnalyticsPeriod(AnalyticsScope.all,2026,1).includesDate('2020-01-01'),true);
 });
}
