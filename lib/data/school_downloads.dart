import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cryptography/cryptography.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding;
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'school_download_history.dart';
import 'school_change_feed.dart';
import 'school_change_feed_reader.dart';

const schoolDownloadValidity=Duration(days:7);
bool portalCacheFresh(Object? savedAt,DateTime now,Duration freshness){
  if(savedAt is! int)return false;
  final age=now.millisecondsSinceEpoch-savedAt;
  return age>=0&&age<freshness.inMilliseconds;
}
const schoolDownloadLimit=1000;
const _maxBytes=2*1024*1024;
const schoolDownloadShardCount=16;
const schoolDownloadCheckpointInterval=Duration(hours:6);

/// Stable across app runs and platforms. Only the bucket number is used in
/// filenames; the record IDs themselves stay inside encrypted data.
int schoolDownloadBucket(String id){
  var value=0;
  for(final unit in id.codeUnits){value=(value*31+unit)%schoolDownloadShardCount;}
  return value;
}

class SchoolDownloadDelta {
  const SchoolDownloadDelta({required this.added,required this.modified,
    required this.removed,required this.changedBuckets,required this.orderChanged});
  final int added,modified,removed;
  final Set<int> changedBuckets;
  final bool orderChanged;
  bool get changed=>changedBuckets.isNotEmpty||orderChanged;
}

/// Inputs are the ordered, scalar-only projections of authoritative queries.
/// A removal includes a document leaving a filtered or bounded query.
SchoolDownloadDelta compareSchoolDownloads(List<Map<String,dynamic>> before,
    List<Map<String,dynamic>> after){
  final old={for(final row in before)row['id'] as String:row};
  final next={for(final row in after)row['id'] as String:row};
  var added=0,modified=0,removed=0;
  final buckets=<int>{};
  for(final entry in next.entries){
    final prior=old[entry.key];
    if(prior==null){added++;buckets.add(schoolDownloadBucket(entry.key));}
    else if(!mapEquals(prior,entry.value)){modified++;buckets.add(schoolDownloadBucket(entry.key));}
  }
  for(final id in old.keys){
    if(!next.containsKey(id)){removed++;buckets.add(schoolDownloadBucket(id));}
  }
  return SchoolDownloadDelta(added:added,modified:modified,removed:removed,
    changedBuckets:Set.unmodifiable(buckets),
    orderChanged:!listEquals(old.keys.toList(),next.keys.toList()));
}

class SchoolDownloadSyncStats {
  const SchoolDownloadSyncStats({required this.delta,required this.shardsWritten,
    required this.checkedAt,required this.checkpointWritten});
  final SchoolDownloadDelta delta;
  final int shardsWritten;
  final DateTime checkedAt;
  final bool checkpointWritten;
}

/// Only fields needed for a read-only register are stored. No full profiles,
/// contact information, private notes, document contents or credentials.
List<String> schoolDownloadFields(String category){
  if(category=='Classes')return const ['name','section','active'];
  if(category=='Students')return const ['admissionNo','fullName','classId','rollNo','status','active','enrollmentStatus'];
  if(category=='Staff')return const ['staffNo','fullName','roleType','designation','active'];
  if(category.startsWith('Fee bills')||category.contains('salary bills')||category=='Salary bills') {
    return const ['title','studentName','staffName','className','month','amountMinor','paidMinor','category','status','createdAt'];
  }
  if(category=='Examinations'||category=='My examinations') {
    return const ['title','name','className','classId','subject','kind','examDate','maxMarks','resultStatus','active'];
  }
  if(category=='Classwork'||category=='My classwork') {
    return const ['title','className','classId','subject','kind','dueDate','active'];
  }
  if(category.startsWith('Attendance · '))return const ['date','status','classId'];
  return const [];
}

Map<String,dynamic> projectSchoolDownloadRow(String category,String id,Map<String,dynamic> data){
  final row=<String,dynamic>{'id':id};
  for(final field in schoolDownloadFields(category)){
    final value=data[field];
    if(value is String||value is bool||(value is num&&value.isFinite)){
      row[field]=value;
    }else if(value is Timestamp){
      row[field]=value.toDate().toIso8601String();
    }
  }
  return row;
}

const schoolDownloadRetentionOptions=[1,3,7];
int schoolDownloadRetention(Object? value)=>value is int&&schoolDownloadRetentionOptions.contains(value)?value:7;

/// Preferences can only be restored within the exact verified account scope.
({Set<String> disabled,int retentionDays}) schoolDownloadPolicy(
    Map<String,dynamic>? data,String scope,Set<String> categories){
  if(data==null||data['scope']!=scope)return (disabled:<String>{},retentionDays:7);
  final disabled=(data['disabled'] as List? ?? const []).whereType<String>()
    .where(categories.contains).toSet();
  return (disabled:disabled,retentionDays:schoolDownloadRetention(data['retentionDays']));
}

bool schoolDownloadFresh(Object? savedAt,DateTime now,{int retentionDays=7}){
  if(savedAt is! int)return false;
  final age=now.millisecondsSinceEpoch-savedAt;
  return age>=0&&age<=Duration(days:schoolDownloadRetention(retentionDays)).inMilliseconds;
}

class DownloadedSchoolCategory {
  const DownloadedSchoolCategory({required this.rows,required this.savedAt,required this.truncated});
  final List<Map<String,dynamic>> rows;
  final DateTime savedAt;
  final bool truncated;
}

/// The category manifest is the commit point. Each changed bucket is written
/// into its inactive slot first; a failed write cannot replace the last
/// committed category. Removed/obsolete slots are cleaned after commit.
class _StoredDownload {
  const _StoredDownload(this.data,this.slots,{required this.legacy,this.serverCheckpoint,this.extra});
  final DownloadedSchoolCategory data;
  final Map<int,int> slots;
  final bool legacy;
  final SchoolFeedCheckpoint? serverCheckpoint;
  final Map<String,dynamic>? extra;
}

