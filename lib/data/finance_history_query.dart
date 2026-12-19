import 'database_usage.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'school_download_history.dart';
import 'analytics_period.dart';

/// Valid finance bills have status unpaid, partial or paid. Use two
/// disjoint indexed queries rather than an OR with a month inequality:
/// outstanding legacy bills must not disappear merely because a date is
/// missing, and an old unpaid bill must never be capped by the paid history.
const financeOutstandingStatuses=['unpaid','partial'];
const financeHistoryBranchLimit=1000;
bool financeHistoryCategory(String key)=>key.startsWith('Fee bills')||
    key=='Salary bills'||key=='My salary bills';

({String from,String to})? financeHistoryMonths(SchoolDownloadHistory history,DateTime now){
  final range=schoolHistoryDateRange(history,now);
  return range==null?null:(from:range.from.substring(0,7),to:range.to.substring(0,7));
}
bool financeMonthsCover(({String from,String to})? available,({String from,String to})? requested)=>
    available==null||requested!=null&&requested.from.compareTo(available.from)>=0&&requested.to.compareTo(available.to)<=0;
bool financeMonthInRange(Object? month,({String from,String to})? range)=>
    range==null||month is String&&month.compareTo(range.from)>=0&&month.compareTo(range.to)<=0;

Query<Map<String,dynamic>> financeOutstandingQuery(Query<Map<String,dynamic>> base)=>
    base.where('status',whereIn:financeOutstandingStatuses);
Query<Map<String,dynamic>> financePaidHistoryQuery(Query<Map<String,dynamic>> base,
    ({String from,String to})? months){
  final paid=base.where('status',isEqualTo:'paid');
  if(months==null)return paid;
  return paid.where('month',isGreaterThanOrEqualTo:months.from)
    .where('month',isLessThanOrEqualTo:months.to).orderBy('month');
}

/// Index readiness is a deployment dependency, not an access failure.
/// Permission-denied and all unrelated errors must still surface.
bool financeMissingIndex(Object error)=>error is FirebaseException&&
    error.code=='failed-precondition'&&(error.message??'').toLowerCase().contains('index');

Query<Map<String,dynamic>>? financeIndexFallback(
    Query<Map<String,dynamic>> base,{required bool paid,
    ({String from,String to})? months,required bool scoped}){
  // An account-scoped fallback reads only the same authorized child or
  // staff member, then filters locally within explicit bounds.
  if(scoped)return base;
  // Administrators must never fall back to scanning the entire school
  // merely because a composite index is unavailable.
  if(!paid||months==null)return null;
  return base.where('month',isGreaterThanOrEqualTo:months.from)
    .where('month',isLessThanOrEqualTo:months.to).orderBy('month');
}
bool financeBranchIncludes(Map<String,dynamic> row,{required bool paid,
    ({String from,String to})? months}){
  final outstanding=schoolFinanceOutstanding(row);
  return paid?!outstanding&&row['status']=='paid'&&financeMonthInRange(row['month'],months):outstanding;
}

/// A read-only financial register combines separately verified disjoint
/// branches. Defensively deduplicate a status transition observed between
/// events; prefer the newest paid balance rather than an older outstanding
/// snapshot. No transaction may use these snapshots as authority.
List<T> mergeFinanceHistory<T>(Iterable<T> outstanding,Iterable<T> paid,
    String Function(T) id,Map<String,dynamic> Function(T) data){
  final rows=<String,T>{};
  for(final row in [...outstanding,...paid]){
    final old=rows[id(row)];
    if(old==null){rows[id(row)]=row;continue;}
    final prior=data(old),next=data(row);
    final oldPaid=prior['paidMinor'],newPaid=next['paidMinor'];
    if(oldPaid is num&&newPaid is num&&newPaid<oldPaid)continue;
    rows[id(row)]=row;
  }
  return rows.values.toList();
}

({String from,String to})? financeAnalyticsMonths(AnalyticsPeriod period)=>
    period.fromMonth==null?null:(from:period.fromMonth!,to:period.toMonth!);

/// Explicit history reads are cursor-paginated. The existing analytics
/// pagination safety limit throws instead of quietly omitting records.
Future<List<QueryDocumentSnapshot<Map<String,dynamic>>>> readFinanceHistory(
    Query<Map<String,dynamic>> base,{required bool includePaid,
    ({String from,String to})? months,required void Function() checkAccount,
    bool scoped=false})async{
  Future<List<QueryDocumentSnapshot<Map<String,dynamic>>>> branch(bool paid)async{
    try{
      return await analyticsDocuments(paid?financePaidHistoryQuery(base,months):financeOutstandingQuery(base),
        checkAccount:checkAccount);
    }catch(error){
      if(!financeMissingIndex(error))rethrow;
      final fallback=financeIndexFallback(base,paid:paid,months:months,scoped:scoped);
      if(fallback==null)rethrow;
      final rows=await analyticsDocuments(fallback,limit:scoped?5000:50000,checkAccount:checkAccount);
      return rows.where((d)=>financeBranchIncludes(d.data(),paid:paid,months:months)).toList();
    }
  }
  checkAccount();
  final parts=await Future.wait([branch(false),if(includePaid)branch(true)]);
  checkAccount();
  return mergeFinanceHistory<QueryDocumentSnapshot<Map<String,dynamic>>>(parts[0],parts.length>1?parts[1]:const [],(d)=>d.id,(d)=>d.data());
}


