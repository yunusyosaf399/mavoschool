import 'dart:math' as math;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'analytics_period.dart';
import 'finance_models.dart';
import 'dashboard_live_cache.dart';
import 'school_tenant_scope.dart';

/// Compact exact financial figures, in integer paisa, not student records.
class BillingTotals {
  const BillingTotals({this.billed=0,this.paid=0,this.outstanding=0});
  final int billed,paid,outstanding;
  BillingTotals add(FinanceBill bill)=>BillingTotals(
    billed:billed+bill.amountMinor,paid:paid+bill.paidMinor,
    outstanding:outstanding+math.max(0,bill.remainingMinor));
  BillingTotals operator +(BillingTotals other)=>BillingTotals(
    billed:billed+other.billed,paid:paid+other.paid,
    outstanding:outstanding+other.outstanding);
}

class FinanceReportSummary {
  const FinanceReportSummary({required this.overview,required this.feesByMonth,
    required this.feesByCategory,required this.otherFeeTypes,required this.salary,
    required this.expenses,required this.nonSalaryCashDebits,required this.verifiedAt,this.published=false,this.localCache=false});
  final bool published,localCache;
  String get sourceLabel=>localCache?'Saved local snapshot':published?'Published snapshot · ${verifiedAt.toUtc().toIso8601String().substring(0,10)} UTC':'Live verified report';
  final DateTime verifiedAt;
  final FinanceOverview overview;
  final Map<String,BillingTotals> feesByMonth,feesByCategory;
  final Map<String,int> otherFeeTypes;
  final BillingTotals salary,expenses;
  final int nonSalaryCashDebits;

  Map<String,dynamic> toAggregate()=>{
    'verifiedAt':verifiedAt.millisecondsSinceEpoch,
    'months':[for(final m in overview.months){'month':m.month,'credit':m.creditsMinor,'debit':m.debitsMinor}],
    'feesByMonth':{for(final e in feesByMonth.entries)e.key:_encodeBill(e.value)},
    'feesByCategory':{for(final e in feesByCategory.entries)e.key:_encodeBill(e.value)},
    'otherFeeTypes':otherFeeTypes,'salary':_encodeBill(salary),'expenses':_encodeBill(expenses),
    'nonSalaryCashDebits':nonSalaryCashDebits,
    'unpaidFees':overview.unpaidFeesMinor,'unpaidSalaries':overview.unpaidSalariesMinor,'unpaidExpenses':overview.unpaidExpensesMinor,
  };
  factory FinanceReportSummary.fromAggregate(Map<String,dynamic> raw){
    final months=(raw['months'] as List).map((m)=>FinanceMonthSummary(month:m['month'] as String,creditsMinor:_summaryInt(m['credit']),debitsMinor:_summaryInt(m['debit']))).toList();
    if(months.isEmpty)throw const FormatException('Empty cached finance report');
    return FinanceReportSummary(
      overview:FinanceOverview(months:months,unpaidFeesMinor:_summaryInt(raw['unpaidFees']),
        unpaidSalariesMinor:_summaryInt(raw['unpaidSalaries']),unpaidExpensesMinor:_summaryInt(raw['unpaidExpenses']),recentEntries:const []),
      feesByMonth:{for(final e in _summaryMap(raw['feesByMonth']).entries)e.key:_summaryBill(e.value)},
      feesByCategory:{for(final e in _summaryMap(raw['feesByCategory']).entries)e.key:_summaryBill(e.value)},
      otherFeeTypes:{for(final e in _summaryMap(raw['otherFeeTypes']).entries)e.key:_summaryInt(e.value)},
      salary:_summaryBill(raw['salary']),expenses:_summaryBill(raw['expenses']),
      nonSalaryCashDebits:_summaryInt(raw['nonSalaryCashDebits']),
      verifiedAt:DateTime.fromMillisecondsSinceEpoch(_summaryInt(raw['verifiedAt'])),localCache:true);
  }