/// Storage adapter. Android uses the existing Android Keystore/AtomicFile
/// encrypted store; Windows uses user-bound DPAPI and app-support files.
/// No plaintext fallback. The general cache never contains outbox jobs.
class _SchoolDownloadDisk {
  static const _android=MethodChannel('suffah/attendance_offline');
  static const _windows=MethodChannel('suffah/school_cache_crypto');
  static bool get supported=>!kIsWeb&&
      (defaultTargetPlatform==TargetPlatform.android||defaultTargetPlatform==TargetPlatform.windows);
  static bool get _isAndroid=>defaultTargetPlatform==TargetPlatform.android;
  static final _valid=RegExp(r'^[A-Za-z0-9_-]{1,128}$');
  static void _check(String uid){
    if(!_valid.hasMatch(uid))throw StateError('Invalid cache account.');
  }
  static Future<String> key(String category)async{
    final hash=await Sha256().hash(utf8.encode(category));
    return 'cache_sync_'+hash.bytes.map((b)=>b.toRadixString(16).padLeft(2,'0')).join();
  }
  static Future<Directory> _root(String uid)async{
    _check(uid);
    final root=await getApplicationSupportDirectory();
    return Directory('${root.path}/school-downloads-v1/$uid');
  }
  static Future<File> _file(String uid,String key)async{
    if(!_valid.hasMatch(key)||!key.startsWith('cache_sync_'))throw StateError('Invalid cache key.');
    return File('${(await _root(uid)).path}/$key.bin');
  }
  static String _context(String uid,String key)=>'suffah/downloads/v1/$uid/$key';
  static Future<Map<String,dynamic>?> read(String uid,String key)async{
    _check(uid);
    if(!supported)return null;
    final String? raw;
    if(_isAndroid){
      raw=await _android.invokeMethod<String>('read',{'uid':uid,'name':key});
    }else{
      final file=await _file(uid,key);
      if(!await file.exists())return null;
      if(await file.length()>_maxBytes+65536)throw StateError('Encrypted cache exceeds limit.');
      final bytes=await _windows.invokeMethod<Uint8List>('unprotect',{
        'bytes':await file.readAsBytes(),'context':_context(uid,key),
      });
      if(bytes==null)throw StateError('Cache decryption unavailable.');
      raw=utf8.decode(bytes);
    }
    if(raw==null)return null;
    if(utf8.encode(raw).length>_maxBytes)throw StateError('Cache exceeds limit.');
    return Map<String,dynamic>.from(jsonDecode(raw) as Map);
  }
  static Future<void> write(String uid,String key,Map<String,dynamic> value)async{
    _check(uid);
    if(!supported)return;
    final bytes=Uint8List.fromList(utf8.encode(jsonEncode(value)));
    if(bytes.length>_maxBytes)throw StateError('Download exceeds cache size limit.');
    if(_isAndroid){
      await _android.invokeMethod<bool>('write',{'uid':uid,'name':key,'data':utf8.decode(bytes)});
      return;
    }
    final protected=await _windows.invokeMethod<Uint8List>('protect',{
      'bytes':bytes,'context':_context(uid,key),
    });
    if(protected==null)throw StateError('Cache encryption unavailable.');
    final file=await _file(uid,key);
    await file.parent.create(recursive:true);
    final temp=File('${file.path}.part');
    try{
      await temp.writeAsBytes(protected,flush:true);
      await temp.rename(file.path);
    }finally{if(await temp.exists())await temp.delete();}
  }
  static Future<void> remove(String uid,String key)async{
    if(!supported)return;
    if(_isAndroid){
      await _android.invokeMethod<bool>('removeSchoolDownload',{'uid':uid,'name':key});
    }else{
      final file=await _file(uid,key);
      if(await file.exists())await file.delete();
      final temp=File('${file.path}.part');
      if(await temp.exists())await temp.delete();
    }
  }
  static Future<void> clear(String uid)async{
    _check(uid);
    if(!supported)return;
    if(_isAndroid){
      await _android.invokeMethod<bool>('clearSchoolDownloads',{'uid':uid});
    }else{
      final root=await _root(uid);
      if(await root.exists())await root.delete(recursive:true);
    }
  }
  static String shardKey(String key,int bucket,int slot)=>'${key}_b${bucket}_s$slot';

  static Future<_StoredDownload?> readCategory(String uid,String category,String scope,{int rowLimit=schoolDownloadLimit})async{
    final key=await _SchoolDownloadDisk.key(category);
    final raw=await read(uid,key);
    if(raw==null||raw['scope']!=scope||raw['category']!=category||
        !schoolDownloadFresh(raw['savedAt'],DateTime.now()))return null;
    final rows=<Map<String,dynamic>>[];
    final slots=<int,int>{};
    final legacy=raw['version']==null;
    if(legacy){
      final old=raw['rows'] as List;
      if(old.length>rowLimit)throw StateError('Invalid cached row count.');
      rows.addAll(old.map((row)=>Map<String,dynamic>.from(row as Map)));
    }else{
      if(raw['version']!=2)throw StateError('Unsupported school cache version.');
      final index=raw['slots'] as Map;
      final order=(raw['order'] as List).cast<String>();
      if(order.length>rowLimit||order.toSet().length!=order.length||
          index.length>schoolDownloadShardCount)throw StateError('Invalid cached index.');
      final byId=<String,Map<String,dynamic>>{};
      for(final entry in index.entries){
        final bucket=int.parse(entry.key as String);
        final slot=entry.value as int;
        if(bucket<0||bucket>=schoolDownloadShardCount||(slot!=0&&slot!=1)){
          throw StateError('Invalid cache shard.');
        }
        slots[bucket]=slot;
        final chunk=await read(uid,shardKey(key,bucket,slot));
        if(chunk==null||chunk['scope']!=scope||chunk['category']!=category||
            chunk['bucket']!=bucket)throw StateError('Missing encrypted cache shard.');
        for(final rawRow in chunk['rows'] as List){
          final row=Map<String,dynamic>.from(rawRow as Map);
          final id=row['id'] as String;
          if(schoolDownloadBucket(id)!=bucket||byId.containsKey(id)||
              byId.length>=rowLimit)throw StateError('Invalid cached record.');
          byId[id]=row;
        }
      }
      if(byId.length!=order.length||order.any((id)=>!byId.containsKey(id))){
        throw StateError('Incomplete encrypted cache checkpoint.');
      }
      rows.addAll(order.map((id)=>byId[id]!));
    }
    return _StoredDownload(DownloadedSchoolCategory(
      rows:List.unmodifiable(rows.map(Map<String,dynamic>.unmodifiable)),
      savedAt:DateTime.fromMillisecondsSinceEpoch(raw['savedAt'] as int),
      truncated:raw['truncated']==true,
    ),slots,legacy:legacy,serverCheckpoint:raw['truncated']==true?null:
      SchoolFeedCheckpoint.restore(raw['serverCheckpoint'],scope,category),
      extra:raw['extra'] is Map?Map<String,dynamic>.from(raw['extra'] as Map):null);
  }

  /// Update only changed encrypted buckets. The small category manifest
  /// records the committed slot selection, row order and freshness.
  static Future<({_StoredDownload stored,int writes})> writeCategory(
      String uid,String category,String scope,List<Map<String,dynamic>> rows,
      DateTime now,bool truncated,_StoredDownload? previous,SchoolDownloadDelta delta,
      {SchoolFeedCheckpoint? serverCheckpoint,Map<String,dynamic>? extra})async{
    if(serverCheckpoint!=null&&(truncated||SchoolFeedCheckpoint.restore(
        serverCheckpoint.toMap(),scope,category)==null)){
      throw StateError('Invalid server synchronization checkpoint.');
    }
    final key=await _SchoolDownloadDisk.key(category);
    final buckets=<int,List<Map<String,dynamic>>>{};
    for(final row in rows){
      buckets.putIfAbsent(schoolDownloadBucket(row['id'] as String),()=>[]).add(row);
    }
    final slots=<int,int>{...?previous?.slots};
    final changes=previous==null||previous.legacy
      ?buckets.keys.toSet():delta.changedBuckets;
    var writes=0;
    for(final bucket in changes){
      final items=buckets[bucket];
      if(items==null||items.isEmpty){slots.remove(bucket);continue;}
      // Sort within each chunk: changes in the display order alone don't
      // need to rewrite an encrypted data file.
      items.sort((a,b)=>(a['id'] as String).compareTo(b['id'] as String));
      final old=slots[bucket];
      final next=old==null?0:1-old;
      await write(uid,shardKey(key,bucket,next),{
        'scope':scope,'category':category,'bucket':bucket,'rows':items,
      });
      slots[bucket]=next;writes++;
    }
    await write(uid,key,{'version':2,'scope':scope,'category':category,
      'savedAt':now.millisecondsSinceEpoch,'truncated':truncated,
      'order':[for(final row in rows)row['id']],
      'slots':{for(final entry in slots.entries)entry.key.toString():entry.value},
      if(serverCheckpoint!=null)'serverCheckpoint':serverCheckpoint.toMap(),
      if(extra!=null)'extra':extra,
    });
    // The manifest is committed. Old slots are no longer visible; remove
    // them on a best-effort basis, including buckets that became empty.
    for(final bucket in changes){
      for(var slot=0;slot<2;slot++){
        if(slots[bucket]==slot)continue;
        try{await remove(uid,shardKey(key,bucket,slot));}catch(_){}
      }
    }
    return (stored:_StoredDownload(DownloadedSchoolCategory(
      rows:List.unmodifiable(rows.map(Map<String,dynamic>.unmodifiable)),
      savedAt:now,truncated:truncated,
    ),slots,legacy:false,serverCheckpoint:serverCheckpoint,extra:extra),writes:writes);
  }

