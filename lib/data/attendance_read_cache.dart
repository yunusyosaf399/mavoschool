import 'dart:async';

/// Bounded account-session memory. Never persisted, never used across a
/// role/session change, and never represents a missing register as empty.
class AttendanceReadCache<T>{
  AttendanceReadCache({DateTime Function()? clock,this.maxEntries=48}):_clock=clock??DateTime.now;
  final DateTime Function() _clock;
  final int maxEntries;
  final _saved=<String,({T value,DateTime at})>{};
  final _pending=<String,Future<T>>{};
  int _epoch=0;
  T? read(String key,Duration age){
    final entry=_saved[key],now=_clock();
    if(entry==null||now.isBefore(entry.at)||now.difference(entry.at)>age)return null;
    return entry.value;
  }
  void put(String key,T value){
    _saved.remove(key);
    _saved[key]=(value:value,at:_clock());
    while(_saved.length>maxEntries){_saved.remove(_saved.keys.first);}
  }
  Future<T> load(String key,Future<T> Function() loader,{Duration freshness=Duration.zero,bool force=false}){
    final running=_pending[key];if(running!=null)return running;
    final cached=force||freshness==Duration.zero?null:read(key,freshness);
    if(cached!=null)return Future.value(cached);
    final epoch=_epoch;
    late final Future<T> future;
    future=Future<T>.sync(loader).then((value){
      if(epoch==_epoch&&identical(_pending[key],future))put(key,value);
      return value;
    }).whenComplete((){if(identical(_pending[key],future))_pending.remove(key);});
    _pending[key]=future;return future;
  }
  void invalidate(String key){_saved.remove(key);_pending.remove(key);}
  void clear(){_epoch++;_saved.clear();_pending.clear();}
}
