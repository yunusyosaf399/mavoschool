import 'package:firebase_auth/firebase_auth.dart';
import 'school_admin_client.dart';

/// Online-only self-service. Never consults the legacy staff collection,
/// cached employee information or a client-selected employee identifier.
class TenantTeacherProfile {
  const TenantTeacherProfile({required this.schoolId,required this.accountUid,required this.staffId});
  final String schoolId,accountUid,staffId;
  static const enabled=bool.fromEnvironment('TENANT_TEACHER_PROFILE_UI');
  bool get isCurrent=>FirebaseAuth.instance.currentUser?.uid==accountUid&&FirebaseAuth.instance.currentUser?.emailVerified==true;
  Future<Map<String,dynamic>> load()async{
    if(!enabled||!isCurrent||!RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(schoolId))throw StateError('School profile access unavailable.');
    final result=await SchoolAdminClient().request('teacherProfileMember',{'memberAction':'teacherProfileRead'},schoolId);
    if(!isCurrent)throw StateError('School account changed.');
    return decode(result,staffId:staffId);
  }
  static Map<String,dynamic> decode(Map<String,dynamic> data,{required String staffId}){
    Map<String,dynamic> project(Object? raw,List<String> fields){
      if(raw is! Map)throw const FormatException('Invalid employee information.');
      final result=<String,dynamic>{};
      for(final key in fields){
        if(!raw.containsKey(key))continue;
        final value=raw[key];
        if(value is! String||value.length>20000)throw const FormatException('Invalid employee information.');
        result[key]=value;
      }
      return result;
    }
    final profile=project(data['profile'],const ['fullName','staffNo','designation','joinDate','email','phone','qualification','subjectSpecialization']);
    if(!RegExp(r'^EMP-\d{4}-\d{4}$').hasMatch(staffId)||profile['staffNo']!=staffId)throw StateError('Linked staff identity changed. Sign in again.');
    final contract=project(data['contract'],const ['type','startDate','endDate','details']);
    return {'profile':profile,'contract':contract};
  }
}