  factory FinanceReportSummary.calculate(AnalyticsPeriod period,
      Iterable<FinanceEntry> ledger,Iterable<FinanceBill> fees,
      Iterable<FinanceBill> salaries,Iterable<FinanceBill> expenses){
    final credit=<String,int>{},debit=<String,int>{};
    final byMonth=<String,BillingTotals>{},byCategory=<String,BillingTotals>{};
    final other=<String,int>{};
    var nonSalaryDebits=0;
    final recent=<FinanceEntry>[];
    for(final e in ledger){
      final target=e.direction=='credit'?credit:debit;
      target.update(e.postedMonth,(v)=>v+e.amountMinor,ifAbsent:()=>e.amountMinor);
      if(e.direction=='debit'&&e.category!='salary')nonSalaryDebits+=e.amountMinor;
      recent.add(e);
      // Bound recent receipt retention independently of total history.
      recent.sort((a,b)=>(b.createdAt?.millisecondsSinceEpoch??0).compareTo(a.createdAt?.millisecondsSinceEpoch??0));
      if(recent.length>20)recent.removeLast();
    }
    var totalFees=const BillingTotals(),salary=const BillingTotals(),expense=const BillingTotals();
    for(final b in fees){
      totalFees=totalFees.add(b);
      byMonth[b.month]=(byMonth[b.month]??const BillingTotals()).add(b);
      byCategory[b.category]=(byCategory[b.category]??const BillingTotals()).add(b);
      if(b.category=='one_time'&&b.subcategory.isNotEmpty){
        other.update(b.subcategory,(v)=>v+b.amountMinor,ifAbsent:()=>b.amountMinor);
      }
    }
    for(final b in salaries){salary=salary.add(b);}
    for(final b in expenses){expense=expense.add(b);}
    final months=<String>{...credit.keys,...debit.keys};
    if(period.scope==AnalyticsScope.month)months.add(period.monthKey);
    if(period.scope==AnalyticsScope.year)for(var m=1;m<=12;m++)months.add(financeMonth(DateTime(period.year,m)));
    if(months.isEmpty)months.add(period.monthKey);
    final ordered=months.toList()..sort();
    return FinanceReportSummary(overview:FinanceOverview(
      months:List.unmodifiable(ordered.map((m)=>FinanceMonthSummary(month:m,creditsMinor:credit[m]??0,debitsMinor:debit[m]??0))),
      unpaidFeesMinor:totalFees.outstanding,unpaidSalariesMinor:salary.outstanding,
      unpaidExpensesMinor:expense.outstanding,recentEntries:List.unmodifiable(recent)),
      feesByMonth:Map.unmodifiable(byMonth),feesByCategory:Map.unmodifiable(byCategory),
      otherFeeTypes:Map.unmodifiable(other),salary:salary,expenses:expense,nonSalaryCashDebits:nonSalaryDebits,
      verifiedAt:DateTime.now());
  }
}

const attendanceReportStatuses=['present','absent','late','leave','unmarked'];
class AttendanceReportSummary {
  const AttendanceReportSummary({required this.registerCount,required this.counts,required this.trend,this.verifiedAt,this.published=false,this.localCache=false});
  final DateTime? verifiedAt;
  final bool published,localCache;
  String get sourceLabel=>localCache?'Saved local snapshot':published?'Published snapshot · ${verifiedAt!.toUtc().toIso8601String().substring(0,10)} UTC':'Live verified report';
  final int registerCount;
  final Map<String,int> counts;
  final Map<String,double?> trend;
  Map<String,dynamic> toAggregate()=>{'registerCount':registerCount,'counts':counts,'trend':trend,'verifiedAt':verifiedAt?.millisecondsSinceEpoch};
  factory AttendanceReportSummary.fromAggregate(Map<String,dynamic> raw)=>AttendanceReportSummary(
    registerCount:_summaryInt(raw['registerCount']),counts:{for(final e in _summaryMap(raw['counts']).entries)e.key:_summaryInt(e.value)},
    trend:{for(final e in _summaryMap(raw['trend']).entries)e.key:(e.value as num?)?.toDouble()},
    verifiedAt:DateTime.fromMillisecondsSinceEpoch(_summaryInt(raw['verifiedAt'])),localCache:true);
}

