import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'database_usage.dart';
import 'finance_document_reports.dart';
import 'school_admin_client.dart';
import 'school_downloads.dart';
import 'school_tenant_scope.dart';

/// Immutable ledger entries are merged by document ID. Never double-count a
/// payment when the initial scan and the incremental query overlap.
List<CashbookEntry> mergeCashbookRows(Iterable<CashbookEntry> old,Iterable<CashbookEntry> delta){
  final map={for(final r in old)r.entry.id:r,for(final r in delta)r.entry.id:r};
  final rows=map.values.toList()..sort((a,b){
    final c=(b.entry.createdAt?.millisecondsSinceEpoch??0).compareTo(a.entry.createdAt?.millisecondsSinceEpoch??0);
    return c==0?b.entry.id.compareTo(a.entry.id):c;
  });
  return List.unmodifiable(rows);
}
String cashbookRecorderLabel(String name,String role){
  final display=name.trim().isEmpty?'Unknown account':name.trim();
  final type=switch(role){
    'owner'=>'Owner','principal'=>'Principal','it_admin'=>'IT administrator',
    'accountant'=>'Accountant','teacher'=>'Teacher','clerk'=>'Office staff',
    'examiner'=>'Examiner','canteen_seller'=>'Canteen seller',
    'inventory_manager'=>'Inventory manager','parent'=>'Parent / guardian',
    _=>'Unknown role',
  };
  return '$display · $type';
}

/// Preserve the full server cursor, including nanoseconds and document ID.
class CashbookCursor{
  const CashbookCursor(this.time,this.id);
  final Timestamp time;
  final String id;
  factory CashbookCursor.fromSnapshot(QueryDocumentSnapshot<Map<String,dynamic>> doc)=>
    CashbookCursor(doc.data()['createdAt'] as Timestamp,doc.id);
  factory CashbookCursor.fromMap(Map<String,dynamic> raw){
    final id=raw['id'] as String,seconds=raw['seconds'] as int,nanos=raw['nanos'] as int;
    if(id.isEmpty||id.contains('/')||nanos<0||nanos>=1000000000)throw const FormatException('Invalid ledger cursor');
    return CashbookCursor(Timestamp(seconds,nanos),id);
  }
  Map<String,dynamic> toMap()=>{'id':id,'seconds':time.seconds,'nanos':time.nanoseconds};
  List<Object> get values=>[time,id];
}

