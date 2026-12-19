import 'dart:async';
import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'school_downloads.dart';
import 'database_usage.dart';
import 'school_download_history.dart';
import 'parent_attendance_query.dart';
import 'finance_history_query.dart';
import 'school_change_feed.dart';
import 'school_listener_demand.dart';
import 'school_startup_prefetch.dart';
import 'school_admin_client.dart';
import 'cashbook_session_cache.dart';
import 'school_user_service.dart' show schoolOwnerUid;

/// Session-only read cache. Never trust a disk snapshot from a previous user.
/// Firestore remains the source of truth; no writes are queued here.
class SchoolSyncSession extends ChangeNotifier {
  SchoolSyncSession._(){SchoolDownloads.instance.addListener(_scheduleHistoryQueries);}
  static final instance=SchoolSyncSession._();
  String? _scope;
  String? _uid;
  int _generation=0;
  bool _profileVerified=false;
  bool _requestedVerified=false;
  final _lastServer=<String,QuerySnapshot<Map<String,dynamic>>>{};
  final _subscriptions=<String,StreamSubscription<QuerySnapshot<Map<String,dynamic>>>>{};
  // Operational snapshots already own the document data. Do not retain a
  // second map of every full record just to count and size the cache.
  final _estimatedCategoryBytes=<String,int>{};
  final _snapshots=<String,List<QueryDocumentSnapshot<Map<String,dynamic>>>>{};
  final _errors=<String,String>{};
  final _updated=<String,DateTime>{};
  // A small number of explicitly opened mark registers may remain live for
  // this verified session. Do not prefetch every examination's marks.
  final _onDemandQueries=<String,Query<Map<String,dynamic>>>{};
  static const _maxMarkRegisters=6;
  final _demand=SchoolListenerDemand();
  final _startupPrefetch=SchoolStartupPrefetch();
  int get pendingStartupQueries=>_startupPrefetch.pendingCount;
  final _idleTimers=<String,Timer>{};
  final _manualTimers=<String,Timer>{};
  bool _onDemandDirectories=true;
  bool _onDemandHistory=false;
  bool get onDemandDirectories=>_onDemandDirectories;
  int get activeListenerCount=>_subscriptions.length;
  bool isDeferredCategory(String key)=>(_onDemandDirectories&&schoolOnDemandCategory(key))||(_onDemandHistory&&_historicalQuery(key));
  bool _categoryRequested(String key)=>_requestedQueries.containsKey(key)||_historyBaseQueries?.containsKey(key)==true;
  void _startCategory(String key){
    for(final entry in _requestedQueries.entries.toList()){
      if(_logicalKey(entry.key)==key&&!_subscriptions.containsKey(entry.key))_subscribe(entry.key,entry.value,_generation);
    }
  }
  bool retainCategory(String key){
    if(!verified||!_enabled||!isDeferredCategory(key)||!_categoryRequested(key))return false;
    _idleTimers.remove(key)?.cancel();_demand.acquire(key);
    _startCategory(key);return true;
  }
  void releaseCategory(String key){_demand.release(key);_scheduleIdle(key);}
  bool _idleManaged(String key)=>_onDemandQueries.containsKey(key)||isDeferredCategory(key);
  bool _hasDemand(String key)=>_demand.hasDemand(key);
  bool waitingForDownload(String key)=>_demand.downloading(key);
  bool canRequestDownload(String key)=>_enabled&&verified&&SchoolDownloads.instance.categoryEnabled(key)&&
    (hasLiveCategory(key)||isDeferredCategory(key)&&_categoryRequested(key))&&!waitingForDownload(key);

