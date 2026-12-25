import 'package:firebase_auth/firebase_auth.dart';
import 'analytics_period.dart';
import 'school_admin_client.dart';
import 'school_tenant_scope.dart';

/// Explicit online-only read path; never uses legacy repositories or disk cache.
class TenantFinanceMember {
  const TenantFinanceMember({required this.schoolId,required this.accountUid,required this.role});
  final String schoolId,accountUid,role;
  bool get isCurrent=>FirebaseAuth.instance.currentUser?.uid==accountUid;
  Future<Map<String,dynamic>> _request(String action,[String? studentId])async{
    if(!SchoolTenantScope.financeEnabled||!SchoolTenantScope.financeMemberEnabled||
      !isCurrent||schoolId.isEmpty||schoolId.contains('/')||
      !(role=='parent'&&['financeParentChildren','financeParentFees','financeParentConcessions'].contains(action)||
        role=='teacher'&&SchoolTenantScope.salaryEnabled&&action=='financeTeacherSalary')){
      throw StateError('School finance access unavailable.');
    }
    if(action=='financeParentConcessions'&&!SchoolTenantScope.feeAdjustmentsEnabled)throw StateError('Fee concessions are unavailable.');
    final data=await SchoolAdminClient().request('financeMember',{
      'memberRole':role,'memberAction':action,if(studentId!=null)'studentId':studentId,
    },schoolId);
    if(!isCurrent)throw StateError('School account changed.');
    return data;
  }
  Future<Map<String,dynamic>> children()=>_request('financeParentChildren');
  Future<Map<String,dynamic>> fees(String studentId)=>_request('financeParentFees',studentId);
  Future<Map<String,dynamic>> concessions(String studentId)=>_request('financeParentConcessions',studentId);
  Future<Map<String,dynamic>> salary()=>_request('financeTeacherSalary');
}

/// Match the original payroll history: paid bills follow the period, but
/// outstanding balances remain visible regardless of age. Filter a single
/// verified response locally, rather than fetching again on period changes.
List<Map<String,dynamic>> tenantSalaryRowsForPeriod(
  Iterable<Map<String,dynamic>> rows,AnalyticsPeriod period,
)=>rows.where((r)=>r['status']!='paid'||period.includesMonth((r['month']??'').toString())).toList();
