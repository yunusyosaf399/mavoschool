import 'database_usage.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

enum AnalyticsScope { recent, month, year, all }
class AnalyticsPeriod {
  const AnalyticsPeriod(this.scope,this.year,this.month);
  factory AnalyticsPeriod.current({AnalyticsScope scope=AnalyticsScope.month}){
    final now=DateTime.now().toUtc().add(const Duration(hours:5));
    return AnalyticsPeriod(scope,now.year,now.month);
  }
  final AnalyticsScope scope;
  final int year,month;
  @override bool operator ==(Object other)=>other is AnalyticsPeriod&&other.scope==scope&&other.year==year&&other.month==month;
  @override int get hashCode=>Object.hash(scope,year,month);
  DateTime? get startUtc=>scope==AnalyticsScope.all?null:DateTime.utc(year,scope==AnalyticsScope.year?1:month).subtract(const Duration(hours:5));
  DateTime? get endUtc=>scope==AnalyticsScope.all?null:DateTime.utc(scope==AnalyticsScope.year?year+1:year,scope==AnalyticsScope.year?1:month+1).subtract(const Duration(hours:5));
  Query<Map<String,dynamic>> constrainTimestamp(Query<Map<String,dynamic>> q,String field)=>startUtc==null?q:q.where(field,isGreaterThanOrEqualTo:Timestamp.fromDate(startUtc!)).where(field,isLessThan:Timestamp.fromDate(endUtc!)).orderBy(field);
  static const names=['January','February','March','April','May','June','July','August','September','October','November','December'];
  String get label=>switch(scope){
    AnalyticsScope.recent=>'Recent',
    AnalyticsScope.month=>names[month-1]+' '+year.toString(),
    AnalyticsScope.year=>year.toString(),
    AnalyticsScope.all=>'All time',
  };
  String get monthKey=>year.toString()+'-'+month.toString().padLeft(2,'0');
  String? get fromMonth=>scope==AnalyticsScope.all?null:scope==AnalyticsScope.year?year.toString()+'-01':monthKey;
  String? get toMonth=>scope==AnalyticsScope.all?null:scope==AnalyticsScope.year?year.toString()+'-12':monthKey;
  String? get fromDay=>fromMonth==null?null:fromMonth!+'-01';
  String? get toDay=>toMonth==null?null:toMonth!+'-'+(scope==AnalyticsScope.year?31:DateTime(year,month+1,0).day).toString().padLeft(2,'0');
  bool includesMonth(String key)=>key.length>=7&&(fromMonth==null||key.compareTo(fromMonth!)>=0&&key.compareTo(toMonth!)<=0);
  bool includesDate(String key)=>key.length>=10&&(fromDay==null||key.compareTo(fromDay!)>=0&&key.compareTo(toDay!)<=0);
  Query<Map<String,dynamic>> constrain(Query<Map<String,dynamic>> q,String field,{bool days=false}){
    final start=days?fromDay:fromMonth,end=days?toDay:toMonth;
    // An exact month key does not need a range/order-by combination.
    if(!days&&start!=null&&start==end)return q.where(field,isEqualTo:start);
    return start==null?q:q.where(field,isGreaterThanOrEqualTo:start).where(field,isLessThanOrEqualTo:end).orderBy(field);
  }
}
/// Page all matching records. Fail explicitly rather than quietly truncating.
Future<List<QueryDocumentSnapshot<Map<String,dynamic>>>> analyticsDocuments(Query<Map<String,dynamic>> query,{int limit=50000,void Function()? checkAccount})async{
  final ordered=query.orderBy(FieldPath.documentId);
  final result=<QueryDocumentSnapshot<Map<String,dynamic>>>[];
  QueryDocumentSnapshot<Map<String,dynamic>>? last;
  while(true){
    checkAccount?.call();
    final pageSize=(limit-result.length+1).clamp(1,400).toInt();
    final page=await (last==null?ordered:ordered.startAfterDocument(last)).limit(pageSize).get(const GetOptions(source:Source.server)).timeout(const Duration(seconds:30));
    DatabaseUsage.instance.record('Analytics',reads:page.docs.isEmpty?1:page.docs.length,queries:1);
    checkAccount?.call();
    result.addAll(page.docs);
    if(result.length>limit)throw StateError('This report exceeds the safe read limit. Select a smaller period.');
    if(page.docs.length<pageSize)return result;
    last=page.docs.last;
  }
}
