import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/services.dart';

import 'offline_attendance.dart';
import 'tenant_teacher_classwork.dart';
import 'tenant_teacher_attendance.dart';

typedef OfflineClassworkTransport = Future<Map<String,dynamic>> Function(
  String action,Map<String,dynamic> values);

/// Separate cache namespace and durable native journal. Neither is used by
/// the legacy root-collection academic uploader.
class AndroidTenantClassworkStorage implements TenantAttendanceStorage {
  AndroidTenantClassworkStorage({required this.schoolId,required this.uid});
  final String schoolId,uid;
  static const _channel=MethodChannel('suffah/attendance_offline');
  void _verify(){
    if(!OfflineAttendance.supported)throw UnsupportedError('Offline classwork marks require Android.');
    if(FirebaseAuth.instance.currentUser?.uid!=uid)throw StateError('School session changed.');
  }
  String _key(String key)=>'tenant_classwork_${schoolId.length}_${schoolId}_$key';
  @override
  Future<Map<String,dynamic>?> readCache(String key)async{
    _verify();
    final data=await OfflineAttendance.read(_key(key));
    _verify();
    return data;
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
    final raw=await _channel.invokeMethod<String>('readTenantClassworkOutbox',{'uid':uid,'schoolId':schoolId});
    _verify();
    return raw==null?null:Map<String,dynamic>.from(jsonDecode(raw) as Map);
  }
  @override
  Future<void> writeOutbox(Map<String,dynamic> value)async{
    _verify();
    final ok=await _channel.invokeMethod<bool>('writeTenantClassworkOutbox',{'uid':uid,'schoolId':schoolId,'data':jsonEncode(value)});
    _verify();
    if(ok!=true)throw StateError('Classwork marks could not be saved locally.');
  }
}

