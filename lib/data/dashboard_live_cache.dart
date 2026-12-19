import 'dart:async';
import 'dart:math' as math;
import 'database_usage.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'school_downloads.dart';
import 'analytics_period.dart';
import 'school_user_service.dart';

String dashboardPeriodKey(AnalyticsPeriod p)=>'${p.scope.name}/${p.year}/${p.month}';

/// Owner dashboard: saved aggregates first; bounded live queries only when needed.
/// Failed listeners stay failed until explicit refresh, never a ten-second retry loop.
class DashboardLiveCache {
  DashboardLiveCache({required this.onChanged});
  final void Function(Set<String>) onChanged;
  final _entries=<String,_DashboardQuery>{};
  final _dirty=<String>{};
  final _restored=<String>{};
  final _memoryAggregates=<String,Map<String,dynamic>>{};
  bool _forceRefresh=false;
  static const queryLimit=2000;
  static const registerReadLimit=4000;
  int _registerBudget=registerReadLimit;
  bool _quotaBlocked=false;
  final _registers=<String,({Object? version,Future<List<QueryDocumentSnapshot<Map<String,dynamic>>>> rows})>{};
  Timer? _timer;
  StreamSubscription<User?>? _authChanges;
  String? _uid;
  bool _closed=false;
  int _generation=0;
  bool get _valid=>!_closed&&_uid!=null&&FirebaseAuth.instance.currentUser?.uid==_uid;

  void start(){
    if(_closed)return;
    _uid=FirebaseAuth.instance.currentUser?.uid;
    _authChanges??=FirebaseAuth.instance.authStateChanges().listen((u){
      if(u?.uid!=_uid){reset(clearAccount:true);_uid=null;onChanged({'finance','attendance','inventory','exams','academic'});}
    });
    _timer??=Timer.periodic(const Duration(seconds:10),(_)=>flush());
  }
  void flush(){
    if(!_valid||_dirty.isEmpty)return;
    final changed=Set<String>.of(_dirty);_dirty.clear();onChanged(changed);
  }
  void reset({bool forceRefresh=false,bool clearAccount=false}){
    _generation++;
    for(final e in _entries.values){e.close();}
    _entries.clear();_dirty.clear();_restored.clear();
    _forceRefresh=forceRefresh;
    if(forceRefresh||clearAccount){_registerBudget=registerReadLimit;_quotaBlocked=false;}
    if(clearAccount){_registers.clear();_memoryAggregates.clear();}
  }
  void dispose(){
    _closed=true;_timer?.cancel();unawaited(_authChanges?.cancel());reset(clearAccount:true);
  }
  void _check(){if(!_valid)throw StateError('Dashboard account changed.');}

