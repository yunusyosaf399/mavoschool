import 'package:firebase_auth/firebase_auth.dart';
import 'analytics_period.dart';
import 'school_admin_client.dart';
import 'school_tenant_scope.dart';

/// Aggregate-only, online teacher analytics. No legacy or disk-cache fallback.
class TenantTeacherAnalytics {
  const TenantTeacherAnalytics({required this.schoolId,required this.accountUid});
  final String schoolId,accountUid;
  static const enabled=bool.fromEnvironment('TENANT_TEACHER_ANALYTICS_UI');
  bool get isCurrent=>FirebaseAuth.instance.currentUser?.uid==accountUid&&FirebaseAuth.instance.currentUser?.emailVerified==true;
  static Map<String,dynamic> periodRequest(AnalyticsPeriod period)=> {
    'memberAction':'teacherAnalyticsRead',
    if(period.fromDay!=null)'fromDay':period.fromDay,
    if(period.toDay!=null)'toDay':period.toDay,
  };
  Future<Map<String,dynamic>> load(AnalyticsPeriod period)async{
    if(!enabled||!SchoolTenantScope.examsEnabled||!SchoolTenantScope.examMemberEnabled||!isCurrent)throw StateError('School analytics access unavailable.');
    final result=await SchoolAdminClient().request('teacherAnalyticsMember',periodRequest(period),schoolId);
    if(!isCurrent)throw StateError('School account changed.');
    return result;
  }
}
