import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

/// Private in-memory session cache, not unencrypted persistent storage.
/// Coalesces concurrent requests, bounds memory and expires stale photos.
class StudentPhotoCache {
  StudentPhotoCache({this.maxEntries=300,this.maxBytes=24*1024*1024,
    this.maxConcurrent=4,this.maxQueued=64,DateTime Function()? clock})
    : assert(maxEntries>0&&maxBytes>0&&maxConcurrent>0&&maxQueued>=0),
      _clock=clock??DateTime.now;
  static final shared=StudentPhotoCache();
  final int maxEntries,maxBytes,maxConcurrent,maxQueued;
  final _queue=Queue<_PhotoRequest>();
  int _active=0;
  int get activeRequests=>_active;
  int get queuedRequests=>_queue.length;
  int get cachedBytes=>_bytes;
  int get cachedEntries=>_entries.length;
  final DateTime Function() _clock;
  final _entries=LinkedHashMap<String,({Uint8List? bytes,String? path,DateTime until})>();
  final _pending=<String,({String? path,Future<Uint8List?> future})>{};
  String? _account;
  int _epoch=0,_bytes=0;
  void clear(){
    _epoch++;_account=null;_entries.clear();_pending.clear();_bytes=0;
    while(_queue.isNotEmpty){_queue.removeFirst().result.complete(null);}
    // In-flight transport cannot be canceled here. Its slot stays occupied
    // until completion, and the epoch guard discards its result.
  }
  void _pump(){
    while(_active<maxConcurrent&&_queue.isNotEmpty){
      final job=_queue.removeFirst();
      if(!job.current()){job.result.complete(null);continue;}
      _active++;
      Future<Uint8List?>.sync(job.load).then<void>((value){
        job.result.complete(value);
      },onError:(Object error,StackTrace stack){job.result.complete(null);})
        .whenComplete((){_active--;_pump();});
    }
  }
  void useAccount(String? uid){if(_account!=uid){clear();_account=uid;}}
  void invalidate(String id){
    _pending.remove(id);
    final old=_entries.remove(id);_bytes-=old?.bytes?.length??0;
  }
  Future<Uint8List?> get({required String account,required String id,String? path,required Future<Uint8List?> Function() load}){
    useAccount(account);
    if(id.isEmpty||path==''){invalidate(id);return Future.value(null);}
    final old=_entries[id];
    if(old!=null){
      if(old.until.isAfter(_clock())&&(path==null||old.path==path)){
        _entries.remove(id);_entries[id]=old;
        return Future.value(old.bytes);
      }
      _entries.remove(id);_bytes-=old.bytes?.length??0;
    }
    final pending=_pending[id];
    if(pending!=null&&(path==null||path==pending.path))return pending.future;
    if(_active>=maxConcurrent&&_queue.length>=maxQueued)return Future.value(null);
    final epoch=_epoch;
    final result=Completer<Uint8List?>();
    late Future<Uint8List?> future;
    future=result.future.then<Uint8List?>((bytes){
      if(_account!=account||_epoch!=epoch||!identical(_pending[id]?.future,future))return null;
      final data=bytes==null||bytes.isEmpty||bytes.length>maxBytes?null:bytes;
      final previous=_entries.remove(id);_bytes-=previous?.bytes?.length??0;
      _entries[id]=(bytes:data,path:path,until:_clock().add(data==null?const Duration(minutes:2):const Duration(minutes:20)));
      _bytes+=data?.length??0;
      while(_entries.length>maxEntries||_bytes>maxBytes){
        final removed=_entries.remove(_entries.keys.first);_bytes-=removed?.bytes?.length??0;
      }
      return data;
    },onError:(Object error,StackTrace stack)=>null).whenComplete((){if(identical(_pending[id]?.future,future))_pending.remove(id);});
    _pending[id]=(path:path,future:future);
    _queue.add(_PhotoRequest(result,load,()=>_account==account&&_epoch==epoch&&identical(_pending[id]?.future,future)));
    _pump();return future;
  }
}

class _PhotoRequest {
  _PhotoRequest(this.result,this.load,this.current);
  final Completer<Uint8List?> result;
  final Future<Uint8List?> Function() load;
  final bool Function() current;
}

/// Quantize decoded sizes to avoid multiple nearly identical image cache keys.
int thumbnailDecodeSize(double radius,double pixelRatio){
  final requested=radius*2*pixelRatio;
  if(!requested.isFinite)return 128;
  return ((requested/32).ceil()*32).clamp(64,256).toInt();
}