/// Independent paid-history cursor. Outstanding bills must never use this
/// limit. An exact multiple of the page size may require one final empty
/// query; no speculative lookahead document is billed twice.
const financePaidPageSize=50;
class FinancePaidDocumentPage {
  const FinancePaidDocumentPage(this.docs,this.cursor,this.hasMore);
  final List<QueryDocumentSnapshot<Map<String,dynamic>>> docs;
  final QueryDocumentSnapshot<Map<String,dynamic>>? cursor;
  final bool hasMore;
}

Future<FinancePaidDocumentPage> readFinancePaidPage(
    Query<Map<String,dynamic>> base,
    {required ({String from,String to})? months,
    QueryDocumentSnapshot<Map<String,dynamic>>? after,
    required void Function() checkAccount,bool monthFallback=false}) async{
  if(monthFallback&&months==null)throw ArgumentError('A bounded paid period is required.');
  final ordered=(monthFallback
    ?financeIndexFallback(base,paid:true,months:months,scoped:false)!
    :financePaidHistoryQuery(base,months)).orderBy(FieldPath.documentId);
  checkAccount();
  final snapshot=await (after==null?ordered:ordered.startAfterDocument(after))
    .limit(financePaidPageSize).get(const GetOptions(source:Source.server))
    .timeout(const Duration(seconds:20));
  checkAccount();
  if(snapshot.metadata.isFromCache||snapshot.metadata.hasPendingWrites){
    throw StateError('Paid history is not server verified.');
  }
  DatabaseUsage.instance.record('Paid history',reads:snapshot.docs.isEmpty?1:snapshot.docs.length,queries:1);
  final rows=snapshot.docs;
  return FinancePaidDocumentPage(List.unmodifiable(rows),
    rows.isEmpty?after:rows.last,rows.length==financePaidPageSize);
}


/// All unpaid/partial bills, without a month filter. Order by document ID
/// rather than month or createdAt so legacy rows without dates remain visible.
const financeOutstandingPageSize=50;
Future<FinancePaidDocumentPage> readFinanceOutstandingPage(
    Query<Map<String,dynamic>> base,
    {QueryDocumentSnapshot<Map<String,dynamic>>? after,
    required void Function() checkAccount}) async {
  final ordered=financeOutstandingQuery(base).orderBy(FieldPath.documentId);
  checkAccount();
  final snapshot=await (after==null?ordered:ordered.startAfterDocument(after))
    .limit(financeOutstandingPageSize).get(const GetOptions(source:Source.server))
    .timeout(const Duration(seconds:20));
  checkAccount();
  if(snapshot.metadata.isFromCache||snapshot.metadata.hasPendingWrites){
    throw StateError('Outstanding fees are not server verified.');
  }
  DatabaseUsage.instance.record('Outstanding fees',reads:snapshot.docs.isEmpty?1:snapshot.docs.length,queries:1);
  final rows=snapshot.docs;
  return FinancePaidDocumentPage(List.unmodifiable(rows),
    rows.isEmpty?after:rows.last,rows.length==financeOutstandingPageSize);
}


/// Category-scoped cursor: relies only on a single-field equality index.
/// The raw cursor advances across paid/unpaid rows even if none match
/// the selected status or period. Never scan unrelated fee categories.
Future<FinancePaidDocumentPage> readFinanceCategoryPage(
    Query<Map<String,dynamic>> base,{required String category,
    required String subcategory,required bool paid,
    QueryDocumentSnapshot<Map<String,dynamic>>? after,
    required void Function() checkAccount}) async {
  final scoped=subcategory!='all'&&category=='one_time'
    ?base.where('subcategory',isEqualTo:subcategory)
    :base.where('category',isEqualTo:category);
  final ordered=scoped.orderBy(FieldPath.documentId);
  checkAccount();
  final snapshot=await (after==null?ordered:ordered.startAfterDocument(after))
    .limit(50).get(const GetOptions(source:Source.server))
    .timeout(const Duration(seconds:20));
  checkAccount();
  if(snapshot.metadata.isFromCache||snapshot.metadata.hasPendingWrites){
    throw StateError('Fee category is not server verified.');
  }
  DatabaseUsage.instance.record(paid?'Paid history':'Outstanding fees',
    reads:snapshot.docs.isEmpty?1:snapshot.docs.length,queries:1);
  return FinancePaidDocumentPage(List.unmodifiable(snapshot.docs),
    snapshot.docs.isEmpty?after:snapshot.docs.last,snapshot.docs.length==50);
}


/// A billing-month equality query needs no composite finance index.
/// Status and category are evaluated within that month only; raw cursor
/// progression must include nonmatching rows to avoid missing later bills.
Future<FinancePaidDocumentPage> readFinanceMonthPage(
    Query<Map<String,dynamic>> base,{required String month,required bool paid,
    QueryDocumentSnapshot<Map<String,dynamic>>? after,
    required void Function() checkAccount}) async {
  final ordered=base.where('month',isEqualTo:month).orderBy(FieldPath.documentId);
  checkAccount();
  final snapshot=await (after==null?ordered:ordered.startAfterDocument(after))
    .limit(50).get(const GetOptions(source:Source.server))
    .timeout(const Duration(seconds:20));
  checkAccount();
  if(snapshot.metadata.isFromCache||snapshot.metadata.hasPendingWrites){
    throw StateError('Fee month is not server verified.');
  }
  DatabaseUsage.instance.record(paid?'Paid history':'Outstanding fees',
    reads:snapshot.docs.isEmpty?1:snapshot.docs.length,queries:1);
  return FinancePaidDocumentPage(List.unmodifiable(snapshot.docs),
    snapshot.docs.isEmpty?after:snapshot.docs.last,snapshot.docs.length==50);
}