/// Incremental accumulator avoids retaining individual student marks.
class AttendanceReportAccumulator {
  AttendanceReportAccumulator(this.period);
  final AnalyticsPeriod period;
  final _counts=<String,int>{};
  final _buckets=<String,List<int>>{};
  int _registers=0;
  void addRegister(String date,Iterable<Object?> statuses){
    _registers++;
    final bucket=date.length==10?
      period.scope==AnalyticsScope.all?date.substring(0,4):
      period.scope==AnalyticsScope.year?date.substring(0,7):date:null;
    final count=bucket==null?null:_buckets.putIfAbsent(bucket,()=>[0,0]);
    for(final status in statuses){
      if(status is! String||!attendanceReportStatuses.contains(status))continue;
      _counts.update(status,(v)=>v+1,ifAbsent:()=>1);
      if(count!=null&&status!='unmarked'){
        count[1]++;
        if(status=='present'||status=='late')count[0]++;
      }
    }
  }
  AttendanceReportSummary finish()=>AttendanceReportSummary(
    registerCount:_registers,counts:Map.unmodifiable(_counts),verifiedAt:DateTime.now(),
    trend:Map.unmodifiable({for(final e in _buckets.entries)e.key:e.value[1]==0?null:e.value[0]*100/e.value[1]}));
}

