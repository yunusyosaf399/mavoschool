import 'dart:async';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/account_picture_cache.dart';

void main(){
  test('account avatars share requests and invalidate only changed targets',()async{
    var calls=0;
    final cache=AccountPictureCache(loader:(_,__)async=>Uint8List.fromList([++calls]));
    final a=cache.get('owner','teacher'),b=cache.get('owner','teacher');
    expect(await a,[1]);expect(await b,[1]);expect(calls,1);
    expect(await cache.get('owner','other'),[2]);
    final before=cache.revision('other');
    cache.invalidate('teacher');
    expect(cache.revision('other'),before);
    expect(await cache.get('owner','teacher'),[3]);
    expect(await cache.get('owner','other'),[2]);
    cache.clear();
    expect(await cache.get('parent','teacher'),[4]);
    cache.dispose();
  });
  test('permission scope clear discards in-flight picture',()async{
    final pending=Completer<Uint8List?>();
    final cache=AccountPictureCache(loader:(_,__)=>pending.future);
    final old=cache.get('owner','teacher');
    cache.clear();pending.complete(Uint8List.fromList([1]));
    expect(await old,isNull);
    cache.dispose();
  });
}