  Future<List<QueryDocumentSnapshot<Map<String,dynamic>>>> read(
    String group,String key,Query<Map<String,dynamic>> query,{int limit=queryLimit}) async{
    _check();
    final gen=_generation;
    limit=math.min(limit,queryLimit);
    final id='$group/$key';
    final existing=_entries[id];
    if(existing!=null){
      final rows=await existing.read();
      DatabaseUsage.instance.record('Analytics',cacheHits:1);
      _check();if(gen!=_generation)throw StateError('Dashboard period changed.');
      return rows;
    }
    if(_quotaBlocked)throw FirebaseException(plugin:'cloud_firestore',code:'resource-exhausted',message:'Dashboard reads paused. Refresh after the quota resets.');
    // One subscription per selected-period query, shared by all charts.
    final entry=_DashboardQuery();
    _entries[id]=entry;
    entry.subscription=query.limit(limit+1).snapshots(includeMetadataChanges:true).listen((snapshot){
      if(!_valid||gen!=_generation||!identical(_entries[id],entry))return;
      if(snapshot.metadata.isFromCache||snapshot.metadata.hasPendingWrites){entry.needsComparison=true;return;}
      if(snapshot.docs.length>limit){
        entry.fail(StateError('Dashboard query exceeds the low-read limit ($limit records). Select a smaller period or open the detailed report.'));
        unawaited(entry.subscription?.cancel());
        _dirty.add(group);return;
      }
      final hadValue=entry.rows!=null;
      DatabaseUsage.instance.record('Analytics',reads:hadValue?snapshot.docChanges.where((d)=>d.type!=DocumentChangeType.removed).length:math.max(1,snapshot.docs.length),queries:hadValue?0:1,listenerEvents:1);
      final recovered=entry.error!=null;
      final changed=entry.rows!=null&&(snapshot.docChanges.isNotEmpty||entry.needsComparison)&&!sameDashboardDocuments(entry.rows!,snapshot.docs);
      entry.needsComparison=false;
      entry.accept(snapshot.docs);
      if(recovered||(hadValue&&changed)||entry.timedOut){entry.timedOut=false;_dirty.add(group);}
    },onError:(Object error,StackTrace stack)async{
      if(!_valid||gen!=_generation)return;
      // Some native clients reject a live query but accept a normal read.
      // Try at most one bounded server read, never a recurring retry.
      if(error is FirebaseException&&error.code=='invalid-argument'&&entry.rows==null&&entry.error==null&&!entry.fallbackAttempted&&!_quotaBlocked){
        entry.fallbackAttempted=true;
        unawaited(entry.subscription?.cancel());
        try{
          final snap=await query.limit(limit+1).get(const GetOptions(source:Source.server)).timeout(const Duration(seconds:12));
          if(!_valid||gen!=_generation||entry.error!=null)return;
          DatabaseUsage.instance.record('Analytics',reads:math.max(1,snap.docs.length),queries:1);
          if(snap.docs.length>limit)throw StateError('Dashboard query exceeds the low-read limit. Select a smaller period.');
          entry.accept(snap.docs);
          return;
        }catch(e){error=e;}
        if(!_valid||gen!=_generation||entry.error!=null)return;
      }
      entry.fail(error);
      _dirty.add(group);
      // Keep the failed entry: subsequent chart rebuilds must not resubscribe.
      if(error is FirebaseException&&error.code=='resource-exhausted')_quotaBlocked=true;
      debugPrint('Dashboard $group/$key: ${error is FirebaseException?error.code:error.runtimeType}');
      unawaited(entry.subscription?.cancel());
    });
    final rows=await entry.read();
    _check();if(gen!=_generation)throw StateError('Dashboard period changed.');
    return rows;
  }

  /// A verified saved aggregate prevents a full dashboard rescan on startup
  /// or when revisiting a period. Explicit Refresh overrides the saved copy.
  Future<T> aggregate<T>(String group,String report,String period,
      Future<T> Function() load,Map<String,dynamic> Function(T) encode,
      T Function(Map<String,dynamic>) decode)async{
    _check();
    final uid=_uid!,generation=_generation,key='$report/$period';
    bool current()=>_valid&&_generation==generation;
    final store=SchoolDownloads.instance;
    final first=_restored.add(key);
    Map<String,dynamic>? saved=_memoryAggregates[key];
    if(saved==null&&uid==schoolOwnerUid){
      saved=await store.readDashboardAggregate(uid,report,period).timeout(const Duration(seconds:2),onTimeout:()=>null);
    }
    if(!current())throw StateError('Dashboard period changed.');
    if(first&&!_forceRefresh&&saved!=null){
      try{
        final value=decode(saved);
        DatabaseUsage.instance.record('Analytics',cacheHits:1);
        return value;
      }catch(_){/* Invalid aggregate: query verified records once. */}
    }
    try{
      final value=await load();
      if(!current())throw StateError('Dashboard period changed.');
      final payload=encode(value);
      _memoryAggregates[key]=payload;
      if(_memoryAggregates.length>28)_memoryAggregates.remove(_memoryAggregates.keys.first);
      if(uid==schoolOwnerUid)unawaited(store.saveDashboardAggregate(uid,report,period,payload).catchError((Object _){}));
      return value;
    }catch(error){
      if(!current())rethrow;
      // Never conceal permission/identity errors with a previous snapshot.
      final transient=error is TimeoutException||error is FirebaseException&&
        ['resource-exhausted','unavailable','deadline-exceeded','network-request-failed'].contains(error.code);
      if(transient&&saved!=null)return decode(saved);
      rethrow;
    }
  }

