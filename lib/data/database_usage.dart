import 'dart:async';
import 'dart:convert';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Device observations, not billing data. No document IDs, account IDs,
/// query values or student data are retained in diagnostic rows.
class DatabaseUsage extends ChangeNotifier {
  DatabaseUsage._():_clock=DateTime.now,_ownerCheck=_signedInOwner;
  static final instance=DatabaseUsage._();
  @visibleForTesting
  DatabaseUsage.forTesting({required DateTime Function() clock,
      required bool Function() ownerCheck}):_clock=clock,_ownerCheck=ownerCheck;
  final DateTime Function() _clock;
  final bool Function() _ownerCheck;
  bool _disposed=false;
  static bool _signedInOwner(){
    try{return FirebaseAuth.instance.currentUser?.uid=='tQt6vca2zuagZipvknBwcmSRcrc2';}
    catch(_){return false;}
  }
  static const _key='database_usage_v1';
  static const modules={'Synchronization','Incremental directory','Read-only screens','Analytics','Paid history','Outstanding fees','Parent attendance','Finance payments','Attendance reads','Attendance writes','Class management','Staff management','Timetable','Attendance assignments'};
  static const metrics={'reads','writes','deletes','cacheHits','queries','listenerEvents'};
  final _days=<String,Map<String,Map<String,int>>>{};
  bool _loaded=false;
  Future<void>? _initializing;
  Timer? _timer;
  Future<void> _saving=Future.value();
  String get today=>_clock().toUtc().toIso8601String().substring(0,10);
  bool get loaded=>_loaded;
  Future<void> initialize()=>_initializing??=_restore();
  Future<void> _restore()async{
    try{
      final prefs=await SharedPreferences.getInstance();
      final raw=prefs.getString(_key);
      if(raw!=null){
        final data=jsonDecode(raw);
        if(data is Map){
          for(final day in data.entries){
            if(day.key is! String||!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(day.key as String)||day.value is! Map)continue;
            for(final module in (day.value as Map).entries){
              if(!modules.contains(module.key)||module.value is! Map)continue;
              for(final metric in (module.value as Map).entries){
                if(metrics.contains(metric.key)&&metric.value is int&&(metric.value as int)>=0){
                  _add(day.key as String,module.key as String,metric.key as String,metric.value as int);
                }
              }
            }
          }
        }
      }
    }catch(_){}
    if(_disposed)return;
    _loaded=true;_prune();notifyListeners();
    _schedule();
  }
  void _add(String day,String module,String metric,int count){
    final row=_days.putIfAbsent(day,()=>{}).putIfAbsent(module,()=>{});
    row[metric]=((row[metric]??0)+count).clamp(0,1000000000).toInt();
  }
  void _prune(){
    final cutoff=_clock().toUtc().subtract(const Duration(days:30)).toIso8601String().substring(0,10);
    _days.removeWhere((day,_)=>day.compareTo(cutoff)<0||day.compareTo(today)>0);
  }
  void record(String module,{int reads=0,int writes=0,int deletes=0,int cacheHits=0,int queries=0,int listenerEvents=0}){
    // Collect only owner-device activity, never other signed-in accounts.
    if(_disposed||!_ownerCheck())return;
    if(!modules.contains(module))return;
    final counts={'reads':reads,'writes':writes,'deletes':deletes,'cacheHits':cacheHits,'queries':queries,'listenerEvents':listenerEvents};
    for(final e in counts.entries){
      if(e.value>0)_add(today,module,e.key,e.value);
    }
    _prune();unawaited(initialize());_schedule();notifyListeners();
  }
  void _schedule(){
    if(_disposed||!_loaded||_timer!=null)return;
    _timer=Timer(const Duration(seconds:5),(){
      _timer=null;
      unawaited(flush());
    });
  }
  @override
  void dispose(){
    _disposed=true;_timer?.cancel();_timer=null;
    super.dispose();
  }
  Future<void> flush()async{
    if(_disposed)return;
    await initialize();
    if(_disposed)return;
    final encoded=jsonEncode(_days);
    _saving=_saving.then((_)async{
      try{await (await SharedPreferences.getInstance()).setString(_key,encoded);}catch(_){}
    });
    await _saving;
  }
  /// Chronological UTC day totals, including days without observations.
  Map<String,int> daily(String metric,{int days=14}){
    if(!metrics.contains(metric)||days<1||days>31)throw ArgumentError('Invalid usage range.');
    final result=<String,int>{};
    final now=_clock().toUtc();
    for(var i=days-1;i>=0;i--){
      final day=now.subtract(Duration(days:i)).toIso8601String().substring(0,10);
      result[day]=(_ownerCheck()?_days[day]?.values??const <Map<String,int>>[]:const <Map<String,int>>[])
        .fold<int>(0,(sum,row)=>sum+(row[metric]??0));
    }
    return result;
  }
  Map<String,Map<String,int>> totals({bool month=false}){
    final result=<String,Map<String,int>>{};
    if(!_ownerCheck())return result;
    final prefix=month?today.substring(0,7):today;
    for(final day in _days.entries){
      if(!day.key.startsWith(prefix))continue;
      for(final module in day.value.entries){
        final row=result.putIfAbsent(module.key,()=>{});
        for(final metric in module.value.entries){
          row[metric.key]=(row[metric.key]??0)+metric.value;
        }
      }
    }
    return result;
  }
}
