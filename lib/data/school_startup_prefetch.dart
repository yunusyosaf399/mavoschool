import 'dart:async';

/// Spread optional startup queries across several event-loop turns. An
/// operational screen can start its own matching query immediately.
class SchoolStartupPrefetch {
  final _pending=<String,Timer>{};
  int get pendingCount=>_pending.length;
  void schedule(Iterable<String> keys,{required bool Function(String) shouldStart,
    required void Function(String) start}){
    var slot=0;
    for(final key in keys){
      if(_pending.containsKey(key))continue;
      final delay=Duration(milliseconds:120*slot++);
      _pending[key]=Timer(delay,(){
        _pending.remove(key);
        if(shouldStart(key))start(key);
      });
    }
  }
  void cancel(String key)=>_pending.remove(key)?.cancel();
  void clear(){
    for(final timer in _pending.values){timer.cancel();}
    _pending.clear();
  }
}