  void setOnDemandDirectories(bool value){
    if(!verified||!_enabled||_onDemandDirectories==value)return;
    _onDemandDirectories=value;
    for(final entry in _requestedQueries.entries.toList()){
      final key=entry.key;
      if(_branch(key)||_historicalQuery(key))continue;
      if(isDeferredCategory(key)){
        if(!_hasDemand(key))_stopIdle(key);
      }else if(!_subscriptions.containsKey(key)){
        _subscribe(key,entry.value,_generation);
      }
    }
    notifyListeners();
  }
  void _stopIdle(String key){
    if(!_idleManaged(key)||_hasDemand(key))return;
    _idleTimers.remove(key)?.cancel();
    final sources=_subscriptions.keys.where((source)=>_logicalKey(source)==key).toList();
    for(final source in sources){
      _subscriptionTokens.remove(source);
      final old=_subscriptions.remove(source);
      if(old!=null)unawaited(old.cancel());
      _lastServer.remove(source);
    }
    _snapshots.remove(key);_updated.remove(key);
    _estimatedCategoryBytes.remove(key);_errors.remove(key);
    _onDemandQueries.remove(key);
    notifyListeners();
  }
  void _scheduleIdle(String key){
    _idleTimers.remove(key)?.cancel();
    if(!_idleManaged(key)||_hasDemand(key))return;
    final generation=_generation;
    _idleTimers[key]=Timer(const Duration(seconds:30),(){
      _idleTimers.remove(key);
      if(generation==_generation)_stopIdle(key);
    });
  }
  void _finishManual(String key){
    _manualTimers.remove(key)?.cancel();
    if(!_demand.finishDownload(key))return;
    _scheduleIdle(key);
  }
  bool _enabled=true;
  String? _requestedScope;
  String? _requestedUid;
  Map<String,Query<Map<String,dynamic>>> _requestedQueries={};
  Map<String,Query<Map<String,dynamic>>>? _historyBaseQueries;
  final _querySignatures=<String,String>{};
  final _financeFallbackSources=<String>{};
  final _subscriptionTokens=<String,int>{};
  int _subscriptionSerial=0;
  static const _outstandingSuffix='\u0000outstanding';
  static const _paidSuffix='\u0000paid';
  static String _logicalKey(String key)=>key.split('\u0000').first;
  static bool _branch(String key)=>key.contains('\u0000');
  static bool _historicalQuery(String key)=>key.startsWith('Attendance · ')||financeHistoryCategory(key);
  bool _historyReconcileScheduled=false;
  Timer? _historyTimer;
  // Explicit session-only pilot, never enabled by a normal release build.
  static const directoryPilotBuild=bool.fromEnvironment('DIRECTORY_FEED_PILOT')&&SchoolAdminClient.atomicDirectoryWrites;
  final _directoryPilot=<String>{};
  final _directoryBusy=<String>{};
  bool get directoryPilotAvailable=>directoryPilotBuild&&_enabled&&verified&&_uid==schoolOwnerUid;
  bool directoryPilotActive(String key)=>directoryPilotAvailable&&_directoryPilot.contains(key);
  bool directoryPilotBusy(String key)=>_directoryBusy.contains(key);
  bool canRefreshDirectory(String key)=>directoryPilotAvailable&&schoolFeedCollections.containsKey(key)&&
    SchoolDownloads.instance.canManageDownloads&&SchoolDownloads.instance.serverVerified&&
    SchoolDownloads.instance.categoryEnabled(key)&&!directoryPilotBusy(key);

