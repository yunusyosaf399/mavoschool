import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/finance_models.dart';
import 'package:suffah_high_school/data/search_report_repository.dart';

// Test doubles deliberately implement SDK classes only at the query boundary.
// ignore: subtype_of_sealed_class
class _Firestore implements FirebaseFirestore {
  _Firestore(this.rows);
  final List<_Row> rows;
  int reads=0;
  bool cached=false;
  @override CollectionReference<ReportMap> collection(String collectionPath){
    expect(collectionPath,'finance_ledger');
    return _Query(this);
  }
  @override dynamic noSuchMethod(Invocation i)=>super.noSuchMethod(i);
}

// ignore: subtype_of_sealed_class
class _Query implements CollectionReference<ReportMap> {
  _Query(this.db,{this.from='',this.to='9999',this.orders=const [],this.after,this.size=250});
  final _Firestore db;
  final String from,to;
  final List<Object> orders;
  final _Row? after;
  final int size;
  @override dynamic noSuchMethod(Invocation i){
    switch(i.memberName){
      case #where:
        expect(i.positionalArguments.single,'postedMonth');
        return _Query(db,from:i.namedArguments[#isGreaterThanOrEqualTo] as String? ??from,
          to:i.namedArguments[#isLessThan] as String? ??to,orders:orders,after:after,size:size);
      case #orderBy:
        return _Query(db,from:from,to:to,orders:[...orders,i.positionalArguments.single],after:after,size:size);
      case #limit:
        return _Query(db,from:from,to:to,orders:orders,after:after,size:i.positionalArguments.single as int);
      case #startAfterDocument:
        return _Query(db,from:from,to:to,orders:orders,after:i.positionalArguments.single as _Row,size:size);
      case #get:
        expect(orders,['postedMonth',FieldPath.documentId]);
        expect((i.positionalArguments.single as GetOptions).source,Source.server);
        expect(size,250);
        db.reads++;
        final sorted=db.rows.where((r)=>r.month.compareTo(from)>=0&&r.month.compareTo(to)<0).toList()
          ..sort((a,b){final m=a.month.compareTo(b.month);return m==0?a.id.compareTo(b.id):m;});
        final start=after==null?0:sorted.indexOf(after!)+1;
        if(after!=null)expect(start,greaterThan(0));
        return Future<QuerySnapshot<ReportMap>>.value(_Page(sorted.skip(start).take(size).toList(),db.cached));
      default:return super.noSuchMethod(i);
    }
  }
}
// ignore: subtype_of_sealed_class
class _Row implements QueryDocumentSnapshot<ReportMap>{
  _Row(this.id,this.month,this.direction,this.amount);
  @override final String id;
  final String month,direction;
  final int amount;
  @override ReportMap data()=>{'postedMonth':month,'direction':direction,'amountMinor':amount};
  @override dynamic noSuchMethod(Invocation i)=>super.noSuchMethod(i);
}
// ignore: subtype_of_sealed_class
class _Page implements QuerySnapshot<ReportMap>{
  _Page(this.docs,bool cached):metadata=_Metadata(cached);
  @override final List<QueryDocumentSnapshot<ReportMap>> docs;
  @override final SnapshotMetadata metadata;
  @override dynamic noSuchMethod(Invocation i)=>super.noSuchMethod(i);
}
// ignore: subtype_of_sealed_class
class _Metadata implements SnapshotMetadata{
  _Metadata(this.isFromCache);
  @override final bool isFromCache;
  @override bool get hasPendingWrites=>false;
  @override dynamic noSuchMethod(Invocation i)=>super.noSuchMethod(i);
}

void main(){
  test('2026 yearly cash report reads every page once, with exact monthly totals',()async{
    final rows=[
      for(var i=0;i<510;i++)_Row('r'+i.toString().padLeft(4,'0'),'2026-01','credit',100),
      for(var i=0;i<25;i++)_Row('d'+i.toString().padLeft(4,'0'),'2026-12','debit',200),
      _Row('prior','2025-12','credit',999999),
      _Row('next','2027-01','debit',999999),
    ].reversed.toList();
    final db=_Firestore(rows);
    final repo=SearchReportRepository(firestore:db);
    final year=await repo.cash(const SearchReportPeriod(2026,0));
    expect(db.reads,3);
    expect(year.rows.length,12);
    expect(year.rows.first,['2026-01',financeMoney(51000),financeMoney(0),financeMoney(51000)]);
    expect(year.rows.last,['2026-12',financeMoney(0),financeMoney(5000),financeMoney(-5000)]);
    expect(year.metrics['Total credit / income'],financeMoney(51000));
    expect(year.metrics['Total debit'],financeMoney(5000));
    expect(year.metrics['Net cash'],financeMoney(46000));
    final dec=await repo.cash(const SearchReportPeriod(2026,12));
    expect(dec.rows,[year.rows.last]);
    expect(db.reads,4);
  });
  test('empty year produces twelve zero rows; unverified data is rejected',()async{
    final db=_Firestore([]);
    final repo=SearchReportRepository(firestore:db);
    final report=await repo.cash(const SearchReportPeriod(2026,0));
    expect(report.rows.length,12);
    expect(report.metrics['Net cash'],financeMoney(0));
    db.cached=true;
    await expectLater(repo.cash(const SearchReportPeriod(2026,0)),throwsStateError);
  });
}
