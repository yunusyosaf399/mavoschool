import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/services.dart';

import 'offline_attendance.dart';
import 'tenant_exam_member.dart';
import 'tenant_teacher_attendance.dart';

typedef OfflineExamTransport = Future<Map<String,dynamic>> Function(
  String action,Map<String,dynamic> values);

/// Separate cache namespace and durable native journal. Neither is used by
/// the legacy root-collection academic uploader.
class AndroidTenantExamStorage implements TenantAttendanceStorage {
  AndroidTenantExamStorage({required this.schoolId,required this.uid});
  final String schoolId,uid;
  static const _channel=MethodChannel('suffah/attendance_offline');
  void _verify(){
    if(!OfflineAttendance.supported)throw UnsupportedError('Offline examination marks require Android.');
    if(FirebaseAuth.instance.currentUser?.uid!=uid)throw StateError('School session changed.');
  }
  String _key(String key)=>'tenant_exam_${schoolId.length}_${schoolId}_$key';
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
    final raw=await _channel.invokeMethod<String>('readTenantExamOutbox',{'uid':uid,'schoolId':schoolId});
    _verify();
    return raw==null?null:Map<String,dynamic>.from(jsonDecode(raw) as Map);
  }
  @override
  Future<void> writeOutbox(Map<String,dynamic> value)async{
    _verify();
    final ok=await _channel.invokeMethod<bool>('writeTenantExamOutbox',{'uid':uid,'schoolId':schoolId,'data':jsonEncode(value)});
    _verify();
    if(ok!=true)throw StateError('Examination marks could not be saved locally.');
  }
}

