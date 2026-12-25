import 'dart:convert';
import 'dart:typed_data';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;
import 'admission_storage.dart';
import 'school_print_identity.dart';
import 'analytics_period.dart';
import 'school_admin_client.dart';
import 'school_tenant_scope.dart';

/// Explicit online-only read path; never uses legacy repositories or disk cache.
class TenantFinanceMember {
  const TenantFinanceMember({required this.schoolId,required this.accountUid,required this.role});
  final String schoolId,accountUid,role;
  bool get isCurrent=>FirebaseAuth.instance.currentUser?.uid==accountUid;
  Future<Map<String,dynamic>> _request(String action,[String? studentId,String? noticeId])async{
    if(!SchoolTenantScope.financeEnabled||!SchoolTenantScope.financeMemberEnabled||
      !isCurrent||schoolId.isEmpty||schoolId.contains('/')||
      !(role=='parent'&&['financeParentChildren','financeParentFees','financeParentConcessions','financeParentConcessionPrint'].contains(action)||
        role=='teacher'&&SchoolTenantScope.salaryEnabled&&action=='financeTeacherSalary')){
      throw StateError('School finance access unavailable.');
    }
    if(['financeParentConcessions','financeParentConcessionPrint'].contains(action)&&!SchoolTenantScope.feeAdjustmentsEnabled)throw StateError('Fee concessions are unavailable.');
    final data=await SchoolAdminClient().request('financeMember',{
      'memberRole':role,'memberAction':action,if(studentId!=null)'studentId':studentId,if(noticeId!=null)'noticeId':noticeId,
    },schoolId);
    if(!isCurrent)throw StateError('School account changed.');
    return data;
  }
  Future<Map<String,dynamic>> children()=>_request('financeParentChildren');
  Future<Map<String,dynamic>> fees(String studentId)=>_request('financeParentFees',studentId);
  Future<Map<String,dynamic>> concessions(String studentId)=>_request('financeParentConcessions',studentId);
  Future<Map<String,dynamic>> salary()=>_request('financeTeacherSalary');
  Future<TenantConcessionDocument> concessionDocument(String studentId,String noticeId)async=>
    TenantConcessionDocument.fromData(await _request('financeParentConcessionPrint',studentId,noticeId),studentId:studentId,noticeId:noticeId);

  Future<Uint8List?> concessionLogo(TenantConcessionDocument document)async{
    if(!isCurrent||role!='parent'||!SchoolTenantScope.financeEnabled||!SchoolTenantScope.financeMemberEnabled||!SchoolTenantScope.feeAdjustmentsEnabled)throw StateError('School concession access unavailable.');
    if(document.logoVersion.isEmpty)return null;
    final base=Uri.tryParse(AdmissionStorage.tenantWorkerUrl.trim());
    if(base==null||base.scheme!='https'||base.host.isEmpty||base.userInfo.isNotEmpty)throw StateError('Configure the private school storage before printing this letter.');
    final token=await FirebaseAuth.instance.currentUser?.getIdToken();
    if(!isCurrent||token==null||token.isEmpty)throw StateError('School session changed.');
    final request=http.Request('GET',base.replace(path:'/v1/branding/concession-logo',queryParameters:{
      'schoolId':schoolId,'studentId':document.row['studentId'] as String,
      'noticeId':document.row['id'] as String,'version':document.logoVersion,
    },fragment:null))..followRedirects=false..headers['Authorization']='Bearer $token';
    final response=await http.Response.fromStream(await request.send().timeout(const Duration(seconds:25))).timeout(const Duration(seconds:25));
    if(!isCurrent)throw StateError('School session changed.');
    if(response.statusCode!=200||response.headers['content-type']!='image/png'||response.bodyBytes.length<33||response.bodyBytes.length>1048576)throw StateError('School logo unavailable. Reopen the approval letter.');
    return response.bodyBytes;
  }
}

/// Data returned by the exact-document endpoint. No legacy identity fallback.
class TenantConcessionDocument {
  const TenantConcessionDocument._(this.row,this.branding,this.logoVersion,this._identityData);
  final Map<String,dynamic> row;
  final RegisteredPrintIdentity branding;
  final String logoVersion;
  final Map<String,dynamic> _identityData;
  factory TenantConcessionDocument.fromData(Map<String,dynamic> data,{required String studentId,required String noticeId}){
    final row=Map<String,dynamic>.from(data['row'] as Map);
    final identity=Map<String,dynamic>.from(data['branding'] as Map);
    final version=data['logoVersion'];
    if(row['id']!=noticeId||row['studentId']!=studentId||version is! String||
      version.isNotEmpty&&!RegExp(r'^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}

/// Match the original payroll history: paid bills follow the period, but
/// outstanding balances remain visible regardless of age. Filter a single
/// verified response locally, rather than fetching again on period changes.
List<Map<String,dynamic>> tenantSalaryRowsForPeriod(
  Iterable<Map<String,dynamic>> rows,AnalyticsPeriod period,
)=>rows.where((r)=>r['status']!='paid'||period.includesMonth((r['month']??'').toString())).toList();
).hasMatch(version)){
      throw StateError('Approval notice identity changed.');
    }
    return TenantConcessionDocument._(Map.unmodifiable(row),RegisteredPrintIdentity.fromData(identity),version,Map.unmodifiable(identity));
  }
  bool matches(TenantConcessionDocument other)=>logoVersion==other.logoVersion&&
    jsonEncode(row)==jsonEncode(other.row)&&jsonEncode(_identityData)==jsonEncode(other._identityData);
}

/// Match the original payroll history: paid bills follow the period, but
/// outstanding balances remain visible regardless of age. Filter a single
/// verified response locally, rather than fetching again on period changes.
List<Map<String,dynamic>> tenantSalaryRowsForPeriod(
  Iterable<Map<String,dynamic>> rows,AnalyticsPeriod period,
)=>rows.where((r)=>r['status']!='paid'||period.includesMonth((r['month']??'').toString())).toList();
