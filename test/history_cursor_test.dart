import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/history_cursor.dart';

void main(){
  test('multiple pages deduplicate records and stop at end',()async{
    final requested=<int?>[];
    final state=HistoryCursor<String,int>(checkAccount:(){},fetch:(cursor)async{
      requested.add(cursor);
      return cursor==null
        ?const HistoryPage(rows:{'a':'A','b':'B'},cursor:2,hasMore:true)
        :const HistoryPage(rows:{'b':'Updated','c':'C'},cursor:3,hasMore:false);
    });
    await state.next();
    expect(state.records,['A','B']);
    await state.next();
    await state.next();
    expect(state.records,['A','Updated','C']);
    expect(requested,[null,2]);
    expect(state.hasMore,isFalse);
  });
  test('failed request retains prior cursor and records',()async{
    var calls=0;
    final state=HistoryCursor<String,int>(checkAccount:(){},fetch:(cursor)async{
      calls++;
      if(calls==1)return const HistoryPage(rows:{'a':'A'},cursor:1,hasMore:true);
      expect(cursor,1);
      if(calls==2)throw StateError('network');
      return const HistoryPage(rows:{'b':'B'},cursor:2,hasMore:false);
    });
    await state.next();
    await expectLater(state.next(),throwsStateError);
    expect(state.records,['A']);
    await state.next();
    expect(state.records,['A','B']);
  });
  test('account changes reject completed pages and cached records',()async{
    var authorized=true;
    final pending=Completer<HistoryPage<String,int>>();
    final state=HistoryCursor<String,int>(checkAccount:(){
      if(!authorized)throw StateError('account changed');
    },fetch:(_)=>pending.future);
    final request=state.next();
    authorized=false;
    pending.complete(const HistoryPage(rows:{'a':'A'},cursor:1,hasMore:false));
    await expectLater(request,throwsStateError);
    expect(()=>state.records,throwsStateError);
    authorized=true;
    expect(state.records,isEmpty);
    expect(state.hasMore,isTrue);
  });
  test('reset discards in-flight page without disturbing newer requests',()async{
    final first=Completer<HistoryPage<String,int>>();
    final second=Completer<HistoryPage<String,int>>();
    var calls=0;
    final state=HistoryCursor<String,int>(checkAccount:(){},fetch:(_){
      return ++calls==1?first.future:second.future;
    });
    final old=state.next();
    await state.next();
    expect(calls,1);
    state.reset();
    final current=state.next();
    first.complete(const HistoryPage(rows:{'old':'Old'},cursor:1,hasMore:false));
    await old;
    await state.next();
    expect(calls,2);
    second.complete(const HistoryPage(rows:{'new':'New'},cursor:1,hasMore:false));
    await current;
    expect(state.records,['New']);
  });
  test('non-advancing cursor fails rather than repeating forever',()async{
    final state=HistoryCursor<String,int>(checkAccount:(){},fetch:(_)async=>
      const HistoryPage(rows:{'a':'A'},cursor:null,hasMore:true));
    await expectLater(state.next(),throwsStateError);
    expect(state.records,isEmpty);
  });
  test('empty terminal page is valid after exact-sized page',()async{
    final state=HistoryCursor<String,int>(checkAccount:(){},fetch:(cursor)async=>
      cursor==null?const HistoryPage(rows:{'a':'A'},cursor:50,hasMore:true):
      const HistoryPage(rows:{},cursor:50,hasMore:false));
    await state.next();
    await state.next();
    expect(state.records,['A']);
    expect(state.hasMore,isFalse);
  });
}
