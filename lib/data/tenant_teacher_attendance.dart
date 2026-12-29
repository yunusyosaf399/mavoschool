import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/services.dart';

import 'offline_attendance.dart';
import 'school_admin_client.dart';
import 'school_tenant_scope.dart';
import 'teacher_offline_grant.dart';

typedef TeacherAttendanceTransport = Future<Map<String,dynamic>> Function(
  String action,Map<String,dynamic> values,String schoolId);

/// Injectable storage boundary. The native journal is not a disposable cache.
abstract class TenantAttendanceStorage {
  Future<Map<String,dynamic>?> readCache(String key);
  Future<void> writeCache(String key,Map<String,dynamic> value);
  Future<Map<String,dynamic>?> readOutbox();
  Future<void> writeOutbox(Map<String,dynamic> value);
}

class AndroidTenantAttendanceStorage implements TenantAttendanceStorage {
  AndroidTenantAttendanceStorage({required this.schoolId,required this.uid});
  final String schoolId,uid;
  static const _channel=MethodChannel('suffah/attendance_offline');
  void _verify(){
    if(!OfflineAttendance.supported)throw UnsupportedError('Offline attendance requires Android.');
    if(FirebaseAuth.instance.currentUser?.uid!=uid)throw StateError('School account changed.');
  }
  String _key(String key)=>'tenant_attendance_${schoolId.length}_${schoolId}_$key';
  @override
  Future<Map<String,dynamic>?> readCache(String key)async{
    _verify();
    final value=await OfflineAttendance.read(_key(key));
    _verify();
    return value;
  }
  @override
  Future<void> writeCache(String key,Map<String,dynamic> value)async{
    _verify();
    await OfflineAttendance.write(_key(key),value,expectedUid:uid);
    _verify();
  }
  @override
  Future<Map<String,dynamic>?> readOutbox()async{
    _verify();
    final raw=await _channel.invokeMethod<String>('readTenantAttendanceOutbox',{'uid':uid,'schoolId':schoolId});
    _verify();
    return raw==null?null:Map<String,dynamic>.from(jsonDecode(raw) as Map);
  }
  @override
  Future<void> writeOutbox(Map<String,dynamic> value)async{
    _verify();
    final ok=await _channel.invokeMethod<bool>('writeTenantAttendanceOutbox',{'uid':uid,'schoolId':schoolId,'data':jsonEncode(value)});
    _verify();
    if(ok!=true)throw StateError('Attendance could not be saved locally.');
  }
}

class TenantTeacherAttendance {
  TenantTeacherAttendance({required this.schoolId,required this.accountUid,
    TenantAttendanceStorage? storage,TeacherAttendanceTransport? transport,String? Function()? currentUid})
    : _storage=storage??AndroidTenantAttendanceStorage(schoolId:schoolId,uid:accountUid),
      _offlineAvailable=storage!=null||OfflineAttendance.supported,
      _realSession=storage==null&&transport==null&&currentUid==null,
      _transport=transport??_serverRequest,
      _currentUid=currentUid??(()=>FirebaseAuth.instance.currentUser?.uid){
    if(!_id(schoolId)||accountUid.isEmpty)throw ArgumentError('Invalid school session.');
  }

