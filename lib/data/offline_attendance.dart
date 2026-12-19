import 'dart:async';
import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'school_download_history.dart';
import 'teacher_prefetch_policy.dart';

typedef OfflineAssessment = ({String id,Map<String,dynamic> data});

/// Android's native encrypted outbox survives ordinary app termination.
/// No credentials or student records are written to shared preferences.
class OfflineAttendance {
  static const _channel=MethodChannel('suffah/attendance_offline');
  static int _preparationEpoch=0;
  static final _rosterSubscriptions=<StreamSubscription<QuerySnapshot<Map<String,dynamic>>>>[];
  static void stopPreparation(){
    _preparationEpoch++;
    for(final subscription in _rosterSubscriptions){unawaited(subscription.cancel());}
    _rosterSubscriptions.clear();
  }
  static bool _currentPreparation(String account,int epoch)=>
      FirebaseAuth.instance.currentUser?.uid==account&&_preparationEpoch==epoch;
  static bool get supported=>!kIsWeb&&defaultTargetPlatform==TargetPlatform.android;
  static String get uid=>FirebaseAuth.instance.currentUser?.uid??(throw StateError('Sign in again.'));
  static bool networkError(Object e)=>e is TimeoutException||
    e is FirebaseException&&['unavailable','deadline-exceeded','network-request-failed','resource-exhausted'].contains(e.code);
  static Future<Map<String,dynamic>?> read(String name)async{
    if(!supported)return null;
    final account=uid;
    final raw=await _channel.invokeMethod<String>('read',{'uid':account,'name':'cache_'+name});
    if(uid!=account)throw StateError('School account changed.');
    if(raw==null)return null;
    final data=Map<String,dynamic>.from(jsonDecode(raw,reviver:(key,value){
      if(value is Map&&value.length==1&&value['_suffahTimestamp'] is List){
        final parts=value['_suffahTimestamp'] as List;
        if(parts.length==2&&parts[0] is int&&parts[1] is int)return Timestamp(parts[0] as int,parts[1] as int);
      }
      return value;
    }) as Map);
    final saved=data['savedAt'];
    if(data['invalid']==true||saved is! int||DateTime.now().millisecondsSinceEpoch-saved>const Duration(days:7).inMilliseconds)return null;
    return data;
  }
  static Future<void> write(String name,Map<String,dynamic> data,{String? expectedUid})async{
    if(!supported)return;
    final account=uid;
    if(expectedUid!=null&&account!=expectedUid)throw StateError('School account changed.');
    await _channel.invokeMethod<bool>('write',{'uid':account,'name':'cache_'+name,'data':jsonEncode({
      ...data,'savedAt':DateTime.now().millisecondsSinceEpoch,
    },toEncodable:(Object? value){
      if(value is Timestamp)return {'_suffahTimestamp':[value.seconds,value.nanoseconds]};
      throw UnsupportedError('Unsupported offline field type.');
    })});
  }
  static Future<List<Map<String,dynamic>>> _allPending()async{
    if(!supported)return [];
    final account=uid;
    final raw=await _channel.invokeMethod<String>('pending',{'uid':account});
    if(uid!=account)throw StateError('School account changed.');
    return (jsonDecode(raw??'[]') as List).map((e)=>Map<String,dynamic>.from(e as Map)).toList();
  }
  static Future<List<Map<String,dynamic>>> pending()async=>
      (await _allPending()).where((job)=>job['kind']==null||job['kind']=='attendance').toList();

  static Future<List<Map<String,dynamic>>> academicPending(String kind,String id)async=>
      (await _allPending()).where((job)=>job['kind']==kind&&job['assessmentId']==id).toList();

  static Future<void> enqueueAcademic(String kind,String id,String classId,
      double maximum,Map<String,double> scores)async{
    if(!supported)throw UnsupportedError('Offline marks require Android.');
    await _channel.invokeMethod<String>('enqueue',{'uid':uid,'data':jsonEncode({
      'kind':kind,'assessmentId':id,'classId':classId,'maximum':maximum,'marks':scores,
    })});
  }