  static Future<void> removeCategory(String uid,String category)async{
    final key=await _SchoolDownloadDisk.key(category);
    await remove(uid,key);
    for(var bucket=0;bucket<schoolDownloadShardCount;bucket++){
      for(var slot=0;slot<2;slot++){await remove(uid,shardKey(key,bucket,slot));}
    }
  }

  static Future<Map<String,int>> fileSizes(String uid)async{
    if(!supported)return {};
    if(_isAndroid)return (await _android.invokeMapMethod<String,int>('schoolDownloadFileSizes',{'uid':uid}))??{};
    final root=await _root(uid);
    if(!await root.exists())return {};
    final sizes=<String,int>{};
    await for(final file in root.list(followLinks:false)){
      if(file is File){
        final name=file.uri.pathSegments.last;
        if(name.startsWith('cache_sync_'))sizes[name]=await file.length();
      }
    }
    return sizes;
  }
  static Future<({int total,Map<String,int> categories})> usage(
      String uid,Iterable<String> categories)async{
    final files=await fileSizes(uid);
    final sizes=<String,int>{};
    for(final category in categories){
      final prefix=await key(category);
      sizes[category]=files.entries.where((e)=>e.key.startsWith('$prefix.')||
        e.key.startsWith('${prefix}_b')).fold<int>(0,(sum,e)=>sum+e.value);
    }
    return (total:files.values.fold<int>(0,(sum,n)=>sum+n),categories:sizes);
  }
}

/// Exercise the same encrypted checkpoint implementation using a mocked
/// native storage channel in unit tests (no Firebase account is needed).
@visibleForTesting
Future<int> writeSchoolDownloadCheckpointForTest(String uid,String category,String scope,
    List<Map<String,dynamic>> rows)async{
  final previous=await _SchoolDownloadDisk.readCategory(uid,category,scope);
  final delta=compareSchoolDownloads(previous?.data.rows??const [],rows);
  if(previous!=null&&!previous.legacy&&!delta.changed)return 0;
  final result=await _SchoolDownloadDisk.writeCategory(uid,category,scope,rows,
    DateTime.now(),false,previous,delta);
  return result.writes;
}

@visibleForTesting
Future<DownloadedSchoolCategory?> readSchoolDownloadCheckpointForTest(
    String uid,String category,String scope)async=>
  (await _SchoolDownloadDisk.readCategory(uid,category,scope))?.data;

@visibleForTesting
Future<({int total,Map<String,int> categories})> schoolDownloadUsageForTest(
    String uid,Iterable<String> categories)=>_SchoolDownloadDisk.usage(uid,categories);

@visibleForTesting
Future<void> removeSchoolDownloadCategoryForTest(String uid,String category)=>
    _SchoolDownloadDisk.removeCategory(uid,category);

/// Test the real atomic manifest when only the remote revision changes.
@visibleForTesting
Future<void> writeSchoolFeedCheckpointForTest(String uid,String category,String scope,
    SchoolFeedResult result)async{
  final previous=await _SchoolDownloadDisk.readCategory(uid,category,scope);
  final delta=compareSchoolDownloads(previous?.data.rows??const [],result.rows);
  await _SchoolDownloadDisk.writeCategory(uid,category,scope,result.rows,DateTime.now(),
    false,previous,delta,serverCheckpoint:result.checkpoint);
}

@visibleForTesting
Future<SchoolFeedCheckpoint?> readSchoolFeedCheckpointForTest(
    String uid,String category,String scope)async=>
  (await _SchoolDownloadDisk.readCategory(uid,category,scope))?.serverCheckpoint;

@visibleForTesting
Future<void> writeCashbookStorageForTest(String uid,String scope,List<Map<String,dynamic>> rows,
    Map<String,dynamic> extra)async{
  const category='cashbook-checkpoint-v1';
  final previous=await _SchoolDownloadDisk.readCategory(uid,category,scope,rowLimit:50000);
  await _SchoolDownloadDisk.writeCategory(uid,category,scope,rows,DateTime.now(),false,previous,
    compareSchoolDownloads(previous?.data.rows??const [],rows),extra:extra);
}

@visibleForTesting
Future<Map<String,dynamic>?> readCashbookStorageForTest(String uid,String scope)async{
  final stored=await _SchoolDownloadDisk.readCategory(uid,'cashbook-checkpoint-v1',scope,rowLimit:50000);
  return stored==null?null:{...?stored.extra,'rows':stored.data.rows};
}