  /// Keep operational listeners intact. Pilot copies refresh on demand; the
  /// user may return to the ordinary verified snapshot at any time.
  Future<bool> refreshPilotDirectory(String key)async{
    if(!canRefreshDirectory(key))return false;
    final generation=_generation,scope=_scope,uid=_uid;
    final downloads=SchoolDownloads.instance;
    _directoryPilot.add(key);_directoryBusy.add(key);notifyListeners();
    bool current()=>generation==_generation&&scope==_scope&&uid==_uid&&
      directoryPilotAvailable&&_directoryPilot.contains(key)&&downloads.categoryEnabled(key);
    var success=false;
    try{
      success=await downloads.refreshDirectoryFromFeed(key,currentScope:current);
      return success&&current();
    }finally{
      if(generation==_generation&&scope==_scope&&uid==_uid){
        _directoryBusy.remove(key);
        if(!success||!current()){
          _directoryPilot.remove(key);
          // Ordinary fallback is an already verified operational snapshot,
          // not the SDK's unverified cache. No new full query is required.
          if(hasLiveCategory(key)&&downloads.categoryEnabled(key))saveLiveDownload(key);
        }
        notifyListeners();
      }
    }
  }
  bool get enabled=>_enabled;
  List<String> get categories=>List.unmodifiable([...?_historyBaseQueries?.keys,..._requestedQueries.keys.where((key)=>!_branch(key)),..._onDemandQueries.keys].toSet());
  Map<String,int> get counts=>{for(final e in _snapshots.entries)e.key:e.value.length};
  Map<String,String> get errors=>Map.unmodifiable(_errors);
  Set<String> get financeFallbackCategories=>_financeFallbackSources.map(_logicalKey).toSet();
  Map<String,DateTime> get updated=>Map.unmodifiable(_updated);
  int get estimatedBytes {
    // Encode only categories whose verified data changed, and only when
    // storage settings actually request the estimate.
    var total=0;
    for(final entry in _snapshots.entries){
      total+=_estimatedCategoryBytes.putIfAbsent(entry.key,(){
        try{
          return utf8.encode(jsonEncode({for(final doc in entry.value)doc.id:doc.data()},
            toEncodable:(value)=>value.toString())).length;
        }catch(_){return 0;}
      });
    }
    return total;
  }
  bool get _sameAccount=>_uid!=null&&_uid==FirebaseAuth.instance.currentUser?.uid;
  bool get verified=>_profileVerified&&_sameAccount;
  // Cache consumers must bind all read-only reuse to this verified session.
  int? get verifiedGeneration=>verified?_generation:null;
  int get leaseGeneration=>_generation;
  /// True only for a currently server-confirmed operational query. A disk
  /// snapshot or an SDK cache-only event never enables editing.
  bool hasLiveCategory(String key)=>_enabled&&verified&&
      !_errors.containsKey(key)&&_snapshots.containsKey(key)&&
      (!_historicalQuery(key)||_historyBaseQueries==null||_historyCurrent(key));
  /// Queue a local download from the currently verified query, without
  /// restarting all Firestore listeners or spending additional reads.
  bool saveLiveDownload(String key){
    if(directoryPilotBusy(key))return false;
    _directoryPilot.remove(key);
    if(_historicalQuery(key)&&_historyBaseQueries!=null){
      _reconcileHistoryQueries();
      if(!_historyCurrent(key))return false;
    }
    if(!SchoolDownloads.instance.categoryEnabled(key))return false;
    if(!hasLiveCategory(key)){
      if(!canRequestDownload(key))return false;
      _demand.beginDownload(key);
      _idleTimers.remove(key)?.cancel();
      _startCategory(key);
      final generation=_generation;
      // A stalled verification cannot retain an otherwise unused listener.
      _manualTimers[key]=Timer(const Duration(seconds:20),(){
        if(generation==_generation&&_demand.downloading(key)){
          _finishManual(key);notifyListeners();
        }
      });
      notifyListeners();
      return true;
    }
    SchoolDownloads.instance.record(key,_snapshots[key]!,sourceTruncated:_financeTruncated(key));
    notifyListeners();
    return true;
  }
  /// Reuse an identical, verified query without another Firestore listener.
  /// A query from a different Firebase app or with different filters cannot match.
  Stream<List<QueryDocumentSnapshot<Map<String,dynamic>>>>? watchQuery(
      Query<Map<String,dynamic>> query){
    if(!_sameAccount||!_enabled)return null;
    final matches=[..._requestedQueries.entries,..._onDemandQueries.entries].where((e)=>!_branch(e.key)&&e.value==query);
    if(matches.isEmpty)return null;
    final key=matches.first.key;
    final generation=_generation;
    int? token;
    var acquired=false;
    // Register before emitting so a change cannot be lost between initial
    // delivery and subscription. Invalidate instead of returning stale rows.
    late StreamController<List<QueryDocumentSnapshot<Map<String,dynamic>>>> controller;
    var hasValue=false;
    List<QueryDocumentSnapshot<Map<String,dynamic>>>? previous;
    void publish(){
      if(controller.isClosed)return;
      if(generation!=_generation||!_sameAccount||!_enabled||_subscriptionTokens[key]!=token){
        controller.addError(StateError('School session changed. Reopen this screen.'));
        unawaited(controller.close());return;
      }
      if(!_profileVerified||(_historicalQuery(key)&&_historyBaseQueries!=null&&!_historyCurrent(key))){
        if(hasValue){hasValue=false;previous=null;controller.addError(StateError('Waiting for verified school account.'));}
        return;
      }
      if(_errors.containsKey(key)){
        controller.addError(StateError(_errors[key]!));return;
      }
      final current=_snapshots[key];
      if(current==null){
        if(hasValue){hasValue=false;previous=null;controller.addError(StateError('Waiting for verified school records.'));}
        return;
      }
      if(identical(current,previous))return;
      previous=current;hasValue=true;controller.add(current);
    }
    controller=StreamController(onListen:(){
      if(generation!=_generation||!_sameAccount||!_enabled){
        controller.addError(StateError('School session changed. Reopen this screen.'));
        unawaited(controller.close());return;
      }
      _idleTimers.remove(key)?.cancel();
      _demand.acquire(key);acquired=true;
      if(!_subscriptions.containsKey(key))_subscribe(key,query,generation);
      token=_subscriptionTokens[key];
      addListener(publish);publish();
    },onCancel:(){
      removeListener(publish);
      if(acquired&&generation==_generation){
        _demand.release(key);
        _scheduleIdle(key);
      }
    });
    return controller.stream.timeout(const Duration(seconds:15),onTimeout:(sink){
      if(!hasValue)sink.addError(TimeoutException('Unable to verify school records with the server.'));
    });
  }
  /// Return a complete, already verified result for an identical bounded
  /// query, or null so callers can retain their full server pagination.
  /// A result at the bound may have more records and must not be reused as
  /// a complete historical report. Use only after checking account access.
  List<QueryDocumentSnapshot<Map<String,dynamic>>>? completeReadOnly(
      Query<Map<String,dynamic>> query,{required int bound,required String uid}){
    if(!_enabled||!verified||_uid!=uid||bound<=0)return null;
    final matches=_requestedQueries.entries.where((e)=>!_branch(e.key)&&e.value==query);
    if(matches.isEmpty)return null;
    final key=matches.first.key;
    final docs=_snapshots[key];
    if(!hasLiveCategory(key)||docs==null||docs.length>=bound)return null;
    return docs;
  }
  /// Reuse a complete verified child snapshot only when its actual server
  /// bounds cover the requested report. Never infer completeness from a
  /// locally filtered download or a result at the cap.
  List<QueryDocumentSnapshot<Map<String,dynamic>>>? completeParentAttendance(
      String childId,Query<Map<String,dynamic>> base,SchoolDownloadHistory history,
      DateTime now,{required String uid}){
    final key='Attendance · $childId';
    if(!_enabled||!verified||_uid!=uid||!_historyCurrent(key))return null;
    if(_historyBaseQueries?[key]!=base||_errors.containsKey(key))return null;
    final available=_selectedHistory;
    final docs=_snapshots[key];
    if(available==null||docs==null||docs.length>=1000||
        !schoolHistoryCovers(available,history,now))return null;
    return List.unmodifiable(docs.where((doc)=>schoolHistoryIncludes(key,doc.data(),history,now)));
  }
  /// Use an authoritative complete finance branch for identical account and
  /// base query only. A capped branch is not a complete financial report.
  List<QueryDocumentSnapshot<Map<String,dynamic>>>? completeFinanceBills(
      Query<Map<String,dynamic>> base,{required String uid,
      required bool includePaid,({String from,String to})? months}){
    if(!_enabled||!verified||_uid!=uid)return null;
    final entries=_historyBaseQueries?.entries.where((e)=>financeHistoryCategory(e.key)&&e.value==base);
    if(entries==null||entries.isEmpty)return null;
    final key=entries.first.key;
    if(!_historyCurrent(key)||_errors.containsKey(key))return null;
    final outstandingSnapshot=_lastServer[key+_outstandingSuffix];
    if(outstandingSnapshot==null||outstandingSnapshot.docs.length>=financeHistoryBranchLimit)return null;
    final outstanding=_financeBranchRows(key+_outstandingSuffix,outstandingSnapshot);
    if(!includePaid)return List.unmodifiable(outstanding);
    final paidSnapshot=_lastServer[key+_paidSuffix];
    final selected=_selectedHistory;
    if(paidSnapshot==null||paidSnapshot.docs.length>=financeHistoryBranchLimit||selected==null)return null;
    final paid=_financeBranchRows(key+_paidSuffix,paidSnapshot);
    final available=financeHistoryMonths(selected,schoolHistoryNow());
    if(!financeMonthsCover(available,months))return null;
    final chosen=paid.where((doc)=>financeMonthInRange(doc.data()['month'],months));
    return List.unmodifiable(mergeFinanceHistory<QueryDocumentSnapshot<Map<String,dynamic>>>(outstanding,chosen,(d)=>d.id,(d)=>d.data()));
  }
  /// Only for read-only screen streams. Transactions and explicit server
  /// refreshes must continue to use Source.server or transactions directly.
  Stream<List<QueryDocumentSnapshot<Map<String,dynamic>>>> watchReadOnly(
      Query<Map<String,dynamic>> query) async* {
    final shared=watchQuery(query);
    if(shared!=null){
      await for(final docs in shared){
        DatabaseUsage.instance.record('Read-only screens',cacheHits:1);
        yield docs;
      }
      return;
    }
    var received=false;
    await for(final snapshot in query.snapshots(includeMetadataChanges:true)
        .where((s)=>!s.metadata.isFromCache&&!s.metadata.hasPendingWrites)
        .timeout(const Duration(seconds:15),onTimeout:(sink){
          if(!received){
            sink.addError(TimeoutException('Unable to verify school records with the server.'));
            sink.close();
          }
        })){
      DatabaseUsage.instance.record('Read-only screens',reads:received?snapshot.docChanges.where((d)=>d.type!=DocumentChangeType.removed).length:(snapshot.docs.isEmpty?1:snapshot.docs.length),listenerEvents:1,queries:received?0:1);
      received=true;
      yield List.unmodifiable(snapshot.docs);
    }
  }
  /// Read-only paper results. Never use these snapshots to seed editable
  /// marks, submit a paper or issue an official result card.
  Stream<List<QueryDocumentSnapshot<Map<String,dynamic>>>> watchExamMarks(
      CollectionReference<Map<String,dynamic>> marks) async* {
    final uid=FirebaseAuth.instance.currentUser?.uid;
    if(uid==null)throw StateError('Sign in to view examination marks.');
    final query=marks.limit(1001);
    if(verified&&_enabled&&_uid==uid){
      final key='Examination marks · '+marks.path;
      if(!_onDemandQueries.containsKey(key)&&_onDemandQueries.length<_maxMarkRegisters){
        _onDemandQueries[key]=query;
        // watchQuery acquires the underlying listener on actual subscription.
      }
    }
    await for(final docs in watchReadOnly(query)){
      if(FirebaseAuth.instance.currentUser?.uid!=uid){
        throw StateError('School account changed.');
      }
      if(docs.length>=1001){
        throw StateError('This examination exceeds the supported marks register size.');
      }
      yield docs;
    }
  }
  void clear(){
    CashbookSessionCache.instance.clear();
    _generation++;
    _startupPrefetch.clear();
    _directoryPilot.clear();_directoryBusy.clear();
    for(final timer in _idleTimers.values){timer.cancel();}
    _idleTimers.clear();_demand.clear();
    for(final timer in _manualTimers.values){timer.cancel();}
    _manualTimers.clear();
    for(final subscription in _subscriptions.values){unawaited(subscription.cancel());}
    _subscriptions.clear();_subscriptionTokens.clear();_querySignatures.clear();_financeFallbackSources.clear();_onDemandQueries.clear();
    _estimatedCategoryBytes.clear();_snapshots.clear();_errors.clear();_updated.clear();_lastServer.clear();
    _uid=null;_scope=null;_profileVerified=false;
    notifyListeners();
  }
  void endSession(){
    _historyBaseQueries=null;_historyTimer?.cancel();_historyTimer=null;
    _requestedScope=null;_requestedUid=null;_requestedQueries={};_requestedVerified=false;
    _onDemandDirectories=true;_onDemandHistory=false;
    clear();
  }
  void setEnabled(bool value){
    _enabled=value;
    if(!value){clear();return;}
    restart();
  }
  void restart(){
    final scope=_requestedScope,uid=_requestedUid;
    if(scope==null||uid==null||!_requestedVerified){notifyListeners();return;}
    final base=_historyBaseQueries;
    final queries=Map<String,Query<Map<String,dynamic>>>.of(_requestedQueries);
    clear();
    start(scope,uid,base==null?queries:Map.fromEntries(base.entries.where((e)=>!_historicalQuery(e.key))));
    _reconcileHistoryQueries();
  }