  static Query<Map<String,dynamic>> _assessmentQuery(String staffId,String kind)=>
      FirebaseFirestore.instance.collection(kind=='exam'?'examinations':'classwork')
        .where('staffId',isEqualTo:staffId).where('active',isEqualTo:true).limit(1001);

  static List<OfflineAssessment> _assessmentRows(QuerySnapshot<Map<String,dynamic>> snapshot){
    if(snapshot.docs.length>1000)throw StateError('Too many active assessments to download.');
    return [for(final doc in snapshot.docs)(id:doc.id,data:doc.data())];
  }

  static Future<void> _saveAssessmentList(String staffId,String kind,List<OfflineAssessment> rows,
      String accountUid)async{
    if(!supported)return;
    await write('assessment_'+kind+'_'+staffId,{'rows':[
      for(final row in rows){'id':row.id,'data':row.data},
    ]},expectedUid:accountUid);
  }

  /// Replay only this account's previously verified active assessment list.
  /// Live server snapshots replace it; permission errors are never hidden.
  static Stream<List<OfflineAssessment>> watchTeacherAssessments(String staffId,String kind)async*{
    final account=uid;
    final key='assessment_'+kind+'_'+staffId;
    if(supported){
      Map<String,dynamic>? cache;
      try{cache=await read(key);}catch(_){}
      if(uid!=account)return;
      if(cache!=null){
        yield [for(final row in (cache['rows'] as List? ?? []))
          (id:(row as Map)['id'] as String,data:Map<String,dynamic>.from(row['data'] as Map))];
      }
    }
    try{
      await for(final snapshot in _assessmentQuery(staffId,kind).snapshots(includeMetadataChanges:true)){
        if(uid!=account)return;
        if(snapshot.metadata.isFromCache||snapshot.metadata.hasPendingWrites)continue;
        final rows=_assessmentRows(snapshot);
        try{await _saveAssessmentList(staffId,kind,rows,account);}catch(_){}
        if(uid!=account)return;
        yield rows;
      }
    }catch(error){
      if(uid==account&&supported&&!networkError(error)){
        try{await write(key,{'rows':[]},expectedUid:account);}catch(_){}
      }
      rethrow;
    }
  }

  /// Firestore remains the authority. Only an authorized server snapshot may
  /// replace a saved register; a network failure can use the encrypted copy.
  static Future<Map<String,dynamic>> academicRegister(String kind,String id,
      {required String accountUid,bool preferLocal=false,int? preparationEpoch,String? prefetchSignature})async{
    if(uid!=accountUid)throw StateError('School account changed.');
    final key='grade_'+kind+'_'+id;
    if(preferLocal&&supported){
      final local=await read(key);
      if(local!=null)return local;
    }
    try{
      final source=FirebaseFirestore.instance.collection(kind=='exam'?'examinations':'classwork').doc(id);
      const server=GetOptions(source:Source.server);
      final scores=await source.collection(kind=='exam'?'marks':'grade_scores').limit(1001)
        .get(server).timeout(const Duration(seconds:8));
      if(scores.docs.length>1000)throw StateError('Marks register exceeds the offline limit.');
      final config=kind=='classwork'?await source.collection('grade_settings').doc('current')
        .get(server).timeout(const Duration(seconds:8)):null;
      final data=<String,dynamic>{
        'scores':{for(final d in scores.docs)d.id:{
          'score':d.data()['score'],if(d.data()['maximum']!=null)'maximum':d.data()['maximum'],
        }},
        'configured':config?.exists??false,
        'maximum':config?.data()?['maximum'],
        if(prefetchSignature!=null)'prefetchSignature':prefetchSignature,
      };
      if(uid!=accountUid||(preparationEpoch!=null&&!_currentPreparation(accountUid,preparationEpoch))){
        throw StateError('School account changed.');
      }
      if(supported){try{await write(key,data,expectedUid:accountUid);}catch(_){}}
      return data;
    }catch(error){
      if(!supported||!networkError(error))rethrow;
      if(uid!=accountUid)throw StateError('School account changed.');
      final cached=await read(key);
      if(cached==null)throw StateError('Connect once to download this assessment before entering offline marks.');
      return cached;
    }
  }