/// Role-scoped persistent *read-only* workspace. It does not hand disk data
/// to the transaction, result publishing, payroll or editable record APIs.
/// A cached user profile may reopen a matching previously verified lease;
/// neither the profile nor an SDK cache snapshot can create a new lease.
class SchoolDownloads extends ChangeNotifier {
  SchoolDownloads._();
  static final instance=SchoolDownloads._();
  String? _uid,_scope;
  bool _verified=false;
  bool _lease=false;
  int? _leaseVerifiedAt;
  bool _paused=false;
  int _epoch=0;
  int _bytes=0;
  final _categoryBytes=<String,int>{};
  Set<String> _disabled={};
  int _retentionDays=7;
  SchoolDownloadHistory _history=const SchoolDownloadHistory();
  SchoolDownloadHistory _defaultHistory=const SchoolDownloadHistory();
  bool _policyBusy=false;
  bool _policyReady=false;
  Set<String> _categories={};
  final _data=<String,DownloadedSchoolCategory>{};
  final _stored=<String,_StoredDownload>{};
  final _stats=<String,SchoolDownloadSyncStats>{};
  final _tickets=<String,int>{};
  int _nextTicket=0;
  final _errors=<String,String>{};
  Future<void> _tail=Future<void>.value();
  static const _manifest='cache_sync_manifest';
  static const _policy='cache_sync_policy';
  bool get supported=>_SchoolDownloadDisk.supported;
  bool get serverVerified=>_verified;
  bool get paused=>_paused;
  int get diskBytes=>_bytes;
  Map<String,int> get categoryBytes=>Map.unmodifiable(_categoryBytes);
  int get retentionDays=>_retentionDays;
  SchoolDownloadHistory get history=>_history;
  /// Null while encrypted preferences are being restored or changed. The
  /// session must not start a broad historical query in that interval.
  SchoolDownloadHistory? queryHistory(String uid,String scope){
    if(_uid!=uid||_scope!=scope||!_currentAccount||_paused||_policyBusy)return null;
    if(_policyReady)return _history;
    return _errors['Storage']!=null?_defaultHistory:null;
  }
  bool get policyBusy=>_policyBusy;
  bool get canManageDownloads=>_currentAccount&&_policyReady&&_lease&&!_paused&&!_policyBusy&&
      (_verified||schoolDownloadFresh(_leaseVerifiedAt,DateTime.now()));
  bool categoryEnabled(String key)=>_categories.contains(key)&&!_disabled.contains(key);
  List<String> get categories=>List.unmodifiable(_categories);
  Map<String,String> get errors=>Map.unmodifiable(_errors);
  Map<String,SchoolDownloadSyncStats> get stats=>Map.unmodifiable(_stats);
  bool get _currentAccount=>_uid!=null&&FirebaseAuth.instance.currentUser?.uid==_uid;
  DownloadedSchoolCategory? category(String key){
    if(!_currentAccount||!_lease||!_policyReady||_paused||!categoryEnabled(key))return null;
    if(!_verified&&!schoolDownloadFresh(_leaseVerifiedAt,DateTime.now()))return null;
    final value=_data[key];
    final now=DateTime.now();
    if(value==null||!schoolDownloadFresh(value.savedAt.millisecondsSinceEpoch,now,retentionDays:_retentionDays))return null;
    if(!schoolHistoryCategory(key)||_history.period==SchoolHistoryPeriod.all)return value;
    return DownloadedSchoolCategory(rows:List.unmodifiable(value.rows.where((row)=>schoolHistoryIncludes(key,row,_history,schoolHistoryNow(now)))),
      savedAt:value.savedAt,truncated:value.truncated);
  }
  bool _current(int epoch,String uid)=>epoch==_epoch&&_uid==uid&&_currentAccount&&!_paused;
  Future<void> _queue(Future<void> Function() task){
    _tail=_tail.then((_)=>task()).catchError((Object error){
      debugPrint('School download storage operation failed: ${error.runtimeType}');
    });
    return _tail;
  }
  void activate(String uid,String scope,Iterable<String> categories,{required bool verified,
      SchoolDownloadHistory defaultHistory=const SchoolDownloadHistory()}){
    if(!supported||FirebaseAuth.instance.currentUser?.uid!=uid)return;
    final next=categories.where((key)=>schoolDownloadFields(key).isNotEmpty).toSet();
    if(_uid==uid&&_scope==scope&&_verified==verified&&setEquals(next,_categories))return;
    final oldUid=_uid;
    final changed=_uid!=uid||_scope!=scope||!setEquals(next,_categories);
    _uid=uid;_scope=scope;_verified=verified;_categories=next;_defaultHistory=defaultHistory;
    if(changed){
      _data.clear();_stored.clear();_stats.clear();_tickets.clear();_errors.clear();_bytes=0;_categoryBytes.clear();_lease=false;_leaseVerifiedAt=null;_paused=false;
      _disabled={};_retentionDays=7;_history=defaultHistory;_policyReady=false;_policyBusy=false;
    }
    final epoch=++_epoch;
    _policyReady=false;
    notifyListeners();
    _queue(()async{
      if(oldUid!=null&&oldUid!=uid)await _SchoolDownloadDisk.clear(oldUid);
      if(!_current(epoch,uid))return;
      try{
        final manifest=await _SchoolDownloadDisk.read(uid,_manifest);
        final policy=await _SchoolDownloadDisk.read(uid,_policy);
        if(!_current(epoch,uid))return;
        final matches=manifest?['scope']==scope&&
            schoolDownloadFresh(manifest?['verifiedAt'],DateTime.now());
        if(!matches){
          _lease=false;_leaseVerifiedAt=null;_data.clear();_stored.clear();_stats.clear();
          if(!verified){await _measure(uid,epoch);if(_current(epoch,uid))notifyListeners();return;}
          await _SchoolDownloadDisk.clear(uid);
        }
        if(!_current(epoch,uid))return;
        final checkedAt=verified?DateTime.now().millisecondsSinceEpoch:manifest!['verifiedAt'] as int;
        if(verified){
          await _SchoolDownloadDisk.write(uid,_manifest,{
            'scope':scope,'verifiedAt':checkedAt,
          });
        }
        if(!_current(epoch,uid))return;
        final preferences=schoolDownloadPolicy(policy,scope,next);
        _disabled=preferences.disabled;
        _retentionDays=preferences.retentionDays;
        _history=policy?['scope']==scope&&policy?['history'] is Map?
          SchoolDownloadHistory.fromMap(policy?['history']):_defaultHistory;
        // Retain same-scope preferences if re-verification recreated the cache.
        if(verified&&!matches&&policy?['scope']==scope)await _writePolicy(uid,scope);
        if(!_current(epoch,uid))return;
        _leaseVerifiedAt=checkedAt;
        _lease=true;
        final files=await _SchoolDownloadDisk.fileSizes(uid);
        for(final key in next){
          if(!_current(epoch,uid))return;
          try{
            final stored=categoryEnabled(key)?await _SchoolDownloadDisk.readCategory(uid,key,scope):null;
            if(!_current(epoch,uid))return;
            if(stored==null||!schoolDownloadFresh(stored.data.savedAt.millisecondsSinceEpoch,DateTime.now(),retentionDays:_retentionDays)){
              _stored.remove(key);_data.remove(key);
              final prefix=await _SchoolDownloadDisk.key(key);
              if(files.keys.any((name)=>name.startsWith('$prefix.')||name.startsWith('${prefix}_b'))){
                await _SchoolDownloadDisk.removeCategory(uid,key);
              }
              continue;
            }
            // Prune old dates from a rolling history window without
            // extending the saved-at timestamp or the account lease.
            final filtered=stored.data.rows.where((row)=>schoolHistoryIncludes(key,row,_history,schoolHistoryNow())).toList();
            final delta=compareSchoolDownloads(stored.data.rows,filtered);
            if(delta.changed){
              final result=await _SchoolDownloadDisk.writeCategory(uid,key,scope,filtered,
                stored.data.savedAt,stored.data.truncated,stored,delta);
              if(!_current(epoch,uid))return;
              _stored[key]=result.stored;_data[key]=result.stored.data;
            }else{
              _stored[key]=stored;_data[key]=stored.data;
            }
          }catch(_){if(_current(epoch,uid)){
            _stored.remove(key);_data.remove(key);_stats.remove(key);
            _errors[key]='Downloaded records unavailable';
          }}
        }
        await _measure(uid,epoch);
        if(_current(epoch,uid)){_policyReady=true;notifyListeners();}
      }catch(_){
        if(_current(epoch,uid)){
          _lease=false;_leaseVerifiedAt=null;_policyReady=false;_data.clear();_stored.clear();_stats.clear();_errors['Storage']='Encrypted local storage unavailable';notifyListeners();
        }
      }
    });
  }
  /// Called exclusively for a complete server-confirmed snapshot. Coalesce
  /// bursts by category; a newer snapshot supersedes queued older snapshots.
  void record(String key,Iterable<QueryDocumentSnapshot<Map<String,dynamic>>> docs,{bool sourceTruncated=false}){
    if(!supported||!_currentAccount||!_verified||_paused||!_categories.contains(key))return;
    final uid=_uid!,scope=_scope!,epoch=_epoch;
    final ticket=++_nextTicket;_tickets[key]=ticket;
    final now=DateTime.now();
    // Snapshot documents are immutable. Delay projection until this ticket
    // reaches the queue so superseded and disabled downloads do no row work.
    final source=docs is List<QueryDocumentSnapshot<Map<String,dynamic>>>?docs:
        List<QueryDocumentSnapshot<Map<String,dynamic>>>.of(docs);
    _queue(()async{
      if(!_current(epoch,uid)||!_verified||!_lease||!_policyReady||!categoryEnabled(key)||_tickets[key]!=ticket)return;
      try{
        final sourceLimit=key=='Staff'?500:schoolDownloadLimit;
        final sourceBounded=sourceTruncated||source.length>=sourceLimit;
        final matching=<Map<String,dynamic>>[];
        for(final doc in source){
          final row=projectSchoolDownloadRow(key,doc.id,doc.data());
          if(schoolHistoryIncludes(key,row,_history,schoolHistoryNow(now)))matching.add(row);
        }
        if(schoolHistoryCategory(key)){
          matching.sort((a,b){
            if(schoolFinanceHistoryCategory(key)){
              final first=schoolFinanceOutstanding(a),second=schoolFinanceOutstanding(b);
              if(first!=second)return first?-1:1;
            }
            final byDate=schoolHistorySortKey(key,b).compareTo(schoolHistorySortKey(key,a));
            return byDate!=0?byDate:(a['id'] as String).compareTo(b['id'] as String);
          });
        }
        final rows=matching.take(schoolDownloadLimit).toList();
        final truncated=sourceBounded||matching.length>schoolDownloadLimit;
        final previous=_stored[key];
        final delta=compareSchoolDownloads(previous?.data.rows??const [],rows);
        final refresh=previous==null||previous.legacy||
          now.difference(previous.data.savedAt)>=schoolDownloadCheckpointInterval||
          previous.data.truncated!=truncated||previous.serverCheckpoint!=null;
        var writes=0;
        var checkpoint=false;
        if(delta.changed||refresh){
          final result=await _SchoolDownloadDisk.writeCategory(uid,key,scope,rows,now,
            truncated,previous,delta);
          if(!_current(epoch,uid))return;
          if(categoryEnabled(key))_stored[key]=result.stored;
          writes=result.writes;checkpoint=true;
          await _measure(uid,epoch);
        }
        if(!_current(epoch,uid)||!categoryEnabled(key)||_tickets[key]!=ticket)return;
        final stored=_stored[key];
        if(stored==null)return;
        _data[key]=stored.data;
        _stats[key]=SchoolDownloadSyncStats(delta:delta,shardsWritten:writes,
          checkedAt:now,checkpointWritten:checkpoint);
        _errors.remove(key);notifyListeners();
      }catch(_){
        if(_current(epoch,uid)&&_tickets[key]==ticket){
          _errors[key]='Could not save encrypted download';notifyListeners();
        }
      }
    });
  }
  /// Explicit staging entry point for the trusted server change feed.
  /// Keep existing operational queries active until the producer, migration
  /// and rules are validated. Never treat these projections as live documents.
  /// Network reads happen outside the serialized encrypted-storage queue.
  Future<bool> refreshDirectoryFromFeed(String key,{
    required bool Function() currentScope,SchoolChangeFeedReader? reader,
  })async{
    if(!supported||!_currentAccount||!_verified||!_lease||!_policyReady||
        _paused||!categoryEnabled(key)||!schoolFeedCollections.containsKey(key)||
        !currentScope())return false;
    final uid=_uid!,scope=_scope!,epoch=_epoch;
    final ticket=++_nextTicket;_tickets[key]=ticket;
    bool current()=>_current(epoch,uid)&&_scope==scope&&_verified&&_lease&&
      _policyReady&&categoryEnabled(key)&&_tickets[key]==ticket&&currentScope();
    // Drain in-flight manifest writes before capturing the previous
    // checkpoint; the ticket invalidates any queued older snapshots.
    await _tail;
    if(!current())return false;
    final previous=_stored[key];
    final checkpoint=previous?.serverCheckpoint;
    final client=reader??SchoolChangeFeedReader();
    Future<SchoolFeedResult> baseline()=>client.readBaseline(
      category:key,uid:uid,scope:scope,current:current,
      project:(id,data)=>projectSchoolDownloadRow(key,id,data));
    late final SchoolFeedResult result;
    try{
      if(previous!=null&&checkpoint!=null&&!previous.data.truncated){
        try{
          result=await client.readChanges(category:key,uid:uid,scope:scope,
            current:current,checkpoint:checkpoint,rows:previous.data.rows);
        }on SchoolFeedResetRequired{
          if(!current())return false;
          result=await baseline();
        }
      }else{
        result=await baseline();
      }
    }catch(_){
      // Missing feed/rules/network: caller must use the ordinary verified
      // snapshot path. Do not extend the offline lease or publish partial rows.
      return false;
    }
    if(!current())return false;
    var committed=false;
    await _queue(()async{
      if(!current())return;
      try{
        final now=DateTime.now();
        final delta=compareSchoolDownloads(previous?.data.rows??const [],result.rows);
        final next=result.checkpoint;
        final cursorChanged=checkpoint==null||checkpoint.generation!=next.generation||
          checkpoint.revision!=next.revision||checkpoint.reconciledAt!=next.reconciledAt;
        final refresh=previous==null||previous.legacy||previous.data.truncated||
          now.difference(previous.data.savedAt)>=schoolDownloadCheckpointInterval;
        var writes=0;
        final save=delta.changed||cursorChanged||refresh;
        if(save){
          final saved=await _SchoolDownloadDisk.writeCategory(uid,key,scope,result.rows,
            now,false,previous,delta,serverCheckpoint:next);
          if(!current())return;
          _stored[key]=saved.stored;
          writes=saved.writes;
          await _measure(uid,epoch);
        }
        if(!current())return;
        final stored=_stored[key];
        if(stored==null)return;
        _data[key]=stored.data;
        _stats[key]=SchoolDownloadSyncStats(delta:delta,shardsWritten:writes,
          checkedAt:now,checkpointWritten:save);
        _errors.remove(key);
        committed=true;
        notifyListeners();
      }catch(_){
        if(current()){
          _errors[key]='Could not save server synchronization checkpoint';
          notifyListeners();
        }
      }
    });
    return committed;
  }