  /// Normal attendance writes update the parent register's lastEditedAt in
  /// the same batch. Only a changed register needs a fresh marks query.
  Future<List<QueryDocumentSnapshot<Map<String,dynamic>>>> register(
    QueryDocumentSnapshot<Map<String,dynamic>> day) async{
    _check();
    final generation=_generation,path=day.reference.path,version=day.data()['lastEditedAt'];
    final old=_registers[path];
    if(version!=null&&old!=null&&old.version==version)return old.rows;
    if(_quotaBlocked)throw FirebaseException(plugin:'cloud_firestore',code:'resource-exhausted');
    if(_registerBudget<=0)throw StateError('Dashboard attendance read budget reached. Use a smaller period or the detailed Attendance reports.');
    final take=math.min(1001,_registerBudget);
    _registerBudget-=take; // Reserve before the request; concurrent registers cannot exceed the cap.
    final future=day.reference.collection('marks').limit(take).get(const GetOptions(source:Source.server))
      .timeout(const Duration(seconds:30)).then((s){
        _check();if(generation!=_generation)throw StateError('Dashboard period changed.');
        final charged=math.max(1,s.docs.length);
        DatabaseUsage.instance.record('Analytics',reads:charged,queries:1);
        _registerBudget+=take-charged;
        if(s.docs.length==take)throw StateError('Dashboard attendance read budget or register limit reached. Select a smaller period.');
        return s.docs;
      });
    _registers[path]=(version:version,rows:future);
    if(_registers.length>500)_registers.remove(_registers.keys.first);
    try{return await future;}catch(error){
      if(error is FirebaseException&&error.code=='resource-exhausted')_quotaBlocked=true;
      if(identical(_registers[path]?.rows,future))_registers.remove(path);
      rethrow;
    }
  }
}

class _DashboardQuery {
  _DashboardQuery();
  bool needsComparison=false,timedOut=false,fallbackAttempted=false;
  List<QueryDocumentSnapshot<Map<String,dynamic>>>? rows;
  Object? error;
  StreamSubscription<QuerySnapshot<Map<String,dynamic>>>? subscription;
  final _first=Completer<List<QueryDocumentSnapshot<Map<String,dynamic>>>>();
  Future<List<QueryDocumentSnapshot<Map<String,dynamic>>>> read(){
    if(error!=null)return Future.error(error!);
    if(rows!=null)return Future.value(rows!);
    return _first.future.timeout(const Duration(seconds:20),onTimeout:(){
      final failure=TimeoutException('Waiting for verified dashboard data.');
      fail(failure);unawaited(subscription?.cancel());throw failure;
    });
  }
  void accept(List<QueryDocumentSnapshot<Map<String,dynamic>>> value){
    rows=List.unmodifiable(value);error=null;
    if(!_first.isCompleted)_first.complete(rows!);
  }
  void fail(Object e){
    error=e;rows=null;
    if(!_first.isCompleted)_first.completeError(e);
  }
  void close(){
    unawaited(subscription?.cancel());
    rows=null;
    if(!_first.isCompleted)_first.completeError(StateError('Dashboard query closed.'));
  }
}

bool _sameValue(Object? a,Object? b){
  if(identical(a,b))return true;
  if(a is Map&&b is Map)return a.length==b.length&&a.keys.every((k)=>b.containsKey(k)&&_sameValue(a[k],b[k]));
  if(a is List&&b is List)return a.length==b.length&&List.generate(a.length,(i)=>_sameValue(a[i],b[i])).every((v)=>v);
  return a==b;
}
@visibleForTesting
bool sameDashboardDocuments(List<QueryDocumentSnapshot<Map<String,dynamic>>> a,List<QueryDocumentSnapshot<Map<String,dynamic>>> b){
  if(a.length!=b.length)return false;
  final byId={for(final d in a)d.id:d.data()};
  return b.every((d)=>byId.containsKey(d.id)&&_sameValue(byId[d.id],d.data()));
}