class TenantOfflineClasswork {
  TenantOfflineClasswork({required this.member,TenantAttendanceStorage? storage,
    OfflineClassworkTransport? transport,String? Function()? currentUid,DateTime Function()? clock})
    : _storage=storage??AndroidTenantClassworkStorage(schoolId:member.schoolId,uid:member.accountUid),
      _transport=transport??((action,values)=>member.request(action,values)),
      _currentUid=currentUid??(()=>FirebaseAuth.instance.currentUser?.uid),
      _clock=clock??DateTime.now,
      offlineAvailable=storage!=null||OfflineAttendance.supported{
    if(!_schoolId(member.schoolId)||member.accountUid.isEmpty)throw ArgumentError('Invalid teacher classwork session.');
  }
  final TenantTeacherClasswork member;
  final TenantAttendanceStorage _storage;
  final OfflineClassworkTransport _transport;
  final String? Function() _currentUid;
  final DateTime Function() _clock;
  final bool offlineAvailable;
  static const enabled=bool.fromEnvironment('TENANT_OFFLINE_CLASSWORK_UI');
  static const cacheValidity=Duration(hours:24);
  static final _tails=<String,Future<void>>{};
  static bool _schoolId(Object? v)=>v is String&&RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(v);
  static bool _id(Object? v)=>v is String&&RegExp(r'^[A-Za-z0-9_-]{1,250}$').hasMatch(v);
  static bool _version(Object? v)=>v is String&&RegExp(r'^[a-f0-9]{64}$').hasMatch(v);
  void _verify(){
    if(_currentUid()!=member.accountUid)throw StateError('School session changed.');
  }
  Future<T> _serial<T>(Future<T> Function() work){
    final key=jsonEncode([member.accountUid,member.schoolId]);
    final previous=_tails[key]??Future<void>.value();
    final result=previous.then((_)async{_verify();return work();});
    final tail=result.then<void>((_){},onError:(Object _,StackTrace __){});
    _tails[key]=tail;
    unawaited(tail.then((_){if(identical(_tails[key],tail))_tails.remove(key);}));
    return result;
  }
  Future<Map<String,dynamic>> _request(String action,Map<String,dynamic> values)async{
    _verify();
    final result=await _transport(action,values);
    _verify();
    return result;
  }
  Map<String,dynamic> _map(Object? v){
    if(v is! Map)throw const FormatException('Invalid classwork data.');
    return Map<String,dynamic>.from(v);
  }
  double _score(Object? v,double max){
    if(v is! num||!v.isFinite||v<0||v>max)throw const FormatException('Invalid classwork score.');
    return v.toDouble();
  }
  double _maximum(Object? v){
    if(v is! num||!v.isFinite||v<=0||v>1000)throw const FormatException('Invalid maximum marks.');
    return v.toDouble();
  }
  static bool _studentId(Object? v)=>v is String&&RegExp(r'^ST-\d{4}-\d{4}$').hasMatch(v);
  Map<String,dynamic> _decodeRegister(String workId,Map<String,dynamic> data){
    final work=_map(data['work']),raw=data['roster'],scores=_map(data['scores']);
    if(!_id(workId)||!_id(work['classId'])||!_version(work['offlineVersion'])||
       !['homework','assignment','activity'].contains(work['kind'])||work['active'] is! bool||
       data['configured'] is! bool||raw is! List||raw.length>1000)throw const FormatException('Invalid classwork register.');
    final configured=data['configured']==true;
    final max=configured?_maximum(data['maximum']):null;
    if(!configured&&(data['maximum']!=null||scores.isNotEmpty))throw const FormatException('Invalid grading settings.');
    final ids=<String>{};
    final roster=<Map<String,dynamic>>[];
    for(final item in raw){
      final row=_map(item),id=row['id'];
      if(!_studentId(id)||!ids.add(id as String))throw const FormatException('Invalid classwork roster.');
      roster.add({'id':id,for(final k in ['fullName','guardianName','rollNo','admissionNo'])k:(row[k]??'').toString()});
    }
    if(!ids.containsAll(scores.keys))throw const FormatException('Invalid saved classwork scores.');
    final confirmed=<String,dynamic>{};
    for(final e in scores.entries){
      final row=_map(e.value);
      if(max==null||row['maximum']!=max)throw const FormatException('Inconsistent maximum marks.');
      confirmed[e.key]={'score':_score(row['score'],max),'maximum':max};
    }
    return {'work':work,'roster':roster,'scores':confirmed,'configured':configured,'maximum':max};
  }
  bool _fresh(Map<String,dynamic> data){
    final at=data['verifiedAt'];
    if(at is! int)return false;
    final age=_clock().millisecondsSinceEpoch-at;
    return age>=0&&age<cacheValidity.inMilliseconds;
  }
  Future<void> _cache(String key,Map<String,dynamic> data)async{
    _verify();
    await _storage.writeCache(key,{...data,'verifiedAt':_clock().millisecondsSinceEpoch});
    _verify();
  }
  Future<Map<String,dynamic>?> _cached(String key)async{
    _verify();
    final data=await _storage.readCache(key);
    _verify();
    return data!=null&&data['invalid']!=true&&_fresh(data)?data:null;
  }
  List<Map<String,dynamic>> _decodeList(Object? raw){
    if(raw is! List||raw.length>1000)throw const FormatException('Invalid classwork list.');
    final ids=<String>{};
    return raw.map((item){
      final row=_map(item);
      final id=row['id'];
      if(!_id(id)||!ids.add(id as String)||!_id(row['classId'])||row['active']!=true||!['homework','assignment','activity'].contains(row['kind']))throw const FormatException('Invalid classwork list entry.');
      return row;
    }).toList();
  }
  Future<({List<Map<String,dynamic>> items,bool offline})> listForDisplay()=>_serial(()async{
    try{
      final data=await _request('classworkTeacherList',{});
      final items=_decodeList(data['items']);
      if(offlineAvailable)await _cache('list',{'items':items});
      return (items:items,offline:false);
    }catch(error){
      if(!offlineAvailable)rethrow;
      if(!TenantTeacherAttendance.connectivityFailure(error)){
        await _cache('list',{'invalid':true});
        rethrow;
      }
      final data=await _cached('list');
      if(data==null)throw StateError('Connect to download your classworks first.');
      return (items:_decodeList(data['items']),offline:true);
    }
  });
  String _key(String workId){
    if(!_id(workId))throw ArgumentError('Invalid classwork ID.');
    return 'register_$workId';
  }
  Future<Map<String,dynamic>?> _cachedRegister(String workId)async{
    final data=await _cached(_key(workId));
    if(data==null)return null;
    return _decodeRegister(workId,data);
  }
  Future<List<Map<String,dynamic>>> _jobs()async{
    _verify();
    final raw=await _storage.readOutbox();
    _verify();
    if(raw==null)return [];
    if(raw['uid']!=member.accountUid||raw['schoolId']!=member.schoolId||raw['kind']!='classwork'||raw['jobs'] is! List)throw const FormatException('Invalid classwork journal.');
    final jobs=(raw['jobs'] as List).map(_map).toList();
    if(jobs.length>100)throw const FormatException('Classwork journal exceeds safe limit.');
    return jobs;
  }
  Future<void> _saveJobs(List<Map<String,dynamic>> jobs)async{
    _verify();
    await _storage.writeOutbox({'uid':member.accountUid,'schoolId':member.schoolId,'kind':'classwork','jobs':jobs});
    _verify();
  }
  Future<int> pendingCount()=>offlineAvailable?_serial(()async=>(await _jobs()).length):Future.value(0);
  Map<String,Map<String,dynamic>> _pending(List<Map<String,dynamic>> jobs,String workId){
    final result=<String,Map<String,dynamic>>{};
    for(final job in jobs.where((j)=>j['workId']==workId)){
      final scores=_map(job['scores']),max=_maximum(job['maximum']);
      for(final e in scores.entries){
        if(!_studentId(e.key)||result.containsKey(e.key))throw const FormatException('Inconsistent queued classwork marks.');
        result[e.key]={'score':_score(e.value,max),'maximum':max};
      }
    }
    return result;
  }
  Future<({Map<String,dynamic> register,bool offline,Map<String,Map<String,dynamic>> pending})> registerForDisplay(String workId)=>_serial(()async{
    final key=_key(workId);
    Map<String,dynamic> register;
    var offline=false;
    try{
      register=_decodeRegister(workId,await _request('classworkTeacherRegister',{'workId':workId}));
      if(offlineAvailable)await _cache(key,register);
    }catch(error){
      if(!offlineAvailable)rethrow;
      if(!TenantTeacherAttendance.connectivityFailure(error)){
        await _cache(key,{'invalid':true});
        rethrow;
      }
      final cached=await _cachedRegister(workId);
      if(cached==null)throw StateError('Download this classwork register online first.');
      final list=await _cached('list');
      if(list==null||!_decodeList(list['items']).any((p)=>p['id']==workId))throw StateError('Classwork assignment must be verified online.');
      register=cached;
      offline=true;
    }
    final pending=offlineAvailable?_pending(await _jobs(),workId):<String,Map<String,dynamic>>{};
    return (register:register,offline:offline,pending:pending);
  });
  /// Preserve the original maximum and only new scores. A second draft
  /// for the same work must wait for the first one to be confirmed.
  Future<int> queue(String workId,String displayedVersion,double maximum,Map<String,double> scores)=>_serial(()async{
    if(!offlineAvailable)throw UnsupportedError('Offline classwork marks require Android.');
    final register=await _cachedRegister(workId);
    if(register==null)throw StateError('Refresh the classwork register first.');
    final work=_map(register['work']),existing=_map(register['scores']),max=_maximum(maximum);
    if(work['active']!=true||work['offlineVersion']!=displayedVersion)throw StateError('Classwork is archived or has changed.');
    if(register['configured']==true&&register['maximum']!=max)throw StateError('Maximum marks changed. Reload the register.');
    final roster=(register['roster'] as List).map((r)=>(r as Map)['id']).toSet();
    final jobs=await _jobs();
    if(jobs.any((j)=>j['workId']==workId))throw StateError('Synchronize the existing queued classwork before editing again.');
    final fresh=<String,double>{};
    for(final e in scores.entries){
      if(!roster.contains(e.key))throw StateError('Student is not in this classwork roster.');
      final score=_score(e.value,max);
      if(existing.containsKey(e.key)){
        if(_map(existing[e.key])['score']!=score)throw StateError('Saved marks require school-approved correction.');
      }else{fresh[e.key]=score;}
    }
    if(fresh.isEmpty)return 0;
    if(jobs.length>=100)throw StateError('Classwork queue is full.');
    jobs.add({'workId':workId,'classId':work['classId'],'offlineVersion':displayedVersion,'maximum':max,'scores':fresh});
    await _saveJobs(jobs);
    return fresh.length;
  });
  Future<Map<String,Map<String,dynamic>>> pendingForWork(String workId)=>offlineAvailable?_serial(()async{
    _key(workId);
    return _pending(await _jobs(),workId);
  }):Future.value(<String,Map<String,dynamic>>{});

