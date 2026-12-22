import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/school_print_identity.dart';
import 'package:suffah_high_school/data/analytics_period.dart';
import 'package:suffah_high_school/data/staff_attendance_analytics.dart';
import 'package:suffah_high_school/data/staff_attendance_print.dart';

void main(){
 TestWidgetsFlutterBinding.ensureInitialized();
 const period=AnalyticsPeriod(AnalyticsScope.month,2026,12);
 const first=StaffAttendancePerson('a','محمد Khan','EMP-1','teacher',StaffAttendanceCounts(present:8,absent:1,late:1,leave:1));
 const second=StaffAttendancePerson('b','Office B','EMP-2','office',StaffAttendanceCounts(present:2,absent:2));
 final report=StaffAttendanceReport(first.counts+second.counts,{'2026-12-01':first.counts+second.counts},[first,second]);
 test('full report preserves totals and individual report isolates employee information',(){
  final all=StaffAttendancePrintReport(report,period,'all',generatedAt:DateTime.utc(2026,12,12,12));
  expect(all.total.marked,15);expect(all.staffRows.length,2);
  expect(all.trendRows.single.first,'2026-12-01');
  expect(all.generatedAt,'2026-12-12 17:00');
  final one=StaffAttendancePrintReport(report,period,'all',staffId:'a');
  expect(one.total.marked,11);expect(one.staffRows.length,1);expect(one.trendRows,isEmpty);
  expect(one.staffRows.single[1],first.name);
  expect(one.staffRows.single.last,'81.8%');
  expect(()=>StaffAttendancePrintReport(report,period,'all',staffId:'missing'),throwsStateError);
  expect(()=>StaffAttendancePrintReport(const StaffAttendanceReport(StaffAttendanceCounts(),{},[]),period,'all'),throwsStateError);
 });
 test('branded individual and multipage full report PDFs generate',()async{
  final one=await StaffAttendancePrint.build(StaffAttendancePrintReport(report,period,'all',staffId:'a'));
  expect(one.take(4),[37,80,68,70]);
  final tenant=await StaffAttendancePrint.build(StaffAttendancePrintReport(report,period,'all'),branding:const RegisteredPrintIdentity(name:'Example Academy',address:'School address'));
  expect(tenant.take(4),[37,80,68,70]);
  final many=List.generate(85,(i)=>StaffAttendancePerson('staff-$i','Staff member $i with a longer name','EMP-$i','teacher',first.counts));
  final large=StaffAttendanceReport(many.fold(const StaffAttendanceCounts(),(n,p)=>n+p.counts),{},many);
  final bytes=await StaffAttendancePrint.build(StaffAttendancePrintReport(large,const AnalyticsPeriod(AnalyticsScope.all,2026,12),'teacher'));
  expect(bytes.take(4),[37,80,68,70]);
  expect(RegExp(r'/Type\s*/Page\b').allMatches(String.fromCharCodes(bytes)).length,greaterThan(1));
 });
}