  static Future<void> enqueue(String classId,String date,Map<String,String> marks)async{
    if(!supported)throw UnsupportedError('Offline attendance is supported on Android.');
    await _channel.invokeMethod<String>('enqueue',{'uid':uid,'data':jsonEncode({'classId':classId,'date':date,'marks':marks})});
  }
  /// Persist only the safe roster projection, shared by attendance and marks.
  static Future<void> downloadRoster(String classId,{required String accountUid})async{
    if(!supported||uid!=accountUid||classId.isEmpty||classId.contains('/'))return;
    final roster=await FirebaseFirestore.instance.collection('class_rosters').doc(classId)
      .collection('students').where('active',isEqualTo:true).limit(1001)
      .get(const GetOptions(source:Source.server)).timeout(const Duration(seconds:15));
    if(roster.docs.length>1000)throw StateError('Class roster exceeds the offline limit.');
    await write('roster_'+classId,{'rows':[
      for(final doc in roster.docs)
        {'id':doc.id,'name':doc.data()['fullName']??'','rollNo':doc.data()['rollNo']??'',
         'classId':classId,'guardianName':doc.data()['guardianName']??''}
    ]},expectedUid:accountUid);
  }

  // One live listener per assigned class. Cache-only SDK events are never
  // used to replace encrypted, server-verified records.
  static Future<void> _watchRoster(String classId,String account,int epoch)async{
    final first=Completer<void>();
    final query=FirebaseFirestore.instance.collection('class_rosters').doc(classId)
      .collection('students').where('active',isEqualTo:true).limit(1001);
    final subscription=query.snapshots(includeMetadataChanges:true).listen((snapshot)async{
      if(!_currentPreparation(account,epoch)||snapshot.metadata.isFromCache||
          snapshot.metadata.hasPendingWrites)return;
      try{
        if(snapshot.docs.length>1000)throw StateError('Class roster exceeds the offline limit.');
        await write('roster_'+classId,{'rows':[
          for(final doc in snapshot.docs)
            {'id':doc.id,'name':doc.data()['fullName']??'','rollNo':doc.data()['rollNo']??'',
             'classId':classId,'guardianName':doc.data()['guardianName']??''}
        ]},expectedUid:account);
        if(!first.isCompleted)first.complete();
      }catch(error,stack){if(!first.isCompleted)first.completeError(error,stack);}
    },onError:(Object error,StackTrace stack)async{
      if(_currentPreparation(account,epoch)&&!networkError(error)){
        try{await write('roster_'+classId,{'invalid':true,'rows':[]},expectedUid:account);}catch(_){}
      }
      if(!first.isCompleted)first.completeError(error,stack);
    });
    _rosterSubscriptions.add(subscription);
    await first.future.timeout(const Duration(seconds:15));
  }