  void invalidate(String key){
    if(!_currentAccount||!_categories.contains(key))return;
    final uid=_uid!,epoch=_epoch;
    _tickets[key]=++_nextTicket;
    _data.remove(key);_stored.remove(key);_stats.remove(key);
    _errors[key]='Server access unavailable';notifyListeners();
    // Always perform a queued revocation before a subsequent activation
    // can restore the same account. Do not retain unauthorized old shards.
    _queue(()async{
      await _SchoolDownloadDisk.removeCategory(uid,key);
      await _measure(uid,epoch);
      if(_current(epoch,uid)){
        _data.remove(key);_stored.remove(key);_stats.remove(key);
        notifyListeners();
      }
    });
  }
  Future<void> _measure(String uid,int epoch)async{
    final usage=await _SchoolDownloadDisk.usage(uid,_categories);
    if(!_current(epoch,uid))return;
    _bytes=usage.total;
    _categoryBytes..clear()..addAll(usage.categories);
  }
  Future<void> _writePolicy(String uid,String scope)=>_SchoolDownloadDisk.write(uid,_policy,{
    'scope':scope,'disabled':_disabled.toList(),'retentionDays':_retentionDays,'history':_history.toMap(),
  });

  /// A download preference only controls local retention, not school
  /// permissions or the live operational query. Disabled copies are removed.
  Future<bool> setCategoryEnabled(String key,bool enabled)async{
    if(!canManageDownloads||!_categories.contains(key))return false;
    if(categoryEnabled(key)==enabled)return true;
    final uid=_uid!,scope=_scope!,epoch=_epoch;
    _policyBusy=true;
    if(enabled){_disabled.remove(key);}else{
      _disabled.add(key);_tickets[key]=++_nextTicket;
      _data.remove(key);_stored.remove(key);_stats.remove(key);
    }
    notifyListeners();
    var saved=false;
    await _queue(()async{
      if(!_current(epoch,uid))return;
      try{
        await _writePolicy(uid,scope);
        if(!enabled){
          await _SchoolDownloadDisk.removeCategory(uid,key);
          // Drop related short-lived portal projections as well. They will
          // only be recreated if the corresponding download is enabled.
          await _SchoolDownloadDisk.remove(uid,await _SchoolDownloadDisk.key('portal-overview-v1'));
          if(_current(epoch,uid)){_data.remove(key);_stored.remove(key);_stats.remove(key);}
        }
        await _measure(uid,epoch);
        if(_current(epoch,uid)){
          if(!enabled&&(_categoryBytes[key]??0)>0)throw StateError('Local category files remain.');
          saved=true;_errors.remove('Download preferences');
        }
      }catch(_){
        if(_current(epoch,uid))_errors['Download preferences']='Could not save download preferences or clear local files.';
      }finally{
        if(_current(epoch,uid)){_policyBusy=false;notifyListeners();}
      }
    });
    if(_uid==uid&&_scope==scope&&_policyBusy){_policyBusy=false;notifyListeners();}
    return saved;
  }