  final String schoolId,accountUid;
  final TenantAttendanceStorage _storage;
  final bool _offlineAvailable,_realSession;
  bool get offlineAvailable=>_offlineAvailable;
  static bool connectivityFailure(Object error)=>error is SchoolAdminNetworkError||error is TimeoutException||error is FirebaseAuthException&&error.code=='network-request-failed';
  final TeacherAttendanceTransport _transport;
  final String? Function() _currentUid;
  static const enabled=bool.fromEnvironment('TENANT_TEACHER_ATTENDANCE_UI');
  static const statuses={'present','absent','late','leave','unmarked'};
  static final _tails=<String,Future<void>>{};
  static bool _id(Object? value)=>value is String&&RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(value);
  static bool _date(String value){
    final parsed=DateTime.tryParse(value);
    return RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)&&parsed!=null&&parsed.toIso8601String().substring(0,10)==value;
  }
  static Future<Map<String,dynamic>> _serverRequest(String action,Map<String,dynamic> values,String school)async{
    if(!enabled||!SchoolTenantScope.attendanceEnabled)throw StateError('Teacher attendance is not enabled.');
    return SchoolAdminClient().request('attendanceMember',{...values,'memberAction':action},school);
  }
  void _verify(){
    if(_currentUid()!=accountUid)throw StateError('School account changed.');
  }
  Future<T> _serial<T>(Future<T> Function() work){
    final key=jsonEncode([accountUid,schoolId]);
    final previous=_tails[key]??Future<void>.value();
    final result=previous.then((_)async{_verify();return work();});
    final tail=result.then<void>((_){},onError:(Object _,StackTrace __){});
    _tails[key]=tail;
    unawaited(tail.then((_) {if(identical(_tails[key],tail))_tails.remove(key);}));
    return result;
  }
  Future<Map<String,dynamic>> _request(String action,Map<String,dynamic> values)async{
    _verify();
    final data=await _transport(action,values,schoolId);
    _verify();
    return data;
  }
  Map<String,dynamic> _map(Object? value){
    if(value is! Map)throw const FormatException('Invalid attendance record.');
    return Map<String,dynamic>.from(value);
  }
  Map<String,dynamic>? _assignment(Object? value){
    if(value==null)return null;
    final row=_map(value);
    if(!_id(row['classId'])||!_id(row['staffId'])||row['active']!=true)throw const FormatException('Invalid attendance assignment.');
    return row;
  }
  Map<String,String> _marks(Object? value){
    final map=_map(value);
    if(map.entries.any((e)=>!_id(e.key)||!statuses.contains(e.value)))throw const FormatException('Invalid attendance marks.');
    return Map<String,String>.from(map);
  }
  Map<String,dynamic> _register(Map<String,dynamic> value,String classId,String date){
    final assignment=_assignment(value['assignment']);
    final students=value['students'];
    if(assignment?['classId']!=classId||value['date']!=date||students is! List||students.length>1000)throw const FormatException('Invalid attendance register.');
    final ids=<String>{};
    final rows=<Map<String,dynamic>>[];
    for(final item in students){
      final row=_map(item);
      final id=row['id'];
      if(!_id(id)||row['classId']!=classId||!ids.add(id as String))throw const FormatException('Invalid attendance roster.');
      rows.add({for(final key in ['id','name','rollNo','guardianName','classId'])key:row[key]});
    }
    final marks=_marks(value['marks']);
    if(!ids.containsAll(marks.keys))throw const FormatException('Invalid attendance register marks.');
    return {'assignment':assignment,'date':date,'students':rows,'marks':marks};
  }
  String _registerKey(String classId,String date){
    if(!_id(classId)||!_date(date))throw ArgumentError('Invalid attendance register.');
    return 'register_${classId}_$date';
  }
  Future<void> _cache(String key,Map<String,dynamic> value)async{
    _verify();
    await _storage.writeCache(key,value);
    _verify();
  }
  /// Online authorization is always explicit. Only the server may replace
  /// the verified assignment. No automatic fallback on permission errors.
  Future<Map<String,dynamic>?> loadAssignment()async{
    try{
      final result=await _request('attendanceTeacherAssignment',{});
      final assignment=_assignment(result['assignment']);
      if(_offlineAvailable)await _cache('assignment',{'assignment':assignment});
      if(_realSession&&_offlineAvailable){
        if(assignment==null)await TeacherOfflineGrant.invalidate(accountUid);
        else await TeacherOfflineGrant.remember(accountUid,schoolId,assignment);
      }
      return assignment;
    }catch(error){
      if(_realSession&&_offlineAvailable&&!connectivityFailure(error)){
        try{await TeacherOfflineGrant.invalidate(accountUid);}catch(_){}
      }
      rethrow;
    }
  }
  Future<Map<String,dynamic>?> assignmentForDisplay()async{
    try{return await loadAssignment();}
    catch(error){if(!_offlineAvailable||!connectivityFailure(error))rethrow;return cachedAssignment();}
  }
  Future<Map<String,dynamic>?> cachedAssignment()async{
    _verify();
    final cache=await _storage.readCache('assignment');
    _verify();
    return cache==null?null:_assignment(cache['assignment']);
  }
  Future<Map<String,dynamic>> loadRegister(String classId,String date)async{
    final key=_registerKey(classId,date);
    final data=_register(await _request('attendanceTeacherRegister',{'classId':classId,'date':date}),classId,date);
    if(_offlineAvailable){
      await _cache('assignment',{'assignment':data['assignment']});
      await _cache(key,data);
    }
    return data;
  }
  /// The caller must choose offline mode only for connectivity failures.
  Future<Map<String,dynamic>?> cachedRegister(String classId,String date)async{
    final key=_registerKey(classId,date);
    final assignment=await cachedAssignment();
    if(assignment?['classId']!=classId)return null;
    final value=await _storage.readCache(key);
    _verify();
    if(value==null||value['invalid']==true)return null;
    final register=_register(value,classId,date);
    if((register['assignment'] as Map)['staffId']!=assignment?['staffId'])return null;
    return register;
  }
  Future<List<Map<String,dynamic>>> _jobs()async{
    _verify();
    final data=await _storage.readOutbox();
    _verify();
    if(data==null)return [];
    if(data['schoolId']!=schoolId||data['uid']!=accountUid||data['jobs'] is! List)throw const FormatException('Invalid attendance journal.');
    final jobs=(data['jobs'] as List).map(_map).toList();
    if(jobs.length>100)throw const FormatException('Attendance journal exceeds safe limit.');
    return jobs;
  }
  Future<void> _saveJobs(List<Map<String,dynamic>> jobs)async{
    _verify();
    await _storage.writeOutbox({'schoolId':schoolId,'uid':accountUid,'jobs':jobs});
    _verify();
  }
  Future<int> pendingCount()=>_offlineAvailable?_serial(()async=>(await _jobs()).length):Future.value(0);
  Future<Map<String,String>> pendingMarks(String classId,String date)=>_offlineAvailable?_serial(()async{
    final jobs=await _jobs();
    return {for(final job in jobs)if(job['classId']==classId&&job['date']==date)..._marks(job['changes'])};
  }):Future.value(<String,String>{});
  Future<({Map<String,dynamic> register,bool offline,Map<String,String> pending})> registerForDisplay(String classId,String date)async{
    Map<String,dynamic> data;
    var offline=false;
    try{data=await loadRegister(classId,date);}
    catch(error){
      if(!_offlineAvailable||!connectivityFailure(error))rethrow;
      final cached=await cachedRegister(classId,date);
      if(cached==null)throw StateError('Connect once to download this attendance register.');
      data=cached;offline=true;
    }
    final pending=await pendingMarks(classId,date);
    return (register:data,offline:offline,pending:pending);
  }
  /// Reports contain only confirmed server marks, never queued edits.
  Future<({List<Map<String,dynamic>> rows,bool offline})> reportForDisplay(
    String classId,String referenceDate,{required String period,required int year,required int month})async{
    if(!_id(classId)||!_date(referenceDate)||!['recent','month','year','all'].contains(period)||year<2000||year>2100||month<1||month>12)throw ArgumentError('Invalid attendance report period.');
    final key='report_${classId}_${period}_${referenceDate}_${year}_$month';
    List<Map<String,dynamic>> decode(Map<String,dynamic> data){
      final assignment=_assignment(data['assignment']);
      final raw=data['rows'];
      if(assignment?['classId']!=classId||raw is! List||raw.length>400)throw const FormatException('Invalid attendance report.');
      final dates=<String>{};
      final rows=<Map<String,dynamic>>[];
      for(final item in raw){
        final row=_map(item),date=row['date'];
        if(date is! String||!_date(date)||!dates.add(date))throw const FormatException('Invalid report date.');
        final numbers=<String,int>{};
        for(final name in ['total','present','absent','late','leave']){
          final value=row[name];
          if(value is! int||value<0||value>1000)throw const FormatException('Invalid attendance report total.');
          numbers[name]=value;
        }
        if(numbers['present']!+numbers['absent']!+numbers['late']!+numbers['leave']!>numbers['total']!)throw const FormatException('Inconsistent report totals.');
        rows.add({'date':date,...numbers});
      }
      return rows..sort((a,b)=>(a['date'] as String).compareTo(b['date'] as String));
    }
    try{
      final data=await _request('attendanceTeacherReport',{'classId':classId,'referenceDate':referenceDate,'period':period,'year':year,'month':month});
      final rows=decode(data);
      if(_offlineAvailable){
        await _cache('assignment',{'assignment':data['assignment']});
        await _cache(key,{'assignment':data['assignment'],'rows':rows});
      }
      return (rows:rows,offline:false);
    }catch(error){
      if(!_offlineAvailable||!connectivityFailure(error))rethrow;
      final assignment=await cachedAssignment();
      final data=await _storage.readCache(key);
      _verify();
      if(data==null||assignment?['classId']!=classId||_assignment(data['assignment'])?['staffId']!=assignment?['staffId'])throw StateError('Connect once to download this attendance report.');
      return (rows:decode(data),offline:true);
    }
  }
  Future<void> saveOnline(String classId,String date,Map<String,String> changes,Map<String,String> expected)async{
    _registerKey(classId,date);
    final proposed=_marks(changes),before=_marks(expected);
    if(proposed.isEmpty||proposed.length>240||before.length!=proposed.length||!before.keys.toSet().containsAll(proposed.keys))throw ArgumentError('Invalid attendance changes.');
    final result=await _request('attendanceTeacherSave',{'classId':classId,'date':date,'changes':proposed,'expected':before});
    final saved=result['saved'];
    if(saved is! int||saved<0||saved>proposed.length)throw const FormatException('Invalid attendance save response.');
  }
  /// Persist only changed marks and the original verified server values.
  /// A pending register cannot be overwritten by a second local edit.
  Future<int> queue(String classId,String date,Map<String,String> changes,{Map<String,String>? expected})=>_serial(()async{
    final register=await cachedRegister(classId,date);
    if(register==null)throw StateError('Download this attendance register before working offline.');
    final original=_marks(register['marks']);
    final roster=(register['students'] as List).map((row)=>(row as Map)['id']).toSet();
    final requested=_marks(changes);
    if(expected!=null){
      final before=_marks(expected);
      if(before.length!=requested.length||requested.keys.any((id)=>before[id]!=(original[id]??'unmarked')))throw StateError('The downloaded register changed. Reload attendance before saving.');
    }
    if(!roster.containsAll(requested.keys))throw StateError('Student is not in the saved class roster.');
    final diff={for(final e in requested.entries)if((original[e.key]??'unmarked')!=e.value)e.key:e.value};
    if(diff.isEmpty)return 0;
    if(diff.length>240)throw ArgumentError('Save at most 240 changed marks at a time.');
    final jobs=await _jobs();
    if(jobs.any((j)=>j['classId']==classId&&j['date']==date))throw StateError('This register already has unsent changes. Synchronize before editing again.');
    if(jobs.length>=100)throw StateError('Attendance queue is full. Synchronize before saving more records.');
    jobs.add({'classId':classId,'date':date,'changes':diff,'expected':{for(final id in diff.keys)id:original[id]??'unmarked'}});
    await _saveJobs(jobs);
    return diff.length;
  });
  /// Preserve all unsent work on network, permission or conflict errors.
  /// Remove a job only after the tenant API confirms the write.
  Future<int> syncPending()=>_serial(()async{
    final jobs=await _jobs();
    var uploaded=0;
    while(jobs.isNotEmpty){
      final job=jobs.first;
      final classId=job['classId'],date=job['date'];
      if(classId is! String||date is! String)throw const FormatException('Invalid queued attendance register.');
      _registerKey(classId,date);
      final changes=_marks(job['changes']),expected=_marks(job['expected']);
      if(changes.isEmpty||changes.length>240||changes.length!=expected.length||!expected.keys.toSet().containsAll(changes.keys))throw const FormatException('Invalid queued attendance changes.');
      final result=await _request('attendanceTeacherSave',{'classId':classId,'date':date,'changes':changes,'expected':expected});
      final saved=result['saved'];
      if(saved is! int||saved<0||saved>changes.length)throw const FormatException('Invalid attendance save response.');
      // A stale pre-upload register must not become the base of another edit.
      await _cache(_registerKey(classId,date),{'invalid':true});
      jobs.removeAt(0);
      await _saveJobs(jobs);
      uploaded+=changes.length;
    }
    return uploaded;
  });
}