/// One report batch per dashboard instance, not a process-global financial
/// cache. All readers share an in-flight request for the exact same period.
/// Results expire after five minutes; refresh and role disposal invalidate
/// old requests. The server remains responsible for read authorization.
class SchoolReportBatch {
  SchoolReportBatch({FirebaseFirestore? db,FirebaseAuth? auth,this.liveCache,this.tenant}):_givenDb=db,_givenAuth=auth;
  final SchoolTenantScope? tenant;
  final DashboardLiveCache? liveCache;
  void invalidateSections(Set<String> sections){
    if(sections.contains('finance'))_finance.clear();
    if(sections.contains('attendance'))_attendance.clear();
  }
  final FirebaseFirestore? _givenDb;
  final FirebaseAuth? _givenAuth;
  FirebaseFirestore get _db=>tenant==null?(_givenDb??FirebaseFirestore.instance):throw StateError('Legacy analytics database unavailable for registered schools.');
  FirebaseAuth get _auth=>_givenAuth??FirebaseAuth.instance;
  final _finance=ReportMemo<FinanceReportSummary>();
  final _attendance=ReportMemo<AttendanceReportSummary>();
  int _generation=0;
  bool _disposed=false;
  String? _uid;
  final _published=ReportMemo<List<PublishedAnalyticsMonth>?>();
  AnalyticsPeriod? _livePeriod;
  void invalidate({AnalyticsPeriod? livePeriod}){_generation++;_finance.clear();_attendance.clear();_published.clear();_livePeriod=livePeriod;}
  void dispose(){_disposed=true;invalidate();}
  String _account(){
    final uid=_auth.currentUser?.uid;
    if(tenant!=null&&(tenant!.uid!=uid||!SchoolTenantScope.financeEnabled||!SchoolTenantScope.financeReportsEnabled))throw StateError('School financial analytics unavailable.');
    if(_disposed||uid==null)throw StateError('Sign in again to view school analytics.');
    if(_uid!=uid){invalidate();_uid=uid;}
    return uid;
  }
  void _check(String uid,int generation){
    if(_disposed||_auth.currentUser?.uid!=uid||_generation!=generation){
      throw StateError('Analytics session changed. Refresh the report.');
    }
  }
  Future<List<PublishedAnalyticsMonth>?> _readPublished(AnalyticsPeriod period,String uid,int generation){
    return _published.load(period,()async{
      final now=DateTime.now();
      final months=publishedAnalyticsMonths(period,now);
      if(months.isEmpty||_livePeriod==period)return null;
      try{
        final docs=await Future.wait(months.map((month)=>_db.collection('school_analytics_months').doc(month)
          .get(const GetOptions(source:Source.server)).timeout(const Duration(seconds:10))));
        _check(uid,generation);
        final result=<PublishedAnalyticsMonth>[];
        for(var i=0;i<docs.length;i++){
          final data=docs[i].data();
          if(data==null)return null;
          result.add(PublishedAnalyticsMonth.parse(months[i],data,now));
        }
        return result;
      }on FirebaseException catch(error){
        // Older deployments may not yet expose this collection. The
        // original live reads still independently enforce all permissions.
        if(error.code=='permission-denied'||error.code=='not-found')return null;
        rethrow;
      }on FormatException{
        return null;
      }
    });
  }
  Future<FinanceReportSummary> _tenantFinance(AnalyticsPeriod period,String uid,int generation)async{
    final scope=tenant!;
    Future<void> verify()async{_check(uid,generation);final current=await SchoolTenantScope.verifyOwner(schoolId:scope.schoolId);_check(uid,generation);if(current.uid!=uid)throw StateError('School session changed.');}
    await verify();
    final result=await _finance.load(period,()async{
      final names=['finance_ledger','finance_fee_bills','finance_salary_bills','finance_recurring_bills'];
      final rows=<List<QueryDocumentSnapshot<Map<String,dynamic>>>>[];
      var remaining=40000;
      for(final name in names){final docs=await analyticsDocuments(period.constrain(scope.collection(name),name=='finance_ledger'?'postedMonth':'month'),limit:remaining,checkAccount:()=>_check(uid,generation));remaining-=docs.length;for(final doc in docs){if(doc.metadata.isFromCache||doc.metadata.hasPendingWrites)throw StateError('Financial records could not be verified.');if(name=='finance_ledger'){validateTenantLedger(doc.id,doc.data(),period);}else{validateTenantBill(doc.id,doc.data(),name,period);}}rows.add(docs);}
      _check(uid,generation);
      return FinanceReportSummary.calculate(period,rows[0].map(FinanceEntry.fromSnapshot),rows[1].map(FinanceBill.fromSnapshot),rows[2].map(FinanceBill.fromSnapshot),rows[3].map(FinanceBill.fromSnapshot));
    });
    await verify();return result;
  }
  Future<FinanceReportSummary> finance(AnalyticsPeriod period){
    final uid=_account(),generation=_generation;
    if(tenant!=null)return _tenantFinance(period,uid,generation);
    Future<FinanceReportSummary> load()async{
      void check()=>_check(uid,generation);
      final published=await _readPublished(period,uid,generation);
      check();
      if(published!=null)return PublishedAnalyticsMonth.finance(published);
      final rows=await Future.wait([
        for(final name in ['finance_ledger','finance_fee_bills','finance_salary_bills','finance_recurring_bills'])
          liveCache?.read('finance',name,period.constrain(_db.collection(name),name=='finance_ledger'?'postedMonth':'month'))??
          analyticsDocuments(period.constrain(_db.collection(name),name=='finance_ledger'?'postedMonth':'month'),checkAccount:check),
      ]);
      check();
      return FinanceReportSummary.calculate(period,rows[0].map(FinanceEntry.fromSnapshot),
        rows[1].map(FinanceBill.fromSnapshot),rows[2].map(FinanceBill.fromSnapshot),rows[3].map(FinanceBill.fromSnapshot));
    }
    return _finance.load(period,()=>liveCache?.aggregate('finance','finance',dashboardPeriodKey(period),load,(v)=>v.toAggregate(),FinanceReportSummary.fromAggregate)??load()).then((value){_check(uid,generation);return value;});
  }
  Future<AttendanceReportSummary> attendance(AnalyticsPeriod period){
    final uid=_account(),generation=_generation;
    Future<AttendanceReportSummary> load()async{
      void check()=>_check(uid,generation);
      final published=await _readPublished(period,uid,generation);
      check();
      if(published!=null)return PublishedAnalyticsMonth.attendance(published,period);
      final query=period.constrain(_db.collection('attendance_days'),'date',days:true);
      final days=await (liveCache?.read('attendance','days',query,limit:20000)??analyticsDocuments(query,checkAccount:check,limit:20000));
      final summary=AttendanceReportAccumulator(period);
      // Limit the number of simultaneous register requests. Keep only
      // counts after each batch and fail, rather than publish partial data.
      var marksRead=0;
      final batchSize=liveCache==null?8:1;
      for(var i=0;i<days.length;i+=batchSize){
        check();
        final chunk=days.skip(i).take(batchSize).toList();
        final marks=await Future.wait(chunk.map((d)=>liveCache?.register(d)??d.reference.collection('marks').get(const GetOptions(source:Source.server)).timeout(const Duration(seconds:30)).then((s)=>s.docs)));
        check();
        for(var j=0;j<chunk.length;j++){
          marksRead+=marks[j].length;
          if(marksRead>50000)throw StateError('Attendance report exceeds the safe read limit. Select a smaller period.');
          summary.addRegister((chunk[j].data()['date']??'').toString(),
            marks[j].map((d)=>d.data()['status']));
        }
      }
      return summary.finish();
    }
    return _attendance.load(period,()=>liveCache?.aggregate('attendance','attendance',dashboardPeriodKey(period),load,(v)=>v.toAggregate(),AttendanceReportSummary.fromAggregate)??load()).then((value){_check(uid,generation);return value;});
  }
}