  /// Change only historical offline copies. Live query definitions are
  /// deliberately unchanged: they also supply operational screens.
  /// A wider selection is filled only from fresh verified snapshots.
  Future<bool> setHistory(SchoolDownloadHistory value)async{
    if(!canManageDownloads||!serverVerified||!value.valid)return false;
    final uid=_uid!,scope=_scope!,epoch=_epoch;
    _policyBusy=true;
    final affected=_categories.where(schoolHistoryCategory).toList();
    // Invalidate queued snapshots before replacing history. Old files
    // are not exposed as if they were a complete wider selection.
    for(final key in affected){
      _tickets[key]=++_nextTicket;_data.remove(key);_stats.remove(key);
    }
    _history=value;
    notifyListeners();
    var saved=false;
    await _queue(()async{
      if(!_current(epoch,uid))return;
      try{
        for(final key in affected){
          if(!_current(epoch,uid))return;
          // Delete the old snapshot to ensure the new window is not
          // confused with an incomplete snapshot of the previous window.
          _stored.remove(key);_data.remove(key);
          await _SchoolDownloadDisk.removeCategory(uid,key);
        }
        await _measure(uid,epoch);
        if(_current(epoch,uid)){
          if(affected.any((key)=>(_categoryBytes[key]??0)>0))throw StateError('Old history files remain.');
          await _writePolicy(uid,scope);
          if(_current(epoch,uid)){saved=true;_errors.remove('Download preferences');}
        }
      }catch(_){
        if(_current(epoch,uid))_errors['Download preferences']='Could not fully replace the history selection. Check storage status.';
      }finally{
        if(_current(epoch,uid)){_policyBusy=false;notifyListeners();}
      }
    });
    if(_uid==uid&&_scope==scope&&_policyBusy){_policyBusy=false;notifyListeners();}
    return saved;
  }

  /// Shorter retention never extends the existing seven-day account lease.
  Future<bool> setRetentionDays(int days)async{
    if(!canManageDownloads||!schoolDownloadRetentionOptions.contains(days))return false;
    if(_retentionDays==days)return true;
    final uid=_uid!,scope=_scope!,epoch=_epoch;
    _policyBusy=true;_retentionDays=days;notifyListeners();
    var saved=false;
    await _queue(()async{
      if(!_current(epoch,uid))return;
      try{
        await _writePolicy(uid,scope);
        for(final key in _data.keys.toList()){
          if(!_current(epoch,uid))return;
          if(!schoolDownloadFresh(_data[key]!.savedAt.millisecondsSinceEpoch,DateTime.now(),retentionDays:days)){
            _data.remove(key);_stored.remove(key);_stats.remove(key);
            await _SchoolDownloadDisk.removeCategory(uid,key);
          }
        }
        await _measure(uid,epoch);
        if(_current(epoch,uid)){saved=true;_errors.remove('Download preferences');}
      }catch(_){
        if(_current(epoch,uid))_errors['Download preferences']='Could not save cache retention or clear expired files.';
      }finally{
        if(_current(epoch,uid)){_policyBusy=false;notifyListeners();}
      }
    });
    if(_uid==uid&&_scope==scope&&_policyBusy){_policyBusy=false;notifyListeners();}
    return saved;
  }

  // A bounded encrypted cache for read-only teacher and parent overviews.
  // Cache reuse requires the live, verified account scope and does not
  // authorize any server write. Detailed modules remain server-authoritative.
  bool _portalAllowed(String uid,String role,String report){
    if(_uid!=uid||!_verified||!canManageDownloads||_scope?.split('|').skip(2).firstOrNull!=role)return false;
    final parts=report.split('/');
    String? category;
    if(role=='teacher'){
      if(parts.first=='salary')category='My salary bills';
      if(parts.first=='analytics'&&_categories.contains('My examinations'))category='My examinations';
    }else if(parts.length>=3&&['child','detail'].contains(parts.first)){
      if(parts[2]=='fees')category='Fee bills · '+parts[1];
      if(parts[2]=='attendance')category='Attendance · '+parts[1];
    }
    return category==null||categoryEnabled(category);
  }
  Future<Map<String,dynamic>> portalOverview(String role,String report,
      Future<Map<String,dynamic>> Function() load,{required Duration freshness,bool force=false})async{
    final uid=FirebaseAuth.instance.currentUser?.uid;
    if(uid==null)throw StateError('Sign in again.');
    if(!supported||!(const {'teacher','parent'}).contains(role))return load();
    // AuthGate activates the verified scope at the end of the first frame.
    await WidgetsBinding.instance.endOfFrame;
    // The first cached Firebase profile can precede server verification.
    // Wait briefly for the existing AuthGate listener; don't launch a
    // redundant profile/query scan simply because its first event is cached.
    if(_uid!=uid||!_verified){
      final ready=Completer<void>();
      void changed(){if(_uid==uid&&_verified&&!ready.isCompleted)ready.complete();}
      addListener(changed);
      try{changed();await ready.future.timeout(const Duration(seconds:3),onTimeout:(){});}
      finally{removeListener(changed);}
    }
    await _tail;
    if(FirebaseAuth.instance.currentUser?.uid!=uid)throw StateError('School account changed.');
    if(!_portalAllowed(uid,role,report))return load();
    final epoch=_epoch,scope=_scope;
    bool current()=>_current(epoch,uid)&&_portalAllowed(uid,role,report)&&_scope==scope;
    final key=await _SchoolDownloadDisk.key('portal-overview-v1');
    if(!force){
      try{
        final raw=await _SchoolDownloadDisk.read(uid,key);
        if(!current())throw StateError('School account changed.');
        final entries=raw?['entries'];
        final entry=raw?['scope']==scope&&entries is Map?entries[report]:null;
        if(entry is Map&&entry['savedAt'] is int&&entry['value'] is Map){
          if(portalCacheFresh(entry['savedAt'],DateTime.now(),freshness)){
            return {...Map<String,dynamic>.from(entry['value'] as Map),'cachedOverviewAt':entry['savedAt']};
          }
        }
      }catch(_){if(!current())throw StateError('School account changed.');}
    }
    final result=await load();
    if(!current())throw StateError('School account changed.');
    final savedAt=DateTime.now().millisecondsSinceEpoch;
    // Serialize the read/merge/write to avoid lost entries across parallel
    // dashboard reports. Only authorized read-only portal responses are saved.
    await _queue(()async{
      if(!current())return;
      Map<String,dynamic>? old;
      try{old=await _SchoolDownloadDisk.read(uid,key);}catch(_){}
      if(!current())return;
      final entries=<String,dynamic>{};
      if(old?['scope']==scope&&old?['entries'] is Map){
        for(final e in (old!['entries'] as Map).entries){
          if(e.key is String&&e.value is Map&&schoolDownloadFresh(e.value['savedAt'],DateTime.now(),retentionDays:1))entries[e.key as String]=e.value;
        }
      }
      entries.remove(report);
      entries[report]={'savedAt':savedAt,'value':result};
      while(entries.length>16)entries.remove(entries.keys.first);
      final payload={'scope':scope,'entries':entries};
      // Keep the new projection and evict older ones to remain bounded.
      // Unsupported field types simply keep that projection online-only.
      while(utf8.encode(jsonEncode(payload)).length>262144&&entries.length>1)entries.remove(entries.keys.first);
      if(utf8.encode(jsonEncode(payload)).length<=262144)await _SchoolDownloadDisk.write(uid,key,payload);
    });
    if(!current())throw StateError('School account changed.');
    return result;
  }