/// Encrypted persistent checkpoint plus RAM reuse across cashbook and salary
/// views. A fresh server delta must succeed before restored rows are exposed.
class CashbookSessionCache extends ChangeNotifier{
  CashbookSessionCache._([this.tenant]);
  factory CashbookSessionCache.registered(SchoolTenantScope tenant)=>CashbookSessionCache._(tenant);
  final SchoolTenantScope? tenant;
  static final instance=CashbookSessionCache._();
  @override void dispose(){_generation++;_uid=null;rows=const [];recorders=const {};_authChanges?.cancel();super.dispose();}
  static const _server=GetOptions(source:Source.server);
  static const _limit=50000;
  String? _uid;
  int _generation=0;
  bool loaded=false;
  bool syncing=false;
  Object? error;
  DateTime? lastChecked;
  DateTime? _lastAttempt;
  bool get automaticCheckDue {
    final attempt=_lastAttempt;
    if(attempt==null)return true;
    final delay=error is FirebaseException&&(error as FirebaseException).code=='resource-exhausted'?const Duration(minutes:15):error!=null?const Duration(minutes:2):const Duration(seconds:30);
    return DateTime.now().difference(attempt)>=delay;
  }
  DateTime? _lastNameAttempt;
  List<CashbookEntry> rows=const [];
  Map<String,String> recorders=const {};
  CashbookCursor? _cursor;
  DateTime? _lastPersisted;
  Future<void>? _pending;
  StreamSubscription<User?>? _authChanges;
  bool belongsTo(String? uid)=>uid!=null&&uid==_uid&&FirebaseAuth.instance.currentUser?.uid==uid&&(tenant==null||tenant!.uid==uid&&SchoolTenantScope.financeEnabled&&SchoolTenantScope.cashbookEnabled);
  String recorder(String uid)=>recorders[uid]??(uid.isEmpty?'Unknown account · Unknown role':'Name unavailable · Unknown role');
  void clear(){
    _generation++;_uid=null;loaded=false;syncing=false;error=null;lastChecked=null;_lastNameAttempt=null;_lastAttempt=null;
    rows=const [];recorders=const {};_cursor=null;_lastPersisted=null;_pending=null;
    notifyListeners();
  }
  Future<void> open(String uid){
    _authChanges??=FirebaseAuth.instance.authStateChanges().listen((u){if(_uid!=null&&u?.uid!=_uid)clear();});
    if(FirebaseAuth.instance.currentUser?.uid!=uid||tenant!=null&&(tenant!.uid!=uid||!SchoolTenantScope.financeEnabled||!SchoolTenantScope.cashbookEnabled))return Future.value();
    if(_uid!=uid){clear();_uid=uid;}
    if(loaded){
      DatabaseUsage.instance.record('Cashbook',cacheHits:1);
      if(!automaticCheckDue)return Future.value();
    }
    return sync(uid);
  }
  Future<void> sync(String uid,{bool rebuild=false}){
    if(!belongsTo(uid))return Future.value();
    if(_pending!=null)return _pending!;
    final generation=_generation;
    final run=_sync(uid,generation,rebuild:rebuild);
    _pending=run;
    return run;
  }
  Future<QuerySnapshot<Map<String,dynamic>>> _read(Query<Map<String,dynamic>> query,void Function() check)async{
    check();
    final page=await query.get(_server).timeout(const Duration(seconds:25));
    check();
    if(page.metadata.isFromCache||page.metadata.hasPendingWrites)throw StateError('Cashbook is not server verified.');
    DatabaseUsage.instance.record('Cashbook',reads:page.docs.isEmpty?1:page.docs.length,queries:1);
    return page;
  }
  Future<void> _sync(String uid,int generation,{required bool rebuild})async{
    bool current()=>generation==_generation&&belongsTo(uid);
    void check(){if(!current())throw StateError('School session changed.');}
    _lastAttempt=DateTime.now();syncing=true;error=null;notifyListeners();
    try{
      if(tenant!=null){final verified=await SchoolTenantScope.verifyOwner(schoolId:tenant!.schoolId);check();if(verified.uid!=uid)throw StateError('School session changed.');}
      final ledger=tenant?.collection('finance_ledger')??FirebaseFirestore.instance.collection('finance_ledger');
      final ordered=ledger.orderBy('createdAt').orderBy(FieldPath.documentId);
      var next=_cursor;
      var base=rows;
      var restored=false;
      final store=SchoolDownloads.instance;
      Map<String,String> restoredNames=const {};
      if(tenant==null&&!loaded&&!rebuild){
        final saved=await store.readCashbookCheckpoint(uid);
        check();
        if(saved!=null){
          try{
            final parsed=(saved['rows'] as List).map((r)=>CashbookEntry.fromCacheRow(Map<String,dynamic>.from(r as Map))).toList();
            final cursor=saved['cursor'];
            final candidate=cursor==null?null:CashbookCursor.fromMap(Map<String,dynamic>.from(cursor as Map));
            if(parsed.length>_limit||parsed.map((r)=>r.entry.id).toSet().length!=parsed.length||
                (parsed.isNotEmpty&&(candidate==null||!parsed.any((r)=>r.entry.id==candidate.id))))throw const FormatException('Incomplete ledger checkpoint');
            restoredNames=Map<String,String>.from(saved['recorders'] as Map? ?? {});
            base=mergeCashbookRows(const [],parsed);next=candidate;restored=true;
            _lastPersisted=DateTime.fromMillisecondsSinceEpoch(saved['savedAt'] as int);
          }catch(_){restored=false;base=const [];next=null;restoredNames=const {};_lastPersisted=null;}
        }
      }
      if((!loaded&&!restored)||rebuild){
        // Establish a server-side high-water mark BEFORE the full document-ID
        // scan. New inserts during the scan are picked up in the delta below.
        final fence=await _read(ledger.orderBy('createdAt',descending:true).orderBy(FieldPath.documentId,descending:true).limit(1),check);
        next=fence.docs.isEmpty?null:CashbookCursor.fromSnapshot(fence.docs.first);
        final initial=<CashbookEntry>[];
        QueryDocumentSnapshot<Map<String,dynamic>>? after;
        final all=ledger.orderBy(FieldPath.documentId);
        while(true){
          final page=await _read((after==null?all:all.startAfterDocument(after)).limit(400),check);
          initial.addAll(page.docs.map(CashbookEntry.fromSnapshot));
          if(initial.length>_limit)throw StateError('Cashbook exceeds the safe session cache limit.');
          if(page.docs.length<400)break;
          after=page.docs.last;
        }
        base=mergeCashbookRows(const [],initial);
      }
      final delta=<CashbookEntry>[];
      while(true){
        final page=await _read((next==null?ordered:ordered.startAfter(next.values)).limit(400),check);
        delta.addAll(page.docs.map(CashbookEntry.fromSnapshot));
        if(delta.length>_limit)throw StateError('Cashbook update exceeds the safe read limit.');
        if(page.docs.isNotEmpty)next=CashbookCursor.fromSnapshot(page.docs.last);
        if(page.docs.length<400)break;
      }
      final merged=delta.isEmpty&&loaded&&!rebuild?base:mergeCashbookRows(base,delta);
      if(merged.length>_limit)throw StateError('Cashbook exceeds the safe session cache limit.');
      check();
      if(restored){recorders=Map.unmodifiable(restoredNames);DatabaseUsage.instance.record('Cashbook',cacheHits:1);}
      rows=merged;_cursor=next;loaded=true;lastChecked=DateTime.now();
      notifyListeners();
      // Only resolve distinct, previously unseen recorders. Keep names out
      // of the ledger itself; historical role changes cannot be reconstructed.
      final namesBefore=recorders;
      final missing=<String,String>{};
      for(final r in rows){
        final actor=r.entry.createdBy;
        if(actor.isNotEmpty&&!recorders.containsKey(actor))missing.putIfAbsent(actor,()=>r.entry.id);
      }
      if(missing.isNotEmpty&&(_lastNameAttempt==null||DateTime.now().difference(_lastNameAttempt!)>=const Duration(seconds:60))){
        _lastNameAttempt=DateTime.now();
        try{
          final ids=missing.values.toList();
          for(var i=0;i<ids.length;i+=100){
            check();
            final batch=ids.skip(i).take(100).toList();
            final result=await SchoolAdminClient().request('cashbookRecorders',{'entryIds':batch},tenant?.schoolId);
            check();
            final names=<String,String>{...recorders};
            for(final v in (result['rows'] as List).whereType<Map>()){
              final actor=v['uid'];
              if(actor is String&&missing.containsKey(actor)&&batch.contains(missing[actor])){
                names[actor]=cashbookRecorderLabel((v['name']??'').toString(),(v['role']??'').toString());
              }
            }
            recorders=Map.unmodifiable(names);
            notifyListeners();
          }
        }catch(e){if(current()){debugPrint('Cashbook recorder labels unavailable');}}
      }
      if(tenant==null&&current()&&store.cashbookAccessVerified(uid)&&
          (rows.isEmpty||_cursor!=null&&rows.any((r)=>r.entry.id==_cursor!.id))&&
          (rebuild||delta.isNotEmpty||!identical(namesBefore,recorders)||_lastPersisted==null||
            DateTime.now().difference(_lastPersisted!)>=schoolDownloadCheckpointInterval)){
        await store.saveCashbookCheckpoint(uid,rows.map((r)=>r.toCacheRow()).toList(),
          {'cursor':_cursor?.toMap(),'recorders':recorders});
        if(current())_lastPersisted=DateTime.now();
      }
    }catch(e){
      if(current()){
        if(tenant!=null||e is FirebaseException&&['permission-denied','unauthenticated'].contains(e.code)){
          rows=const [];recorders=const {};loaded=false;_cursor=null;lastChecked=null;_lastPersisted=null;
          if(tenant==null)unawaited(SchoolDownloads.instance.invalidateCashbookCheckpoint(uid));
        }
        error=e;
      }
    }finally{
      if(current()){syncing=false;_pending=null;notifyListeners();}
    }
  }
}