/// Single-flight memoization with bounded lifetime and no caching failures.
class ReportMemo<T> {
  ReportMemo({DateTime Function()? clock}):_clock=clock??DateTime.now;
  final DateTime Function() _clock;
  final _entries=<AnalyticsPeriod,({Future<T> future,DateTime? savedAt})>{};
  static const freshness=Duration(minutes:5);
  Future<T> load(AnalyticsPeriod period,Future<T> Function() loader){
    final old=_entries[period],now=_clock();
    if(old!=null&&(old.savedAt==null||
        !now.isBefore(old.savedAt!)&&now.difference(old.savedAt!)<freshness))return old.future;
    // Keep at most four periods, independent of the database size.
    if(_entries.length>=4&&!_entries.containsKey(period))_entries.remove(_entries.keys.first);
    late final Future<T> future;
    future=Future<T>.sync(loader).then((value){
      if(identical(_entries[period]?.future,future))_entries[period]=(future:future,savedAt:_clock());
      return value;
    },onError:(Object error,StackTrace stack){
      if(identical(_entries[period]?.future,future))_entries.remove(period);
      Error.throwWithStackTrace(error,stack);
    });
    _entries[period]=(future:future,savedAt:null);
    return future;
  }
  void clear()=>_entries.clear();
}

/// Only closed months/years can reuse historical published data. All time
/// requires a coverage manifest, not an optimistic partial list.
List<String> publishedAnalyticsMonths(AnalyticsPeriod period,DateTime now){
  final school=now.toUtc().add(const Duration(hours:5));
  if(period.scope==AnalyticsScope.month&&period.year>=1&&period.month>=1&&period.month<=12&&
      (period.year<school.year||period.year==school.year&&period.month<school.month))return [period.monthKey];
  if(period.scope==AnalyticsScope.year&&period.year>=1&&period.year<school.year){
    return [for(var i=1;i<=12;i++)financeMonth(DateTime(period.year,i))];
  }
  return const [];
}

Map<String,int> _encodeBill(BillingTotals b)=>{'billed':b.billed,'paid':b.paid,'outstanding':b.outstanding};
Map<String,dynamic> _summaryMap(Object? raw){
  if(raw is! Map||raw.keys.any((k)=>k is! String))throw const FormatException('Invalid summary map');
  return Map<String,dynamic>.from(raw);
}
int _summaryInt(Object? raw){
  if(raw is! int||raw<0||raw>9007199254740991)throw const FormatException('Invalid summary integer');
  return raw;
}
BillingTotals _summaryBill(Object? raw){
  final b=_summaryMap(raw);
  final result=BillingTotals(billed:_summaryInt(b['billed']),paid:_summaryInt(b['paid']),outstanding:_summaryInt(b['outstanding']));
  if(result.outstanding>result.billed||result.outstanding<math.max(0,result.billed-result.paid)){
    throw const FormatException('Unreconciled billing totals');
  }
  return result;
}
Map<String,int> _summaryCounts(Object? raw){
  final m=_summaryMap(raw);
  if(m.length!=attendanceReportStatuses.length||!attendanceReportStatuses.every(m.containsKey)){
    throw const FormatException('Invalid status totals');
  }
  return {for(final key in attendanceReportStatuses)key:_summaryInt(m[key])};
}
bool _sameBill(BillingTotals a,BillingTotals b)=>a.billed==b.billed&&a.paid==b.paid&&a.outstanding==b.outstanding;