  SchoolDownloadHistory? get _selectedHistory{
    final uid=_requestedUid,scope=_requestedScope;
    if(_historyBaseQueries==null||uid==null||scope==null)return null;
    final downloads=SchoolDownloads.instance;
    return downloads.supported?downloads.queryHistory(uid,scope):parentAutomaticHistory;
  }
  String _historySignature(String key,SchoolDownloadHistory history,DateTime now){
    final range=financeHistoryCategory(key)?financeHistoryMonths(history,now):schoolHistoryDateRange(history,now);
    return range==null?'all':'${range.from}/${range.to}';
  }
  bool _historyCurrent(String key){
    final history=_selectedHistory;
    return history!=null&&_querySignatures[key]==_historySignature(key,history,schoolHistoryNow());
  }
  void _scheduleHistoryQueries(){
    if(_historyBaseQueries==null||_historyReconcileScheduled)return;
    _historyReconcileScheduled=true;
    scheduleMicrotask((){
      _historyReconcileScheduled=false;
      _reconcileHistoryQueries();
    });
  }
  void _removeQuery(String key){
    _subscriptionTokens.remove(key);
    _financeFallbackSources.remove(key);
    final old=_subscriptions.remove(key);
    if(old!=null)unawaited(old.cancel());
    _requestedQueries.remove(key);
    _lastServer.remove(key);
  }
  void _reconcileHistoryQueries(){
    final base=_historyBaseQueries,scope=_requestedScope,uid=_requestedUid;
    if(base==null||scope==null||uid==null||!_enabled||!_requestedVerified||!verified||
        FirebaseAuth.instance.currentUser?.uid!=uid||_scope!=scope)return;
    final history=_selectedHistory;
    if(history==null)return;
    final now=schoolHistoryNow();
    var changed=false;
    for(final entry in base.entries.where((e)=>_historicalQuery(e.key))){
      final key=entry.key;
      final signature=_historySignature(key,history,now);
      if(_querySignatures[key]==signature){
        // Account verification can precede encrypted policy restoration.
        // Republish only when all required server snapshots still exist.
        if(!_snapshots.containsKey(key)){
          final source=financeHistoryCategory(key)?key+_paidSuffix:key;
          final snapshot=_lastServer[source];
          if(snapshot!=null)_acceptServerSnapshot(source,snapshot);
        }
        continue;
      }
      changed=true;
      final months=financeHistoryCategory(key)?financeHistoryMonths(history,now):null;
      // Preserve the unchanged outstanding listener when only the paid
      // window changes. Directory/academic listeners are never restarted.
      final keepOutstanding=financeHistoryCategory(key)&&_requestedQueries.containsKey(key+_outstandingSuffix)&&
          (_subscriptions.containsKey(key+_outstandingSuffix)||isDeferredCategory(key)&&!_hasDemand(key));
      _removeQuery(key);
      _removeQuery(key+_paidSuffix);
      if(!keepOutstanding)_removeQuery(key+_outstandingSuffix);
      _snapshots.remove(key);_estimatedCategoryBytes.remove(key);_updated.remove(key);_errors.remove(key);
      _querySignatures[key]=signature;
      if(financeHistoryCategory(key)){
        if(!keepOutstanding){
          final name=key+_outstandingSuffix;
          _requestedQueries[name]=financeOutstandingQuery(entry.value).limit(financeHistoryBranchLimit);
          if(!isDeferredCategory(key)||_hasDemand(key))_subscribe(name,_requestedQueries[name]!,_generation);
        }
        final name=key+_paidSuffix;
        _requestedQueries[name]=financePaidHistoryQuery(entry.value,months).limit(financeHistoryBranchLimit);
        if(!isDeferredCategory(key)||_hasDemand(key))_subscribe(name,_requestedQueries[name]!,_generation);
      }else{
        _requestedQueries[key]=parentAttendanceHistoryQuery(entry.value,history,now).limit(1000);
        if(!isDeferredCategory(key)||_hasDemand(key))_subscribe(key,_requestedQueries[key]!,_generation);
      }
    }
    if(changed)notifyListeners();
  }

