import 'dart:async';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/student_photo_cache.dart';
import 'package:suffah_high_school/data/school_repository.dart';

void main(){
  test('same student uses cache and coalesces simultaneous requests',()async{
    final cache=StudentPhotoCache();
    final pending=Completer<Uint8List?>();
    var calls=0;
    Future<Uint8List?> load(){calls++;return pending.future;}
    final a=cache.get(account:'a',id:'s',path:'photo-v1',load:load);
    final b=cache.get(account:'a',id:'s',load:load);
    expect(identical(a,b),true);
    pending.complete(Uint8List.fromList([1,2,3]));
    expect(await a,[1,2,3]);
    expect(await cache.get(account:'a',id:'s',path:'photo-v1',load:load),[1,2,3]);
    expect(calls,1);
  });
  test('photo changes, expiry and sign out require a fresh authorized fetch',()async{
    var time=DateTime(2026,12,2),calls=0;
    final cache=StudentPhotoCache(clock:()=>time);
    Future<Uint8List?> load()async=>Uint8List.fromList([++calls]);
    expect(await cache.get(account:'a',id:'s',path:'old',load:load),[1]);
    expect(await cache.get(account:'a',id:'s',path:'new',load:load),[2]);
    time=time.add(const Duration(minutes:21));
    expect(await cache.get(account:'a',id:'s',path:'new',load:load),[3]);
    expect(await cache.get(account:'b',id:'s',path:'new',load:load),[4]);
    cache.clear();
    expect(await cache.get(account:'b',id:'s',path:'new',load:load),[5]);
  });
  test('late request cannot repopulate cache after logout or replacement',()async{
    final cache=StudentPhotoCache();
    final old=Completer<Uint8List?>();
    final first=cache.get(account:'a',id:'s',path:'old',load:()=>old.future);
    expect(await cache.get(account:'a',id:'s',path:'new',load:()async=>Uint8List.fromList([2])),[2]);
    old.complete(Uint8List.fromList([1]));
    expect(await first,isNull);
    final pending=Completer<Uint8List?>();
    final future=cache.get(account:'a',id:'other',load:()=>pending.future);
    cache.clear();pending.complete(Uint8List.fromList([5]));
    expect(await future,isNull);
  });
  test('missing photo result is cached briefly and memory is bounded',()async{
    final cache=StudentPhotoCache(maxEntries:1,maxBytes:8);
    var calls=0;
    Future<Uint8List?> missing()async{calls++;return null;}
    expect(await cache.get(account:'a',id:'s',load:missing),isNull);
    expect(await cache.get(account:'a',id:'s',load:missing),isNull);
    expect(calls,1);
    await cache.get(account:'a',id:'other',load:()async=>Uint8List.fromList([1]));
    await cache.get(account:'a',id:'s',load:missing);expect(calls,2);
  });
  test('only bounded downloads start and saturated queue does not cache a miss',()async{
    final cache=StudentPhotoCache(maxConcurrent:2,maxQueued:1);
    final one=Completer<Uint8List?>(),two=Completer<Uint8List?>(),three=Completer<Uint8List?>();
    var started=0;
    Future<Uint8List?> enqueue(String id,Completer<Uint8List?> work)=>
      cache.get(account:'a',id:id,load:(){started++;return work.future;});
    final a=enqueue('1',one),b=enqueue('2',two),c=enqueue('3',three);
    expect(cache.activeRequests,2);expect(cache.queuedRequests,1);expect(started,2);
    expect(await cache.get(account:'a',id:'4',load:()async=>throw StateError('Must not start')),isNull);
    one.complete(Uint8List.fromList([1]));await a;
    await Future<void>.delayed(Duration.zero);
    expect(started,3);expect(cache.activeRequests,2);expect(cache.queuedRequests,0);
    two.complete(Uint8List.fromList([2]));three.complete(Uint8List.fromList([3]));
    await Future.wait([b,c]);
    expect(await cache.get(account:'a',id:'4',load:()async=>Uint8List.fromList([4])),[4]);
  });
  test('account switch cancels queued requests and rejects old in-flight bytes',()async{
    final cache=StudentPhotoCache(maxConcurrent:1,maxQueued:2);
    final old=Completer<Uint8List?>();
    final first=cache.get(account:'a',id:'1',load:()=>old.future);
    final queued=cache.get(account:'a',id:'2',load:()async=>throw StateError('Revoked queue ran'));
    cache.useAccount('b');
    expect(await queued,isNull);
    final next=cache.get(account:'b',id:'1',load:()async=>Uint8List.fromList([9]));
    expect(cache.activeRequests,1);expect(cache.queuedRequests,1);
    old.complete(Uint8List.fromList([1]));
    expect(await first,isNull);expect(await next,[9]);
    expect(cache.cachedEntries,1);expect(cache.cachedBytes,1);
  });
  test('byte budget evicts least recently used thumbnail',()async{
    final cache=StudentPhotoCache(maxBytes:6,maxEntries:3);
    Future<Uint8List?> load()async=>Uint8List.fromList([1,2,3]);
    for(final id in ['a','b','c']){await cache.get(account:'x',id:id,load:load);}
    expect(cache.cachedBytes,6);expect(cache.cachedEntries,2);
    var calls=0;
    await cache.get(account:'x',id:'a',load:()async{calls++;return load();});
    expect(calls,1);expect(cache.cachedBytes,6);
  });
  test('thumbnail size is bounded and quantized for display density',(){
    expect(thumbnailDecodeSize(20,1),64);
    expect(thumbnailDecodeSize(20,2),96);
    expect(thumbnailDecodeSize(20,3),128);
    expect(thumbnailDecodeSize(200,4),256);
  });
  test('student title omits missing guardian and class slug is readable',(){
    expect(studentListName('Jalal Khan','Malal Khan'),'Jalal Khan | Malal Khan');
    expect(studentListName('Jalal Khan',''),'Jalal Khan');
    expect(studentClassLabel('grade-4-a'),'Grade 4 A');
  });
}
