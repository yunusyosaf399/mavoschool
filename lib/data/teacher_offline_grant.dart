import 'package:firebase_auth/firebase_auth.dart';
import 'offline_attendance.dart';

/// A short-lived, encrypted local entitlement for attendance only.
/// This is not a Firebase credential and never authorizes server operations.
class TeacherOfflineGrant {
  const TeacherOfflineGrant({required this.uid,required this.email,required this.schoolId,
    required this.staffId,required this.classId,required this.verifiedAt});
  final String uid,email,schoolId,staffId,classId;
  final DateTime verifiedAt;
  static const validity=Duration(hours:24);
  static const _cacheKey='tenant_teacher_offline_entry_v1';
  static bool _id(Object? value)=>value is String&&RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(value);
  DateTime get expiresAt=>verifiedAt.add(validity);

  static TeacherOfflineGrant? decode(Map<String,dynamic>? value,{required String uid,
    required String email,required bool emailVerified,required DateTime now}){
    if(value==null||!emailVerified||email.isEmpty||value['uid']!=uid||
        value['email']!=email.toLowerCase()||value['role']!='teacher'||
        value['purpose']!='attendance'||!_id(value['schoolId'])||!_id(value['staffId'])||
        !_id(value['classId'])||value['verifiedAt'] is! int)return null;
    final stamp=value['verifiedAt'] as int;
    final age=now.millisecondsSinceEpoch-stamp;
    if(stamp<=0||age<0||age>=validity.inMilliseconds)return null;
    return TeacherOfflineGrant(uid:uid,email:email.toLowerCase(),schoolId:value['schoolId'] as String,
      staffId:value['staffId'] as String,classId:value['classId'] as String,
      verifiedAt:DateTime.fromMillisecondsSinceEpoch(stamp,isUtc:true));
  }

  static Future<TeacherOfflineGrant?> read(String uid)async{
    if(!OfflineAttendance.supported)return null;
    final user=FirebaseAuth.instance.currentUser;
    if(user==null||user.uid!=uid||!user.emailVerified||user.email==null)return null;
    final value=await OfflineAttendance.read(_cacheKey);
    final current=FirebaseAuth.instance.currentUser;
    if(current==null||current.uid!=uid||!current.emailVerified||current.email!=user.email)return null;
    return decode(value,uid:uid,email:current.email!,emailVerified:current.emailVerified,now:DateTime.now());
  }

  /// Call only after a successful authenticated tenant assignment API response.
  static Future<void> remember(String uid,String schoolId,Map<String,dynamic> assignment)async{
    if(!OfflineAttendance.supported)return;
    final user=FirebaseAuth.instance.currentUser;
    if(user==null||user.uid!=uid||!user.emailVerified||user.email==null||
       !_id(schoolId)||!_id(assignment['staffId'])||!_id(assignment['classId'])||assignment['active']!=true)return;
    await OfflineAttendance.write(_cacheKey,{'uid':uid,'email':user.email!.toLowerCase(),
      'role':'teacher','purpose':'attendance','schoolId':schoolId,'staffId':assignment['staffId'],
      'classId':assignment['classId'],'verifiedAt':DateTime.now().millisecondsSinceEpoch},expectedUid:uid);
  }

  static Future<void> invalidate(String uid)async{
    if(OfflineAttendance.supported&&FirebaseAuth.instance.currentUser?.uid==uid){
      await OfflineAttendance.write(_cacheKey,{'invalid':true},expectedUid:uid);
    }
  }
}