  // Messaging cache uses the same account/permission lease and encrypted
  // native storage as offline school records. A small encrypted index
  // commits chunk sets atomically and bounds total retained data.
  static const _chatIndex='chat-local-v1/index';
  static const _chatMaxBytes=40*1024*1024;
  bool chatAccess(String uid,{bool server=false}){
    if(_uid!=uid||!canManageDownloads||(server&&!_verified))return false;
    final parts=_scope?.split('|')??const <String>[];
    return parts.length>=4&&(parts[2]=='owner'||!parts[3].split(',').contains('messages:false'));
  }
  Future<void> waitChatStorage()async{
    await WidgetsBinding.instance.endOfFrame;
    await _tail;
  }
  Future<Map<String,dynamic>> _chatEntries(String uid,String scope)async{
    final index=await _SchoolDownloadDisk.read(uid,await _SchoolDownloadDisk.key(_chatIndex));
    if(index?['scope']!=scope||index?['entries'] is! Map)return {};
    return Map<String,dynamic>.from(index!['entries'] as Map);
  }
  Future<void> _removeChatChunks(String uid,Object? entry)async{
    if(entry is! Map||entry['keys'] is! List)return;
    for(final key in (entry['keys'] as List).whereType<String>()){
      try{await _SchoolDownloadDisk.remove(uid,key);}catch(_){}
    }
  }
  /// Read only the encrypted manifest, not the audio chunks. No server reads.
  Future<bool> hasChatLocal(String uid,String name)async{
    if(!supported)return false;
    await _tail;
    if(!chatAccess(uid))return false;
    final epoch=_epoch,scope=_scope!;
    var present=false;
    await _queue(()async{
      if(!_current(epoch,uid)||!chatAccess(uid)||_scope!=scope)return;
      final entries=await _chatEntries(uid,scope),entry=entries[name];
      present=entry is Map&&entry['expires'] is int&&
        entry['expires']>DateTime.now().millisecondsSinceEpoch&&entry['keys'] is List&&
        (entry['keys'] as List).isNotEmpty;
    });
    return present&&_current(epoch,uid)&&chatAccess(uid)&&_scope==scope;
  }
  Future<Map<String,dynamic>?> readChatLocal(String uid,String name)async{
    if(!supported)return null;
    await _tail;
    if(!chatAccess(uid))return null;
    final epoch=_epoch,scope=_scope!;
    Map<String,dynamic>? result;
    await _queue(()async{
      if(!_current(epoch,uid)||!chatAccess(uid)||_scope!=scope)return;
      final entries=await _chatEntries(uid,scope),entry=entries[name];
      if(entry is! Map||entry['expires'] is! int||entry['expires']<=DateTime.now().millisecondsSinceEpoch||
          entry['keys'] is! List)return;
      final bytes=BytesBuilder(copy:false);
      for(final key in (entry['keys'] as List).cast<String>()){
        final chunk=await _SchoolDownloadDisk.read(uid,key);
        if(chunk?['data'] is! String)return;
        bytes.add(base64Decode(chunk!['data'] as String));
        if(bytes.length>5*1024*1024)return;
      }
      if(!_current(epoch,uid)||!chatAccess(uid)||_scope!=scope)return;
      result=Map<String,dynamic>.from(jsonDecode(utf8.decode(bytes.takeBytes())) as Map);
    });
    return result;
  }
  Future<bool> saveChatLocal(String uid,String name,Map<String,dynamic> data,DateTime expires,{bool server=true})async{
    if(!supported)return false;
    await _tail;
    if(!chatAccess(uid,server:server)||!expires.isAfter(DateTime.now()))return false;
    final bytes=utf8.encode(jsonEncode(data));
    if(bytes.length>5*1024*1024)return false;
    final epoch=_epoch,scope=_scope!;
    var saved=false;
    await _queue(()async{
      if(!_current(epoch,uid)||!chatAccess(uid,server:server)||_scope!=scope)return;
      final entries=await _chatEntries(uid,scope);
      final previous=entries.remove(name);
      final obsolete=<Object?>[previous];
      final keys=<String>[];
      try{
        final nonce=DateTime.now().microsecondsSinceEpoch;
        for(var i=0;i<bytes.length;i+=600000){
          final key=await _SchoolDownloadDisk.key('chat-local-v1/$name/$nonce/$i');
          keys.add(key);
          await _SchoolDownloadDisk.write(uid,key,{'data':base64Encode(bytes.sublist(i,(i+600000).clamp(0,bytes.length).toInt()))});
        }
        entries[name]={'keys':keys,'bytes':bytes.length,'expires':expires.millisecondsSinceEpoch,'saved':nonce};
        for(final key in entries.keys.toList()){
          final e=entries[key];
          if(e is! Map||e['expires'] is! int||e['expires']<=DateTime.now().millisecondsSinceEpoch)obsolete.add(entries.remove(key));
        }
        int size()=>entries.values.fold<int>(0,(n,e)=>n+((e as Map)['bytes'] as int));
        while(entries.length>160||size()>_chatMaxBytes){
          final victim=entries.keys.where((k)=>k!=name).firstOrNull;
          if(victim==null)break;
          obsolete.add(entries.remove(victim));
        }
        if(!_current(epoch,uid)||!chatAccess(uid,server:server)||_scope!=scope)return;
        await _SchoolDownloadDisk.write(uid,await _SchoolDownloadDisk.key(_chatIndex),{'scope':scope,'entries':entries});
        saved=true;
        for(final old in obsolete){await _removeChatChunks(uid,old);}
      }finally{
        if(!saved)await _removeChatChunks(uid,{'keys':keys});
      }
    });
    return saved;
  }
  Future<void> removeChatLocal(String uid,String name,{bool prefix=false})async{
    if(!supported||_uid!=uid)return;
    final epoch=_epoch,scope=_scope;
    await _queue(()async{
      if(!_current(epoch,uid)||_scope!=scope||scope==null)return;
      final entries=await _chatEntries(uid,scope);
      final removed=<Object?>[];
      for(final key in entries.keys.toList()){
        if(prefix?key.startsWith(name):key==name)removed.add(entries.remove(key));
      }
      if(removed.isEmpty)return;
      await _SchoolDownloadDisk.write(uid,await _SchoolDownloadDisk.key(_chatIndex),{'scope':scope,'entries':entries});
      for(final old in removed){await _removeChatChunks(uid,old);}
    });
  }
  Future<void> pruneChatLocal(String uid)async{
    if(!supported||_uid!=uid||!chatAccess(uid))return;
    final epoch=_epoch,scope=_scope!;
    await _queue(()async{
      if(!_current(epoch,uid)||!chatAccess(uid)||_scope!=scope)return;
      final entries=await _chatEntries(uid,scope),expired=<Object?>[];
      for(final key in entries.keys.toList()){
        final e=entries[key];
        if(e is! Map||e['expires'] is! int||e['expires']<=DateTime.now().millisecondsSinceEpoch)expired.add(entries.remove(key));
      }
      if(expired.isEmpty)return;
      await _SchoolDownloadDisk.write(uid,await _SchoolDownloadDisk.key(_chatIndex),{'scope':scope,'entries':entries});
      for(final e in expired){await _removeChatChunks(uid,e);}
    });
  }

  // Cashbook checkpoints use the same atomic encrypted shard/manifest
  // protocol. Only authorized owner/principal scopes may access them.
  static const _cashbookCategory='cashbook-checkpoint-v1';
  bool cashbookAccessVerified(String uid)=>_uid==uid&&_verified&&canManageDownloads&&
    (const {'owner','principal'}).contains(_scope?.split('|').skip(2).firstOrNull)&&
    _categories.contains('Fee bills');
  Future<Map<String,dynamic>?> readCashbookCheckpoint(String uid)async{
    if(!supported)return null;
    await _tail;
    if(!cashbookAccessVerified(uid))return null;
    final epoch=_epoch,scope=_scope!;
    try{
      final stored=await _SchoolDownloadDisk.readCategory(uid,_cashbookCategory,scope,rowLimit:50000);
      if(!_current(epoch,uid)||!cashbookAccessVerified(uid)||stored==null||stored.data.truncated||stored.extra==null)return null;
      return {...stored.extra!,'rows':stored.data.rows,'savedAt':stored.data.savedAt.millisecondsSinceEpoch};
    }catch(_){return null;}
  }
  Future<void> saveCashbookCheckpoint(String uid,List<Map<String,dynamic>> rows,
      Map<String,dynamic> extra)async{
    if(!supported||rows.length>50000)return;
    await _tail;
    if(!cashbookAccessVerified(uid))return;
    final epoch=_epoch,scope=_scope!;
    await _queue(()async{
      if(!_current(epoch,uid)||!cashbookAccessVerified(uid))return;
      _StoredDownload? previous;
      try{previous=await _SchoolDownloadDisk.readCategory(uid,_cashbookCategory,scope,rowLimit:50000);}catch(_){}
      if(!_current(epoch,uid)||!cashbookAccessVerified(uid))return;
      final delta=compareSchoolDownloads(previous?.data.rows??const [],rows);
      if(previous!=null&&!delta.changed&&mapEquals(previous.extra,extra)&&
          DateTime.now().difference(previous.data.savedAt)<schoolDownloadCheckpointInterval)return;
      await _SchoolDownloadDisk.writeCategory(uid,_cashbookCategory,scope,rows,
        DateTime.now(),false,previous,delta,extra:extra);
    });
  }
  Future<void> invalidateCashbookCheckpoint(String uid)async{
    if(!supported||_uid!=uid)return;
    final epoch=_epoch;
    await _queue(()async{
      if(_current(epoch,uid))await _SchoolDownloadDisk.removeCategory(uid,_cashbookCategory);
    });
  }