class PublishedAnalyticsMonth{
  PublishedAnalyticsMonth._(this.month,this.sourceAt,this.credit,this.debit,this.nonSalary,
    this.fees,this.categories,this.other,this.salary,this.expenses,this.registers,this.counts,this.days);
  final String month;
  final DateTime sourceAt;
  final int credit,debit,nonSalary,registers;
  final BillingTotals fees,salary,expenses;
  final Map<String,BillingTotals> categories;
  final Map<String,int> other,counts;
  final Map<String,Map<String,int>> days;

  factory PublishedAnalyticsMonth.parse(String month,Map<String,dynamic> raw,DateTime now){
    if(raw['schemaVersion']!=1||raw['complete']!=true||raw['month']!=month||
      raw['sourceReadAt'] is! Timestamp||raw['publishedAt'] is! Timestamp)throw const FormatException('Unpublished summary');
    final source=(raw['sourceReadAt'] as Timestamp).toDate();
    final published=(raw['publishedAt'] as Timestamp).toDate();
    final age=now.difference(source);
    if(age.isNegative||age>const Duration(days:30)||published.isBefore(source)||
        published.isAfter(now.add(const Duration(minutes:1))))throw const FormatException('Expired summary');
    final f=_summaryMap(raw['finance']),a=_summaryMap(raw['attendance']);
    final categories={for(final e in _summaryMap(f['feeCategories']).entries)e.key:_summaryBill(e.value)};
    final fees=_summaryBill(f['fees']);
    if(categories.keys.any((k)=>!['tuition','transport','one_time'].contains(k))||
        !_sameBill(fees,categories.values.fold(const BillingTotals(),(sum,b)=>sum+b))){
      throw const FormatException('Unreconciled fee categories');
    }
    final other={for(final e in _summaryMap(f['otherFeeTypes']).entries)e.key:_summaryInt(e.value)};
    if(other.values.fold<int>(0,(sum,n)=>sum+n)>(categories['one_time']?.billed??0))throw const FormatException('Invalid fee types');
    final debit=_summaryInt(f['debit']),nonSalary=_summaryInt(f['nonSalaryDebits']);
    if(nonSalary>debit)throw const FormatException('Invalid cash debits');
    final counts=_summaryCounts(a['counts']);
    final days={for(final e in _summaryMap(a['days']).entries)e.key:_summaryCounts(e.value)};
    for(final day in days.keys){
      final parsed=DateTime.tryParse(day);
      if(day.length!=10||!day.startsWith('$month-')||parsed==null||
          '${parsed.year.toString().padLeft(4,'0')}-${parsed.month.toString().padLeft(2,'0')}-${parsed.day.toString().padLeft(2,'0')}'!=day){
        throw const FormatException('Invalid summary day');
      }
    }
    if(attendanceReportStatuses.any((status)=>days.values.fold<int>(0,(sum,d)=>sum+d[status]!)!=counts[status])){
      throw const FormatException('Unreconciled attendance counts');
    }
    final registers=_summaryInt(a['registerCount']);
    if(registers<days.length)throw const FormatException('Invalid register count');
    return PublishedAnalyticsMonth._(month,source,_summaryInt(f['credit']),debit,nonSalary,fees,
      categories,other,_summaryBill(f['salary']),_summaryBill(f['expenses']),registers,counts,days);
  }

