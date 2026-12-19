import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import '../lib/data/attendance_read_cache.dart';

void main(){
  test('concurrent requests share one load and fresh values can be reused',()async{
    final cache=AttendanceReadCache<int>();
    final pending=Completer<int>();
    var calls=0;
    Future<int> loader(){calls++;return pending.future;}
    final a=cache.load('class/day',loader),b=cache.load('class/day',loader);
    expect(identical(a,b),isTrue);
    pending.complete(24);
    expect(await a,24);
    expect(await b,24);
    expect(await cache.load('class/day',loader,freshness:const Duration(minutes:2)),24);
    expect(calls,1);
  });
  test('expiry and bounded capacity',(){
    var now=DateTime(2026,12,13);
    final cache=AttendanceReadCache<int>(clock:()=>now,maxEntries:2);
    cache.put('a',1);cache.put('b',2);cache.put('c',3);
    expect(cache.read('a',const Duration(hours:1)),isNull);
    expect(cache.read('b',const Duration(hours:1)),2);
    now=now.add(const Duration(hours:2));
    expect(cache.read('b',const Duration(hours:1)),isNull);
  });
  test('clear and invalidate prevent old requests repopulating the cache',()async{
    final cache=AttendanceReadCache<int>();
    final pending=Completer<int>();
    final old=cache.load('a',()=>pending.future);
    cache.clear();
    expect(await cache.load('a',()async=>2),2);
    pending.complete(1);await old;
    expect(cache.read('a',const Duration(hours:1)),2);
    final next=Completer<int>();
    final stale=cache.load('a',()=>next.future,force:true);
    cache.invalidate('a');
    next.complete(3);await stale;
    expect(cache.read('a',const Duration(hours:1)),isNull);
  });
  test('failed reload does not erase the last verified value',()async{
    final cache=AttendanceReadCache<int>();
    cache.put('a',4);
    await expectLater(cache.load('a',()async=>throw StateError('quota'),force:true),throwsStateError);
    expect(cache.read('a',const Duration(hours:1)),4);
    expect(await cache.load('a',()async=>5,force:true),5);
  });
}