  void startForAccount(String scope,String uid,String role,Map<String,dynamic> account,{bool serverVerified=true}){
    final db=FirebaseFirestore.instance;
    final permissions=account['permissions'];
    bool allowed(String key)=>permissions is! Map||permissions[key]!=false;
    final queries=<String,Query<Map<String,dynamic>>>{};
    // Keep prefetch bounded; these are read-only snapshots, not a bulk export.
    if(role=='owner'||role=='principal'){
      queries['Classes']=db.collection('classes').orderBy('sortKey');
      queries['Students']=db.collection('students').orderBy('fullName').limit(1000);
      queries['Staff']=db.collection('staff').orderBy('searchName').limit(500);
      queries['Fee bills']=db.collection('finance_fee_bills');
      queries['Salary bills']=db.collection('finance_salary_bills');
      if(role=='owner'||allowed('principal_exams')){
        queries['Examinations']=db.collection('examinations');
        queries['Classwork']=db.collection('classwork');
      }
    }else if(role=='examiner'){
      queries['Examinations']=db.collection('examinations');
      queries['Classwork']=db.collection('classwork');
    }else if(role=='parent'){
      final ids=(account['linkedStudentIds'] as List? ?? []).whereType<String>().toSet();
      for(final id in ids){
        if(id.isEmpty||id.contains('/'))continue;
        if(allowed('parent_fees'))queries['Fee bills · '+id]=db.collection('finance_fee_bills').where('studentId',isEqualTo:id);
        if(allowed('parent_attendance'))queries['Attendance · '+id]=db.collection('parent_attendance').doc(id).collection('days');
      }
    }else if(role=='teacher'){
      final id=account['staffId'];
      if(id is String&&id.isNotEmpty){
        if(allowed('teacher_academics'))queries['My examinations']=db.collection('examinations').where('staffId',isEqualTo:id).where('active',isEqualTo:true).limit(1000);
        if(allowed('teacher_classwork'))queries['My classwork']=db.collection('classwork').where('staffId',isEqualTo:id);
      }
      if(id is String&&id.isNotEmpty&&allowed('teacher_payroll')){
        queries['My salary bills']=db.collection('finance_salary_bills').where('staffId',isEqualTo:id);
      }
    }
    final historical=queries.keys.any(_historicalQuery);
    final same=_scope==scope&&_uid==uid&&_enabled;
    if(_requestedUid!=uid||_requestedScope!=scope){_onDemandDirectories=true;_onDemandHistory=true;}
    _historyBaseQueries=historical?Map.of(queries):null;
    _requestedScope=scope;_requestedUid=uid;_requestedVerified=serverVerified;
    SchoolDownloads.instance.activate(uid,scope,queries.keys,verified:serverVerified,
      defaultHistory:historical?parentAutomaticHistory:const SchoolDownloadHistory());
    if(historical){
      _historyTimer??=Timer.periodic(const Duration(minutes:15),(_)=>_scheduleHistoryQueries());
    }else{
      _historyTimer?.cancel();_historyTimer=null;
    }
    if(same){
      if(!serverVerified){
        _directoryPilot.clear();
        _startupPrefetch.clear();
        _profileVerified=false;
        _estimatedCategoryBytes.clear();_snapshots.clear();_updated.clear();
        notifyListeners();
      }else if(!_profileVerified){
        _profileVerified=true;
        for(final entry in _lastServer.entries){_acceptServerSnapshot(entry.key,entry.value);}
        _queueStartupPrefetch();
        notifyListeners();
      }
    }else{
      final initial=Map<String,Query<Map<String,dynamic>>>.fromEntries(
        queries.entries.where((e)=>!_historicalQuery(e.key)));
      _requestedQueries=initial;
      if(serverVerified){start(scope,uid,initial);}
      else{clear();}
    }
    _scheduleHistoryQueries();
  }
  void start(String scope,String uid,Map<String,Query<Map<String,dynamic>>> queries){
    if(FirebaseAuth.instance.currentUser?.uid!=uid)return;
    _requestedScope=scope;_requestedUid=uid;_requestedQueries=Map.of(queries);_requestedVerified=true;
    if(!_enabled)return;
    if(_scope==scope)return;
    clear();_scope=scope;_uid=uid;_profileVerified=true;
    _queueStartupPrefetch();
    notifyListeners();
  }
  void _queueStartupPrefetch(){
    final generation=_generation;
    _startupPrefetch.schedule(_requestedQueries.keys.where((key)=>!_branch(key)&&!_historicalQuery(key)&&!isDeferredCategory(key)&&!_subscriptions.containsKey(key)),
      shouldStart:(key)=>generation==_generation&&verified&&_enabled&&!isDeferredCategory(key)&&!_subscriptions.containsKey(key)&&_requestedQueries.containsKey(key),
      start:(key){_subscribe(key,_requestedQueries[key]!,generation);notifyListeners();});
  }
  bool _financeTruncated(String key)=>financeHistoryCategory(key)&&
    ([_outstandingSuffix,_paidSuffix].any((suffix)=>
      (_lastServer[key+suffix]?.docs.length??0)>=financeHistoryBranchLimit));