  static DateTime oldest(List<PublishedAnalyticsMonth> months)=>months.map((m)=>m.sourceAt)
      .reduce((a,b)=>a.isBefore(b)?a:b);
  static FinanceReportSummary finance(List<PublishedAnalyticsMonth> months){
    final categories=<String,BillingTotals>{},other=<String,int>{};
    var fee=const BillingTotals(),salary=const BillingTotals(),expense=const BillingTotals();
    var nonSalary=0;
    for(final m in months){
      fee=fee+m.fees;salary=salary+m.salary;expense=expense+m.expenses;nonSalary+=m.nonSalary;
      for(final e in m.categories.entries){categories[e.key]=(categories[e.key]??const BillingTotals())+e.value;}
      for(final e in m.other.entries){other.update(e.key,(n)=>n+e.value,ifAbsent:()=>e.value);}
    }
    return FinanceReportSummary(overview:FinanceOverview(
      months:List.unmodifiable(months.map((m)=>FinanceMonthSummary(month:m.month,creditsMinor:m.credit,debitsMinor:m.debit))),
      unpaidFeesMinor:fee.outstanding,unpaidSalariesMinor:salary.outstanding,unpaidExpensesMinor:expense.outstanding,
      recentEntries:const []),feesByMonth:Map.unmodifiable({for(final m in months)m.month:m.fees}),
      feesByCategory:Map.unmodifiable(categories),otherFeeTypes:Map.unmodifiable(other),salary:salary,expenses:expense,
      nonSalaryCashDebits:nonSalary,verifiedAt:oldest(months),published:true);
  }
  static AttendanceReportSummary attendance(List<PublishedAnalyticsMonth> months,AnalyticsPeriod period){
    final counts={for(final status in attendanceReportStatuses)status:0};
    final trend=<String,double?>{};
    double? rate(Map<String,int> c){
      final marked=c['present']!+c['late']!+c['absent']!+c['leave']!;
      return marked==0?null:(c['present']!+c['late']!)*100/marked;
    }
    var registers=0;
    for(final m in months){
      registers+=m.registers;
      for(final status in attendanceReportStatuses){counts[status]=counts[status]!+m.counts[status]!;}
      if(period.scope==AnalyticsScope.year){trend[m.month]=rate(m.counts);}
      else{for(final e in m.days.entries){trend[e.key]=rate(e.value);}}
    }
    return AttendanceReportSummary(registerCount:registers,counts:Map.unmodifiable(counts),trend:Map.unmodifiable(trend),
      verifiedAt:oldest(months),published:true);
  }
}

/// Validate original integer-paisa records before permissive legacy models parse them.
bool _tenantMonth(Object? value)=>value is String&&RegExp(r'^\d{4}-(0[1-9]|1[0-2])$').hasMatch(value);
bool _tenantMoney(Object? value)=>value is int&&value>=0&&value<=100000000000;
void validateTenantLedger(String id,Map<String,dynamic> data,AnalyticsPeriod period){
 final month=data['postedMonth'],amount=data['amountMinor'],stamp=data['createdAt'];
 if(data['entryId']!=id||data['currency']!='PKR'||!['credit','debit'].contains(data['direction'])||!_tenantMoney(amount)||amount==0||!_tenantMonth(month)||!period.includesMonth(month as String)||stamp is! Timestamp||financeMonth(stamp.toDate().toUtc().add(const Duration(hours:5)))!=month||data['sourceType'] is! String||(data['sourceType'] as String).isEmpty||data['category'] is! String)throw StateError('Inconsistent financial ledger entry: '+id);
}
void validateTenantBill(String id,Map<String,dynamic> data,String collection,AnalyticsPeriod period){
 final amount=data['amountMinor'],paid=data['paidMinor'],month=data['month'];
 final categories=switch(collection){'finance_fee_bills'=>const ['tuition','transport','one_time'],'finance_salary_bills'=>const ['salary'],'finance_recurring_bills'=>const ['expense'],_=>const <String>[]};
 if(data['billId']!=id||data['currency']!='PKR'||!categories.contains(data['category'])||!_tenantMonth(month)||!period.includesMonth(month as String)||!_tenantMoney(amount)||!_tenantMoney(paid)||(paid as int)>(amount as int)||data['status']!=(paid==amount?'paid':paid==0?'unpaid':'partial'))throw StateError('Inconsistent financial bill: '+id);
}
