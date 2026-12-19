import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/staff_attendance_analytics.dart';
void main(){
 test('rate includes late and leave in marked denominator and excludes missing marks',(){
   final c=const StaffAttendanceCounts(present:7,late:1,leave:1,absent:1);
   expect(c.marked,10);expect(c.rate,0.8);
   expect(const StaffAttendanceCounts().rate,isNull);
   expect((c+const StaffAttendanceCounts(present:2)).marked,12);
 });
 test('monthly trend is weighted by marked staff-days, not average daily percentages',(){
   final r=StaffAttendanceReport(const StaffAttendanceCounts(),{
     '2026-12-01':const StaffAttendanceCounts(present:1),
     '2026-12-02':const StaffAttendanceCounts(present:1,absent:8),
   },[]);
   expect(r.trend(monthly:true)['2026-12']!.rate,0.2);
   expect(r.trend(monthly:false).length,2);
 });
}