  /// Confirm each chunk before acknowledging it. If the process ends after
  /// the server commits, identical replays are safe. Conflicts preserve work.
  Future<int> syncPending({String? workId}) => _serial(()async{
    if(!offlineAvailable)return 0;
    final jobs=await _jobs();
    var uploaded=0;
    while(jobs.isNotEmpty){
      final index=workId==null?0:jobs.indexWhere((j)=>j['workId']==workId);
      if(index<0)break;
      final job=jobs[index],activityId=job['workId'],ver=job['offlineVersion'];
      if(activityId is! String||!_id(activityId)||!_id(job['classId'])||!_version(ver))throw const FormatException('Invalid queued classwork.');
      final all=_map(job['scores']),max=_maximum(job['maximum']);
      if(all.isEmpty||all.length>1000)throw const FormatException('Invalid queued scores.');
      final validated=<String,double>{};
      for(final e in all.entries){
        if(!_studentId(e.key))throw const FormatException('Invalid queued student.');
        validated[e.key]=_score(e.value,max);
      }
      final chunk=Map<String,double>.fromEntries(validated.entries.take(200));
      final result=await _request('classworkOfflineSaveScores',{'workId':activityId,'offlineVersion':ver,'maximum':max,'scores':chunk});
      final saved=result['saved'];
      if(saved is! int||saved<0||saved>chunk.length)throw const FormatException('Invalid classwork save response.');
      await _cache(_key(activityId),{'invalid':true});
      validated.removeWhere((id,_)=>chunk.containsKey(id));
      if(validated.isEmpty)jobs.removeAt(index);else{job['scores']=validated;}
      await _saveJobs(jobs);
      uploaded+=chunk.length;
    }
    return uploaded;
  });
}