  List<QueryDocumentSnapshot<Map<String,dynamic>>> _financeBranchRows(
      String source,QuerySnapshot<Map<String,dynamic>> snapshot){
    if(!_financeFallbackSources.contains(source))return snapshot.docs;
    final history=_selectedHistory;
    if(history==null)return const [];
    final months=financeHistoryMonths(history,schoolHistoryNow());
    return snapshot.docs.where((doc)=>financeBranchIncludes(doc.data(),
      paid:source.endsWith(_paidSuffix),months:months)).toList();
  }

  void _acceptServerSnapshot(String source,QuerySnapshot<Map<String,dynamic>> snapshot){
    final key=_logicalKey(source);
    if(_historicalQuery(key)&&_historyBaseQueries!=null&&!_historyCurrent(key))return;
    List<QueryDocumentSnapshot<Map<String,dynamic>>> docs=snapshot.docs;
    if(_branch(source)){
      final outstanding=_lastServer[key+_outstandingSuffix],paid=_lastServer[key+_paidSuffix];
      // Never publish a partial branch result as a complete balance list.
      if(outstanding==null||paid==null)return;
      docs=mergeFinanceHistory<QueryDocumentSnapshot<Map<String,dynamic>>>(
        _financeBranchRows(key+_outstandingSuffix,outstanding),
        _financeBranchRows(key+_paidSuffix,paid),(d)=>d.id,(d)=>d.data());
    }
    final previous=_snapshots[key];
    final changed=previous==null||snapshot.docChanges.isNotEmpty||
      previous.length!=docs.length||!listEquals(previous.map((d)=>d.id).toList(),docs.map((d)=>d.id).toList());
    if(changed){
      _snapshots[key]=List.unmodifiable(docs);
      _estimatedCategoryBytes.remove(key);
    }
    _updated[key]=DateTime.now();_errors.remove(key);
    if(!directoryPilotActive(key))SchoolDownloads.instance.record(key,docs,sourceTruncated:_financeTruncated(key));
    _finishManual(key);
    notifyListeners();
  }

