import 'package:firebase_auth/firebase_auth.dart';
import 'analytics_period.dart';
import 'school_admin_client.dart';
import 'school_tenant_scope.dart';

class StaffAttendanceCounts {
  const StaffAttendanceCounts({this.present=0,this.absent=0,this.late=0,this.leave=0});
  factory StaffAttendanceCounts.fromMap(Map<String,dynamic> m)=>StaffAttendanceCounts(
    present:(m['present'] as num?)?.toInt()??0,absent:(m['absent'] as num?)?.toInt()??0,
    late:(m['late'] as num?)?.toInt()??0,leave:(m['leave'] as num?)?.toInt()??0);
  final int present,absent,late,leave;
  int get marked=>present+absent+late+leave;
  double? get rate=>marked==0?null:(present+late)/marked;
  StaffAttendanceCounts operator +(StaffAttendanceCounts b)=>StaffAttendanceCounts(
    present:present+b.present,absent:absent+b.absent,late:late+b.late,leave:leave+b.leave);
}
class StaffAttendancePerson {
  const StaffAttendancePerson(this.id,this.name,this.staffNo,this.role,this.counts);
  factory StaffAttendancePerson.fromMap(Map<String,dynamic> m)=>StaffAttendancePerson(
    m['id'] as String,m['name'] as String,m['staffNo'] as String,m['role'] as String,StaffAttendanceCounts.fromMap(m));
  final String id,name,staffNo,role;
  final StaffAttendanceCounts counts;
}
class StaffAttendanceReport {
  const StaffAttendanceReport(this.total,this.days,this.staff);
  final StaffAttendanceCounts total;
  final Map<String,StaffAttendanceCounts> days;
  final List<StaffAttendancePerson> staff;
  Map<String,StaffAttendanceCounts> trend({required bool monthly}){
    final grouped=<String,StaffAttendanceCounts>{};
    for(final entry in days.entries){
      final key=monthly?entry.key.substring(0,7):entry.key;
      grouped[key]=(grouped[key]??const StaffAttendanceCounts())+entry.value;
    }
    return grouped;
  }
}
class StaffAttendanceAnalyticsRepository {
  StaffAttendanceAnalyticsRepository({this.tenant});
  final SchoolTenantScope? tenant;
  final _client=SchoolAdminClient();
  Future<StaffAttendanceReport> load(AnalyticsPeriod period,String role)async{
    final account=FirebaseAuth.instance.currentUser?.uid;
    if(account==null||(tenant!=null&&(tenant!.uid!=account||!SchoolTenantScope.staffAttendanceEnabled)))throw StateError('Sign in again.');
    var total=const StaffAttendanceCounts();
    final days=<String,StaffAttendanceCounts>{},staff=<String,StaffAttendancePerson>{};
    var cursor='';
    for(var page=0;page<400;page++){
      if(FirebaseAuth.instance.currentUser?.uid!=account)throw StateError('School account changed.');
      final result=await _client.request('staffAttendanceAnalytics',{
        'from':period.fromDay,'to':period.toDay,'role':role,'cursor':cursor,
      },tenant?.schoolId);
      if(FirebaseAuth.instance.currentUser?.uid!=account)throw StateError('School account changed.');
      total=total+StaffAttendanceCounts.fromMap(Map<String,dynamic>.from(result['total'] as Map));
      for(final raw in result['days'] as List){
        final m=Map<String,dynamic>.from(raw as Map),date=m['date'] as String;
        if(days.containsKey(date))throw StateError('Duplicate attendance report date. Refresh.');
        days[date]=StaffAttendanceCounts.fromMap(m);
      }
      for(final raw in result['staff'] as List){
        final p=StaffAttendancePerson.fromMap(Map<String,dynamic>.from(raw as Map));
        staff[p.id]=StaffAttendancePerson(p.id,p.name,p.staffNo,p.role,(staff[p.id]?.counts??const StaffAttendanceCounts())+p.counts);
      }
      final next=result['cursor'] as String;
      if(next.isEmpty)return StaffAttendanceReport(total,days,staff.values.toList()..sort((a,b)=>a.name.toLowerCase().compareTo(b.name.toLowerCase())));
      if(next.compareTo(cursor)<=0)throw StateError('Report cursor did not advance.');
      cursor=next;
    }
    throw StateError('Attendance history exceeds the safe reporting limit. Choose a smaller period.');
  }
}
