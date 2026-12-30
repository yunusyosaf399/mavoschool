import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/analytics_period.dart';
import 'package:suffah_high_school/data/tenant_teacher_analytics.dart';
void main(){
 test('all history does not send arbitrary dates or teacher identity',(){
  expect(TenantTeacherAnalytics.periodRequest(const AnalyticsPeriod(AnalyticsScope.all,2026,12)),{'memberAction':'teacherAnalyticsRead'});
 });
 test('month and year use original Pakistan calendar boundaries',(){
  expect(TenantTeacherAnalytics.periodRequest(const AnalyticsPeriod(AnalyticsScope.month,2024,2)),{'memberAction':'teacherAnalyticsRead','fromDay':'2024-02-01','toDay':'2024-02-29'});
  expect(TenantTeacherAnalytics.periodRequest(const AnalyticsPeriod(AnalyticsScope.year,2026,12)),{'memberAction':'teacherAnalyticsRead','fromDay':'2026-01-01','toDay':'2026-12-31'});
 });
}