  void _subscribe(String source,Query<Map<String,dynamic>> query,int generation){
    _startupPrefetch.cancel(source);
    final key=_logicalKey(source),token=++_subscriptionSerial;
    _errors.remove(key);
    _subscriptionTokens[source]=token;
    bool current()=>generation==_generation&&_sameAccount&&_subscriptionTokens[source]==token;
    final subscription=query.snapshots(includeMetadataChanges:true).listen((snapshot){
      if(!current())return;
      if(snapshot.metadata.isFromCache||snapshot.metadata.hasPendingWrites){
        _lastServer.remove(source);
        _estimatedCategoryBytes.remove(key);_snapshots.remove(key);_updated.remove(key);notifyListeners();return;
      }
      final first=_lastServer[source]==null;
      DatabaseUsage.instance.record('Synchronization',reads:first?(snapshot.docs.isEmpty?1:snapshot.docs.length):snapshot.docChanges.where((d)=>d.type!=DocumentChangeType.removed).length,listenerEvents:1,queries:first?1:0);
      _lastServer[source]=snapshot;
      if(_profileVerified)_acceptServerSnapshot(source,snapshot);
    },onError:(Object error){
      if(!current())return;
      _lastServer.remove(source);
      _estimatedCategoryBytes.remove(key);_snapshots.remove(key);_updated.remove(key);
      if(_branch(source)&&financeMissingIndex(error)&&!_financeFallbackSources.contains(source)&&_historyCurrent(key)){
        final base=_historyBaseQueries?[key],history=_selectedHistory;
        if(base!=null&&history!=null){
          final fallback=financeIndexFallback(base,paid:source.endsWith(_paidSuffix),
            months:financeHistoryMonths(history,schoolHistoryNow()),
            scoped:key.startsWith('Fee bills · ')||key=='My salary bills');
          if(fallback!=null){
            _removeQuery(source);
            _financeFallbackSources.add(source);
            final bounded=fallback.limit(financeHistoryBranchLimit);
            _requestedQueries[source]=bounded;
            _subscribe(source,bounded,generation);
            notifyListeners();
            return;
          }
        }
      }
      _finishManual(key);
      // A terminated stream must be eligible for a fresh subscription.
      final failed=_subscriptions.remove(source);
      if(failed!=null)unawaited(failed.cancel());
      _errors[key]=error is FirebaseException&&error.code=='failed-precondition'?
        'Required Firestore index is not ready. Retry after index deployment.':'Server access unavailable';
      if(error is! FirebaseException||
          !['unavailable','deadline-exceeded','network-request-failed','failed-precondition','resource-exhausted'].contains(error.code)){
        SchoolDownloads.instance.invalidate(key);
      }
      notifyListeners();
    });
    _subscriptions[source]=subscription;
  }
}
