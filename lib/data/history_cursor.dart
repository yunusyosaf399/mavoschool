/// Read-only cursor state. A failed fetch or authorization check never
/// commits a cursor or partial records. Reset invalidates in-flight work.
class HistoryPage<T,C>{
  const HistoryPage({required this.rows,required this.cursor,required this.hasMore});
  final Map<String,T> rows;
  final C? cursor;
  final bool hasMore;
}
class HistoryCursor<T,C>{
  HistoryCursor({required this.fetch,required this.checkAccount});
  final Future<HistoryPage<T,C>> Function(C? cursor) fetch;
  final void Function() checkAccount;
  final _rows=<String,T>{};
  C? _cursor;
  bool _busy=false,_hasMore=true;
  int _generation=0;
  bool get hasMore=>_hasMore;
  List<T> get records{
    checkAccount();
    return List.unmodifiable(_rows.values);
  }
  void reset(){
    _generation++;_rows.clear();_cursor=null;_busy=false;_hasMore=true;
  }
  Future<void> next()async{
    checkAccount();
    if(_busy||!_hasMore)return;
    final generation=_generation;
    _busy=true;
    try{
      final page=await fetch(_cursor);
      if(generation!=_generation)return;
      checkAccount();
      if(page.hasMore&&(page.cursor==null||page.cursor==_cursor)){
        throw StateError('History cursor did not advance.');
      }
      _rows.addAll(page.rows);
      _cursor=page.cursor;
      _hasMore=page.hasMore;
    }finally{
      if(generation==_generation)_busy=false;
    }
  }
}