class TenantOfflineExam {
  TenantOfflineExam({required this.member,TenantAttendanceStorage? storage,
    OfflineExamTransport? transport,String? Function()? currentUid,DateTime Function()? clock})
    : _storage=storage??AndroidTenantExamStorage(schoolId:member.schoolId,uid:member.accountUid),
      _transport=transport??((action,values)=>member.request(action,values)),
      _currentUid=currentUid??(()=>FirebaseAuth.instance.currentUser?.uid),
      _clock=clock??DateTime.now,
      offlineAvailable=storage!=null||OfflineAttendance.supported{
    if(member.role!='teacher'||!_schoolId(member.schoolId)||member.accountUid.isEmpty)throw ArgumentError('Invalid teacher examination session.');
  }
  final TenantExamMember member;
  final TenantAttendanceStorage _storage;
  final OfflineExamTransport _transport;
  final String? Function() _currentUid;
  final DateTime Function() _clock;
  final bool offlineAvailable;
  static const enabled=bool.fromEnvironment('TENANT_OFFLINE_EXAM_UI');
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
    if(v is! Map)throw const FormatException('Invalid examination data.');
    return Map<String,dynamic>.from(v);
  }
  double _score(Object? v,double max){
    if(v is! num||!v.isFinite||v<0||v>max)throw const FormatException('Invalid examination score.');
    return v.toDouble();
  }
  double _maximum(Object? v){
    if(v is! num||!v.isFinite||v<=0||v>1000)throw const FormatException('Invalid maximum marks.');
    return v.toDouble();
  }
  Map<String,dynamic> _decodeRegister(String examId,Map<String,dynamic> data){
    if(!_id(examId)||data['closed'] is! bool)throw const FormatException('Invalid examination register.');
    final paper=_map(data['paper']),roster=_map(paper['rosterSnapshot']),scores=_map(data['scores']);
    final ids=paper['expectedStudentIds'],max=_maximum(paper['maxMarks']);
    if(!_id(paper['classId'])||!_version(paper['offlineVersion'])||
       !['term','test'].contains(paper['kind'])||!['draft','submitted','released'].contains(paper['resultStatus'])||
       paper['endAtMillis'] is! int||ids is! List||ids.isEmpty||ids.length>1000||
       ids.any((i)=>!_id(i))||ids.toSet().length!=ids.length||
       roster.length!=ids.length||!ids.toSet().containsAll(roster.keys)||!ids.toSet().containsAll(scores.keys)){
      throw const FormatException('Invalid examination paper or roster.');
    }
    final students=<String,dynamic>{};
    for(final id in ids.cast<String>()){
      final row=_map(roster[id]);
      students[id]={for(final k in ['fullName','guardianName','rollNo'])k:(row[k]??'').toString()};
    }
    return {'paper':{...paper,'rosterSnapshot':students},
      'scores':{for(final e in scores.entries)e.key:{'score':_score(_map(e.value)['score'],max)}},
      'closed':data['closed']};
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
    if(raw is! List||raw.length>1000)throw const FormatException('Invalid examination list.');
    final ids=<String>{};
    return raw.map((item){
      final row=_map(item);
      final id=row['id'];
      if(!_id(id)||!ids.add(id as String)||!_id(row['classId'])||!['term','test'].contains(row['kind']))throw const FormatException('Invalid examination list entry.');
      return row;
    }).toList();
  }
  Future<({List<Map<String,dynamic>> items,bool offline})> listForDisplay()=>_serial(()async{
    try{
      final data=await _request('examTeacherList',{});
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
      if(data==null)throw StateError('Connect to download your examinations first.');
      return (items:_decodeList(data['items']),offline:true);
    }
  });
  String _key(String examId){
    if(!_id(examId))throw ArgumentError('Invalid examination ID.');
    return 'register_$examId';
  }
  Future<Map<String,dynamic>?> _cachedRegister(String examId)async{
    final data=await _cached(_key(examId));
    if(data==null)return null;
    return _decodeRegister(examId,data);
  }
  Future<List<Map<String,dynamic>>> _jobs()async{
    _verify();
    final raw=await _storage.readOutbox();
    _verify();
    if(raw==null)return [];
    if(raw['uid']!=member.accountUid||raw['schoolId']!=member.schoolId||raw['kind']!='exam'||raw['jobs'] is! List)throw const FormatException('Invalid examination journal.');
    final jobs=(raw['jobs'] as List).map(_map).toList();
    if(jobs.length>100)throw const FormatException('Examination journal exceeds safe limit.');
    return jobs;
  }
  Future<void> _saveJobs(List<Map<String,dynamic>> jobs)async{
    _verify();
    await _storage.writeOutbox({'uid':member.accountUid,'schoolId':member.schoolId,'kind':'exam','jobs':jobs});
    _verify();
  }
  Future<int> pendingCount()=>offlineAvailable?_serial(()async=>(await _jobs()).length):Future.value(0);
  Map<String,double> _pending(List<Map<String,dynamic>> jobs,String examId){
    final result=<String,double>{};
    for(final job in jobs.where((j)=>j['examId']==examId)){
      final scores=_map(job['scores']);
      for(final e in scores.entries){
        final score=_score(e.value,_maximum(job['maximum']));
        if(result.containsKey(e.key)&&result[e.key]!=score)throw const FormatException('Inconsistent queued marks.');
        result[e.key]=score;
      }
    }
    return result;
  }
  Future<({Map<String,dynamic> register,bool offline,Map<String,double> pending})> registerForDisplay(String examId)=>_serial(()async{
    final key=_key(examId);
    Map<String,dynamic> register;
    var offline=false;
    try{
      register=_decodeRegister(examId,await _request('examTeacherRegister',{'examId':examId}));
      if(offlineAvailable)await _cache(key,register);
    }catch(error){
      if(!offlineAvailable)rethrow;
      if(!TenantTeacherAttendance.connectivityFailure(error)){
        await _cache(key,{'invalid':true});
        rethrow;
      }
      final cached=await _cachedRegister(examId);
      if(cached==null)throw StateError('Download this examination register online first.');
      final list=await _cached('list');
      if(list==null||!_decodeList(list['items']).any((p)=>p['id']==examId))throw StateError('Examination assignment must be verified online.');
      register=cached;
      offline=true;
    }
    final pending=offlineAvailable?_pending(await _jobs(),examId):<String,double>{};
    return (register:register,offline:offline,pending:pending);
  });
  /// Save a whole register atomically to the local journal. Uploads are
  /// separately chunked into the backend's 200-mark transaction limit.
  Future<int> queue(String examId,String displayedVersion,Map<String,double> scores)=>_serial(()async{
    if(!offlineAvailable)throw UnsupportedError('Offline examination marks require Android.');
    final register=await _cachedRegister(examId);
    if(register==null)throw StateError('Refresh the examination register first.');
    final paper=_map(register['paper']),existing=_map(register['scores']),max=_maximum(paper['maxMarks']);
    if(register['closed']==true||paper['resultStatus']!='draft'||(paper['schoolClosure']??'').toString().isNotEmpty||paper['offlineVersion']!=displayedVersion)throw StateError('Paper is locked or has changed.');
    final roster=(paper['expectedStudentIds'] as List).toSet();
    final jobs=await _jobs();
    if(jobs.any((j)=>j['examId']==examId))throw StateError('Synchronize the existing queued examination before editing again.');
    final fresh=<String,double>{};
    for(final e in scores.entries){
      if(!roster.contains(e.key))throw StateError('Student is not in this examination roster.');
      final score=_score(e.value,max);
      if(existing.containsKey(e.key)){
        if(_map(existing[e.key])['score']!=score)throw StateError('Saved marks require school-approved correction.');
      }else{fresh[e.key]=score;}
    }
    if(fresh.isEmpty)return 0;
    if(jobs.length>=100)throw StateError('Examination queue is full.');
    jobs.add({'examId':examId,'classId':paper['classId'],'offlineVersion':displayedVersion,'maximum':max,'scores':fresh});
    await _saveJobs(jobs);
    return fresh.length;
  });
  Future<Map<String,double>> pendingForExam(String examId)=>offlineAvailable?_serial(()async{
    _key(examId);
    return _pending(await _jobs(),examId);
  }):Future.value(<String,double>{});

  /// Submission is deliberately online-only. Never submit locally queued
  /// marks, or rely on a stale paper definition or stale displayed scores.
  Future<void> submitConfirmed(String examId,String displayedVersion,Map<String,double> scores)=>_serial(()async{
    final key=_key(examId);
    if(offlineAvailable&&(await _jobs()).any((j)=>j['examId']==examId))throw StateError('Synchronize queued marks before submitting results.');
    final register=_decodeRegister(examId,await _request('examTeacherRegister',{'examId':examId}));
    final paper=_map(register['paper']),confirmed=_map(register['scores']),max=_maximum(paper['maxMarks']);
    final ids=(paper['expectedStudentIds'] as List).toSet();
    if(register['closed']==true||paper['resultStatus']!='draft'||(paper['schoolClosure']??'').toString().isNotEmpty||paper['offlineVersion']!=displayedVersion||
       scores.length!=ids.length||confirmed.length!=ids.length||!ids.containsAll(scores.keys)||
       scores.entries.any((e)=>!confirmed.containsKey(e.key)||_map(confirmed[e.key])['score']!=_score(e.value,max)))throw StateError('Paper or confirmed marks changed. Reload the register before submitting.');
    // Invalidate before the request because the outcome may be uncertain.
    if(offlineAvailable)await _cache(key,{'invalid':true});
    await _request('examSubmit',{'examId':examId,'expectedScores':scores});
  });

  /// Confirm each chunk before acknowledging it. If the process ends after
  /// the server commits, identical replays are safe. Conflicts preserve work.
  Future<int> syncPending({String? examId}) => _serial(()async{
    if(!offlineAvailable)return 0;
    final jobs=await _jobs();
    var uploaded=0;
    while(jobs.isNotEmpty){
      final index=examId==null?0:jobs.indexWhere((j)=>j['examId']==examId);
      if(index<0)break;
      final job=jobs[index],paperId=job['examId'],ver=job['offlineVersion'];
      if(paperId is! String||!_id(paperId)||!_id(job['classId'])||!_version(ver))throw const FormatException('Invalid queued examination.');
      final all=_map(job['scores']),max=_maximum(job['maximum']);
      if(all.isEmpty||all.length>1000)throw const FormatException('Invalid queued scores.');
      final validated=<String,double>{};
      for(final e in all.entries){
        if(!_id(e.key))throw const FormatException('Invalid queued student.');
        validated[e.key]=_score(e.value,max);
      }
      final chunk=Map<String,double>.fromEntries(validated.entries.take(200));
      final result=await _request('examOfflineSaveMarks',{'examId':paperId,'offlineVersion':ver,'scores':chunk,'expected':{for(final id in chunk.keys)id:null}});
      final saved=result['saved'];
      if(saved is! int||saved<0||saved>chunk.length)throw const FormatException('Invalid examination save response.');
      await _cache(_key(paperId),{'invalid':true});
      validated.removeWhere((id,_)=>chunk.containsKey(id));
      if(validated.isEmpty)jobs.removeAt(index);else{job['scores']=validated;}
      await _saveJobs(jobs);
      uploaded+=chunk.length;
    }
    return uploaded;
  });
}