  // Dashboard aggregates share the existing encrypted account storage and
  // lifecycle. Only the latest period for each fixed report is kept.
  static const _dashboardReports={'finance','attendance','inventory-categories','inventory-canteen','inventory-stationery','exams','academic'};
  Future<Map<String,dynamic>?> readDashboardAggregate(String uid,String report,String period)async{
    if(!_dashboardReports.contains(report)||!supported)return null;
    await _tail;
    if(_uid!=uid||!canManageDownloads||!_verified)return null;
    final epoch=_epoch,scope=_scope;
    try{
      final key=await _SchoolDownloadDisk.key('dashboard-aggregate-v1/'+report);
      final raw=await _SchoolDownloadDisk.read(uid,key);
      if(!_current(epoch,uid)||raw==null||raw['scope']!=scope||raw['period']!=period||
          !schoolDownloadFresh(raw['savedAt'],DateTime.now(),retentionDays:1))return null;
      return Map<String,dynamic>.from(raw['value'] as Map);
    }catch(_){return null;}
  }
  Future<void> saveDashboardAggregate(String uid,String report,String period,Map<String,dynamic> value)async{
    if(!_dashboardReports.contains(report)||!supported)return;
    await _tail;
    if(_uid!=uid||!canManageDownloads||!_verified)return;
    final epoch=_epoch,scope=_scope;
    await _queue(()async{
      if(!_current(epoch,uid)||!canManageDownloads)return;
      // No raw student, attendance-mark or payment documents are persisted.
      final key=await _SchoolDownloadDisk.key('dashboard-aggregate-v1/'+report);
      final payload={'scope':scope,'period':period,'savedAt':DateTime.now().millisecondsSinceEpoch,'value':value};
      if(utf8.encode(jsonEncode(payload)).length>65536)return;
      await _SchoolDownloadDisk.write(uid,key,payload);
    });
  }

  // The latest few administrator attendance registers are encrypted with the
  // same account/scope lease as general downloads. These are display-only
  // snapshots; never restore them as authority for writing marks.
  bool _attendanceCacheAllowed(String uid)=>_uid==uid&&_verified&&canManageDownloads&&
    _categories.contains('Students')&&_categories.contains('Classes')&&categoryEnabled('Students');
  Future<Map<String,dynamic>?> readAttendanceRegister(String uid,String id)async{
    if(!supported||!_attendanceCacheAllowed(uid))return null;
    await _tail;
    if(!_attendanceCacheAllowed(uid))return null;
    final epoch=_epoch,scope=_scope;
    try{
      final key=await _SchoolDownloadDisk.key('attendance-registers-v1');
      final raw=await _SchoolDownloadDisk.read(uid,key);
      if(!_current(epoch,uid)||!_attendanceCacheAllowed(uid)||raw?['scope']!=scope)return null;
      final records=raw?['registers'];
      if(records is! Map)return null;
      final row=records[id];
      if(row is! Map||!schoolDownloadFresh(row['savedAt'],DateTime.now(),retentionDays:1))return null;
      return Map<String,dynamic>.from(row);
    }catch(_){return null;}
  }
  Future<void> saveAttendanceRegister(String uid,String id,Map<String,dynamic> value)async{
    if(!supported||!_attendanceCacheAllowed(uid))return;
    final epoch=_epoch,scope=_scope;
    await _queue(()async{
      if(!_current(epoch,uid)||!_attendanceCacheAllowed(uid))return;
      final key=await _SchoolDownloadDisk.key('attendance-registers-v1');
      Map<String,dynamic>? old;
      try{old=await _SchoolDownloadDisk.read(uid,key);}catch(_){}
      if(!_current(epoch,uid)||!_attendanceCacheAllowed(uid))return;
      final registers=<String,dynamic>{};
      if(old?['scope']==scope&&old?['registers'] is Map){
        for(final e in (old!['registers'] as Map).entries){
          if(e.key is String&&e.value is Map&&schoolDownloadFresh(e.value['savedAt'],DateTime.now(),retentionDays:1))registers[e.key as String]=e.value;
        }
      }
      registers.remove(id);
      registers[id]={...value,'savedAt':DateTime.now().millisecondsSinceEpoch};
      while(registers.length>8)registers.remove(registers.keys.first);
      var payload={'scope':scope,'registers':registers};
      while(utf8.encode(jsonEncode(payload)).length>262144&&registers.length>1){registers.remove(registers.keys.first);payload={'scope':scope,'registers':registers};}
      if(utf8.encode(jsonEncode(payload)).length>262144)return;
      await _SchoolDownloadDisk.write(uid,key,payload);
    });
  }

  /// Clear only general downloads; the teacher's durable outbox is untouched.
  Future<bool> clearAndPause()async{
    final uid=_uid;
    final epoch=++_epoch;
    _paused=true;_lease=false;_leaseVerifiedAt=null;_policyReady=false;_policyBusy=true;
    _data.clear();_stored.clear();_stats.clear();_tickets.clear();_errors.clear();
    notifyListeners();
    var cleared=uid==null;
    await _queue(()async{
      if(uid==null)return;
      try{
        await _SchoolDownloadDisk.clear(uid);
        final sizes=await _SchoolDownloadDisk.fileSizes(uid);
        cleared=sizes.isEmpty;
        if(_epoch==epoch&&_uid==uid){
          _bytes=sizes.values.fold<int>(0,(n,size)=>n+size);
          _categoryBytes.clear();
          if(!cleared)_errors['Storage']='Some encrypted files could not be removed.';
        }
      }catch(_){
        if(_epoch==epoch&&_uid==uid)_errors['Storage']='Could not verify local cache removal.';
      }
    });
    if(_epoch==epoch&&_uid==uid){_policyBusy=false;notifyListeners();}
    return cleared;
  }
  void resume(){
    if(!_paused)return;
    final uid=_uid,scope=_scope,verified=_verified,keys=Set<String>.of(_categories);
    _paused=false;
    if(uid==null||scope==null){notifyListeners();return;}
    _scope=null;
    activate(uid,scope,keys,verified:verified,defaultHistory:_defaultHistory);
  }
  /// Logout/revocation clears local copies. Widget disposal does not erase
  /// encrypted downloads, allowing an ordinary restart to restore them.
  void end({required bool purge}){
    final uid=_uid;
    ++_epoch;_uid=null;_scope=null;_verified=false;_lease=false;_leaseVerifiedAt=null;_paused=false;
    _categories={};_disabled={};_retentionDays=7;_history=const SchoolDownloadHistory();_defaultHistory=const SchoolDownloadHistory();_policyReady=false;_policyBusy=false;_data.clear();_stored.clear();_stats.clear();_tickets.clear();_errors.clear();_bytes=0;_categoryBytes.clear();notifyListeners();
    if(purge&&uid!=null)_queue(()=>_SchoolDownloadDisk.clear(uid));
  }
}