  /// Prefetch all permitted classes after verified sign-in; attendance
  /// assignment and subject assignments are independent.
  static Future<Map<String,dynamic>?> _prefetchCache(String key)async{
    try{return await read(key);}catch(_){return null;}
  }
  static Future<void> prepare(String staffId,{required String accountUid,
      bool attendance=true,bool academics=false,bool classwork=false})async{
    if(!supported||uid!=accountUid||staffId.isEmpty)return;
    stopPreparation();
    final epoch=_preparationEpoch;
    final db=FirebaseFirestore.instance;
    const server=GetOptions(source:Source.server);
    final classIds=<String>{};
    String? attendanceClass;
    if(attendance){
      try{
        final link=(await db.collection('attendance_teacher_links').doc(staffId).get(server)
          .timeout(const Duration(seconds:15))).data();
        if(!_currentPreparation(accountUid,epoch))return;
        final valid=link!=null&&link['active']==true&&link['staffId']==staffId;
        await write('assignment_'+staffId,{
          'active':valid,'staffId':staffId,
          'classId':link?['classId']??'','className':link?['className']??'','staffName':link?['staffName']??'',
        },expectedUid:accountUid);
        final id=link?['classId'];
        if(valid&&id is String&&id.isNotEmpty&&!id.contains('/')){
          classIds.add(id);attendanceClass=id;
        }
      }catch(error){debugPrint('Attendance assignment download unavailable: ${error.runtimeType}');}
    }
    if(academics||classwork){
      try{
        final assignments=await db.collection('teacher_assignments')
          .where('staffId',isEqualTo:staffId).limit(1001).get(server)
          .timeout(const Duration(seconds:15));
        if(!_currentPreparation(accountUid,epoch))return;
        if(assignments.docs.length>1000)throw StateError('Too many teaching assignments.');
        for(final doc in assignments.docs){
          final data=doc.data(),id=doc.data()['classId'];
          if(data['active']==true&&id is String&&id.isNotEmpty&&!id.contains('/'))classIds.add(id);
        }
      }catch(error){debugPrint('Teaching assignment download unavailable: ${error.runtimeType}');}
    }
    final ids=classIds.toList();
    for(var start=0;start<ids.length;start+=4){
      if(!_currentPreparation(accountUid,epoch))return;
      await Future.wait(ids.skip(start).take(4).map((id)async{
        try{
          final cache=await _prefetchCache('roster_'+id);
          if(!_currentPreparation(accountUid,epoch))return;
          if(teacherPreparationFresh(cache,DateTime.now(),const Duration(hours:6),'rows',list:true))return;
          await _watchRoster(id,accountUid,epoch);
        }
        catch(error){debugPrint('Offline roster download unavailable: ${error.runtimeType}');}
      }));
    }
    // Prepare the assigned attendance register before the more expensive
    // academic downloads so the first school task is not delayed.
    if(attendanceClass!=null){
      final classId=attendanceClass;
      final now=schoolHistoryNow();
      for(var offset=0;offset<7;offset++){
        if(!_currentPreparation(accountUid,epoch))return;
        final day=DateTime(now.year,now.month,now.day-offset);
        final key='${day.year.toString().padLeft(4,'0')}-${day.month.toString().padLeft(2,'0')}-${day.day.toString().padLeft(2,'0')}';
        final id=classId+'_'+key.replaceAll('-','');
        try{
          final cached=await _prefetchCache('marks_'+id);
          if(!_currentPreparation(accountUid,epoch))return;
          if(teacherPreparationFresh(cached,DateTime.now(),Duration(minutes:offset==0?30:1440),'marks'))continue;
          final snapshot=await db.collection('attendance_days').doc(id).collection('marks')
            .where('classId',isEqualTo:classId).get(server).timeout(const Duration(seconds:8));
          if(!_currentPreparation(accountUid,epoch))return;
          await write('marks_'+id,{'marks':{for(final doc in snapshot.docs)
            if(doc.data()['status'] is String)doc.id:doc.data()['status']}},expectedUid:accountUid);
        }catch(error){debugPrint('Attendance history download unavailable: ${error.runtimeType}');}
      }
    }
    // Persist the active assessment metadata so the lists themselves can
    // open offline, independent of Firestore's shared SDK cache.
    for(final kind in ['exam','classwork']){
      if((kind=='exam'&&!academics)||(kind=='classwork'&&!classwork))continue;
      try{
        final cached=await _prefetchCache('assessment_'+kind+'_'+staffId);
        if(!_currentPreparation(accountUid,epoch))return;
        List<OfflineAssessment> rows;
        if(teacherPreparationFresh(cached,DateTime.now(),const Duration(minutes:60),'rows',list:true)){
          rows=[for(final row in cached!['rows'] as List)
            if(row is Map&&row['id'] is String&&row['data'] is Map)
              (id:row['id'] as String,data:Map<String,dynamic>.from(row['data'] as Map))];
        }else{
          final snapshot=await _assessmentQuery(staffId,kind).get(server).timeout(const Duration(seconds:15));
          if(!_currentPreparation(accountUid,epoch))return;
          rows=_assessmentRows(snapshot);
          await _saveAssessmentList(staffId,kind,rows,accountUid);
        }
        // Still prepare a missing score register even if metadata was cached,
        // but never prefetch a class outside the currently verified assignments.
        final active=rows.where((row)=>classIds.contains(row.data['classId'])&&teacherAutoPrefetchRegister(kind,row.data,schoolHistoryNow())).toList()
          ..sort((a,b)=>(b.data['examDate']??b.data['dueDate']??'').toString()
            .compareTo((a.data['examDate']??a.data['dueDate']??'').toString()));
        // Bound eager score downloads; older classwork and completed exams
        // remain in the metadata list and are prepared on demand.
        final recent=active.take(100).toList();
        for(var start=0;start<recent.length;start+=4){
          if(!_currentPreparation(accountUid,epoch))return;
          await Future.wait(recent.skip(start).take(4).map((row)async{
            try{
              // The assignment and assessment metadata were just verified.
              // Use the short register refresh interval without changing
              // the original savedAt or granting write authorization.
              final updated=row.data['updatedAt'];
              final signature=jsonEncode([
                kind,row.id,row.data['staffId'],row.data['classId'],
                row.data['resultStatus'],row.data['maxMarks'],row.data['dueDate'],row.data['examDate'],
                updated is Timestamp?[updated.seconds,updated.nanoseconds]:updated?.toString(),
              ]);
              Map<String,dynamic>? cache;
              try{cache=await read('grade_'+kind+'_'+row.id);}catch(_){}
              if(!_currentPreparation(accountUid,epoch))return;
              if(teacherScorePrefetchFresh(cache,signature,DateTime.now()))return;
              await academicRegister(kind,row.id,accountUid:accountUid,preparationEpoch:epoch,prefetchSignature:signature);
            }catch(error){debugPrint('Assessment cache unavailable: ${error.runtimeType}');}
          }));
        }
      }catch(error){debugPrint('Assigned assessment download unavailable: ${error.runtimeType}');}
    }

  }
  static Future<void> clearReadCache(String accountUid)async{
    stopPreparation();
    if(supported)await _channel.invokeMethod<bool>('clearReadCache',{'uid':accountUid});
  }
  /// Diagnostics never acknowledge, discard or reschedule a job.
  static Future<List<Map<String,dynamic>>> uploadDiagnostics()async{
    if(!supported)return [];
    final account=uid;
    final raw=await _channel.invokeMethod<String>('uploadDiagnostics',{'uid':account});
    if(uid!=account)throw StateError('School account changed.');
    return (jsonDecode(raw??'[]') as List).map((e)=>Map<String,dynamic>.from(e as Map)).toList();
  }
  static Future<Map<String,int>> storageUsage()async{
    if(!supported)return {};
    final account=uid;
    final raw=await _channel.invokeMapMethod<String,int>('offlineStorageUsage',{'uid':account});
    if(uid!=account)throw StateError('School account changed.');
    return raw??{};
  }
  static Future<int> retryUpload(String jobId)async{
    if(!supported)return 0;
    final account=uid;
    final count=await _channel.invokeMethod<int>('retryOne',{'uid':account,'name':jobId});
    if(uid!=account)throw StateError('School account changed.');
    return count??0;
  }
  static Future<int> recheckAttendanceConflict(String jobId)async{
    if(!supported)return 0;
    final account=uid;
    final count=await _channel.invokeMethod<int>('recheckConflict',{'uid':account,'name':jobId});
    if(uid!=account)throw StateError('School account changed.');
    return count??0;
  }
  static Future<bool> keepServerScore(String jobId,String student,num local,num server)async{
    if(!supported)return false;
    final account=uid;
    final result=await _channel.invokeMethod<bool>('keepServerScore',{
      'uid':account,'name':jobId,'student':student,'local':local.toDouble(),'server':server.toDouble(),
    });
    if(uid!=account)throw StateError('School account changed.');
    return result==true;
  }
  static Future<bool> keepServerAttendance(String jobId,String student,String local,String server)async{
    if(!supported)return false;
    final account=uid;
    final result=await _channel.invokeMethod<bool>('keepServerAttendance',{
      'uid':account,'name':jobId,'student':student,'local':local,'server':server,
    });
    if(uid!=account)throw StateError('School account changed.');
    return result==true;
  }
  static Future<int> retryRejected()async{
    if(!supported)return 0;
    final account=uid;
    final count=await _channel.invokeMethod<int>('retryRejected',{'uid':account});
    if(uid!=account)throw StateError('School account changed.');
    return count??0;
  }
  static Future<void> resume()async{
    if(supported&&FirebaseAuth.instance.currentUser!=null){
      await _channel.invokeMethod<bool>('resume',{'uid':uid});
    }
  }
}
