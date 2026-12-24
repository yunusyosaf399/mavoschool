import '../data/analytics_period.dart';
import '../data/school_tenant_scope.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../data/tenant_performance.dart';
import 'analytics_period_selector.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../data/examination_repository.dart';
import '../data/finance_models.dart';
import '../data/school_report_batch.dart';
import '../data/dashboard_live_cache.dart';
import '../data/inventory_department_analytics.dart';
import '../data/school_errors.dart';
import 'dashboard_slide_deck.dart';

const dashboardPurple = Color(0xFF6325A6);

/// Static chart-shaped placeholders: no looping animation or fake values.
class DashboardSkeleton extends StatelessWidget {
  const DashboardSkeleton({super.key, this.full = false});
  final bool full;

  @override
  Widget build(BuildContext context) {
    Widget block(double height, {double? width}) => Container(
      width: width, height: height,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
      ),
    );
    return Semantics(
      label: 'Loading school data',
      child: Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              block(18, width: 155),
              const SizedBox(height: 12),
              block(12, width: 100),
              if (full) ...[
                const SizedBox(height: 20),
                Row(children: [
                  Expanded(child: block(70)),
                  const SizedBox(width: 12),
                  Expanded(child: block(70)),
                ]),
              ],
              const SizedBox(height: 18),
              SizedBox(height: 108, child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (final h in [35.0, 76.0, 52.0, 95.0, 68.0, 105.0])
                    Expanded(child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 5),
                      child: block(h),
                    )),
                ],
              )),
              const SizedBox(height: 12),
              block(10, width: 115),
            ],
          ),
        ),
      ),
    );
  }
}

class _Metric {
  const _Metric(this.label, this.value, {this.money = false, this.percent = false});
  final String label;
  final double value;
  final bool money, percent;
  String get formatted => money ? financeMoney(value.round()) :
      percent ? '${value.toStringAsFixed(1)}%' : value.toStringAsFixed(0);
}

class _Report {
  const _Report(this.title, this.subtitle, this.metrics, {this.note = ''});
  final String title, subtitle, note;
  final List<_Metric> metrics;
}

class OwnerAnalytics extends StatefulWidget {
  const OwnerAnalytics({super.key, required this.slideshow,this.refreshRevision=0,this.leadingGroups=const [],this.period,this.reportBatch,this.sectionRevisions=const {},this.tenant});
  final SchoolTenantScope? tenant;
  final SchoolReportBatch? reportBatch;
  final Map<String,int> sectionRevisions;
  final AnalyticsPeriod? period;
  final List<List<Widget>> leadingGroups;
  final int refreshRevision;
  final bool slideshow;

  @override
  State<OwnerAnalytics> createState() => _OwnerAnalyticsState();
}

class _OwnerAnalyticsState extends State<OwnerAnalytics> {
  final _db = FirebaseFirestore.instance;
  bool get scoped=>widget.tenant!=null;
  void _verifyTenant(){final t=widget.tenant;if(t!=null&&(!SchoolTenantScope.performanceEnabled||FirebaseAuth.instance.currentUser?.uid!=t.uid))throw StateError('School analytics access unavailable.');}
  CollectionReference<Map<String,dynamic>> _collection(String name)=>widget.tenant?.collection(name)??_db.collection(name);
  bool get _schoolFinance=>scoped&&SchoolTenantScope.financeEnabled&&SchoolTenantScope.financeReportsEnabled;
  late final _batch=scoped?SchoolReportBatch(tenant:_schoolFinance?widget.tenant:null):widget.reportBatch??SchoolReportBatch();
  @override void dispose(){if(scoped||widget.reportBatch==null)_batch.dispose();super.dispose();}
  late AnalyticsPeriod _period=widget.period??AnalyticsPeriod.current();
  void _selectPeriod(AnalyticsPeriod p){setState((){_period=p;_finance=_loadFinance();_canteen=_loadInventory('canteen');_stationery=_loadInventory('stationery');_attendance=_loadAttendance();_exams=_loadExams();_observeLoads();});}
  late var _finance = _loadFinance();
  late var _canteen = _loadInventory('canteen');
  late var _stationery = _loadInventory('stationery');
  late var _attendance = _loadAttendance();
  late var _exams = _loadExams();
  static const _titles = [
    'Cash flow', 'Tuition fees', 'Transport fees', 'Other fees',
    'Salary', 'Expenses', 'Canteen sales', 'Stationery sales',
    'Attendance', 'Examination status', 'Marks completion', 'Marks performance',
  ];

  @override
  void initState() {
    super.initState();
    // Start all reports once, even if the saved slideshow opens on only one.
    // Attach an error listener now; each FutureBuilder still receives its error.
    _observeLoads();
  }
  void _observeLoads(){
    for (final future in [_finance, _canteen, _stationery, _attendance, _exams]) {
      unawaited(future.then<void>((_) {}, onError: (Object _, StackTrace __) {}));
    }
  }

  @override
  void didUpdateWidget(covariant OwnerAnalytics oldWidget) {
    super.didUpdateWidget(oldWidget);
    final all=oldWidget.period!=widget.period||(_batch.liveCache==null&&oldWidget.refreshRevision!=widget.refreshRevision);
    bool changed(String s)=>all||oldWidget.sectionRevisions[s]!=widget.sectionRevisions[s];
    _period=widget.period??_period;
    if(widget.reportBatch==null&&oldWidget.refreshRevision!=widget.refreshRevision)_batch.invalidate();
    if(changed('finance'))_finance=_loadFinance();
    if(changed('inventory')){_canteen=_loadInventory('canteen');_stationery=_loadInventory('stationery');}
    if(changed('attendance'))_attendance=_loadAttendance();
    if(changed('exams'))_exams=_loadExams();
    if(all||changed('finance')||changed('inventory')||changed('attendance')||changed('exams'))_observeLoads();
  }

  Future<List<_Report>> _loadFinance() async {
    if(scoped&&!_schoolFinance)return [];
    final period=_period;
    final data=await _batch.finance(period);
    final label=period.label+' · '+data.sourceLabel;
    _Metric cash(String label,int amount)=>_Metric(label,amount.toDouble(),money:true);
    List<_Metric> billMetrics(BillingTotals bills)=>[cash('Billed',bills.billed),
      cash('Paid against bills',bills.paid),cash('Outstanding',bills.outstanding)];
    final credit=data.overview.creditsMinor,debit=data.overview.debitsMinor;
    return [
      _Report('Cash flow', '$label • posted cash transactions', [
        cash('Credit',credit),cash('Debit',debit),cash('Net cash flow',credit-debit),
      ]),
      for(final category in ['tuition','transport'])
        _Report(category=='tuition'?'Tuition fees':'Transport fees',
          '$label • bills issued in selected period',
          billMetrics(data.feesByCategory[category]??const BillingTotals())),
      _Report('Other fees','$label • amount billed by fee type',[
        ...billMetrics(data.feesByCategory['one_time']??const BillingTotals()),
        for(final type in {...financeOneTimeCategories,...data.otherFeeTypes.keys})
          if(type.isNotEmpty)cash(type,data.otherFeeTypes[type]??0),
      ],note:'Fee type bars show billed amounts, not additional revenue.'),
      _Report('Salary','$label • salary bills',billMetrics(data.salary)),
      _Report('Expenses','$label • recurring bills and cash payments',[
        ...billMetrics(data.expenses),cash('Non-salary cash debits',data.nonSalaryCashDebits),
      ],note:'Cash payments and bill totals are different measures; do not add them. Non-salary debits include recorded refunds and reversals.'),
    ];
  }

  Map<String,dynamic> _encodeReports(List<_Report> reports)=>{'reports':[for(final r in reports){'title':r.title,'subtitle':r.subtitle,'note':r.note,'metrics':[for(final m in r.metrics){'label':m.label,'value':m.value,'money':m.money,'percent':m.percent}]}]};
  List<_Report> _decodeReports(Map<String,dynamic> raw)=>[for(final r in raw['reports'] as List)_Report(r['title'] as String,(r['subtitle'] as String)+' · Saved local snapshot',[for(final m in r['metrics'] as List)_Metric(m['label'] as String,(m['value'] as num).toDouble(),money:m['money']==true,percent:m['percent']==true)],note:r['note'] as String)];
  Future<List<_Report>> _loadInventory(String department){
    if(scoped)return Future.value([]);
    final period=_period;
    return _batch.liveCache?.aggregate('inventory','inventory-'+department,dashboardPeriodKey(period),()=>_loadInventoryLive(department,period),_encodeReports,_decodeReports)??_loadInventoryLive(department,period);
  }
  Future<List<_Report>> _loadInventoryLive(String department,AnalyticsPeriod period) async {
    final data = await InventoryDepartmentAnalyticsRepository(firestore: _db,liveCache:_batch.liveCache).load(
      department: department, period: period.scope==AnalyticsScope.all?InventoryReportPeriod.all:period.scope==AnalyticsScope.year?InventoryReportPeriod.year:InventoryReportPeriod.month,
      year: period.year, month: period.month,
    ).timeout(const Duration(seconds: 30));
    final title = department == 'canteen' ? 'Canteen sales' : 'Stationery sales';
    return [
      _Report(title, period.label+' • PKR', [
        _Metric('Sales value', data.salesMinor.toDouble(), money: true),
        _Metric('Stock purchases', data.purchaseMinor.toDouble(), money: true),
        if (data.completeCostCoverage)
          _Metric('Estimated gross profit', data.estimatedProfitMinor.toDouble(), money: true),
      ], note: '${data.stockUnits} units in stock now • ${data.soldUnits} units sold.'
          '${data.completeCostCoverage ? '' : ' Profit unavailable: purchase costs missing.'}'
          '${data.limited ? ' History limit reached; totals may be incomplete.' : ''}'
          ' Profit is estimated using current purchase costs.'),
    ];
  }

  Future<List<_Report>> _loadAttendance() async {
    final period=_period;
    if(scoped&&(!SchoolTenantScope.performanceEnabled||!SchoolTenantScope.attendanceEnabled))return [_Report('Attendance',period.label,[],note:'Attendance integration unavailable.')];
    final data=scoped?await _tenantAttendance(period):await _batch.attendance(period);
    return [_Report('Attendance',period.label+' • recorded class registers',[
      for(final status in attendanceReportStatuses)
        _Metric(status[0].toUpperCase()+status.substring(1),(data.counts[status]??0).toDouble()),
    ],note:'${data.sourceLabel}. ${data.registerCount} class registers recorded. Missing registers are not counted as absences.')];
  }

  Future<AttendanceReportSummary> _tenantAttendance(AnalyticsPeriod period)async{
    _verifyTenant();
    final days=await analyticsDocuments(period.constrain(_collection('attendance_days'),'date',days:true),limit:4000,checkAccount:_verifyTenant);
    final accumulator=AttendanceReportAccumulator(period);var reads=0;
    for(var i=0;i<days.length;i+=6){
      final group=days.skip(i).take(6).toList();
      final marks=await Future.wait(group.map((d)=>analyticsDocuments(d.reference.collection('marks'),limit:1000,checkAccount:_verifyTenant)));
      for(var j=0;j<group.length;j++){
        reads+=marks[j].length;if(reads>30000)throw StateError('Attendance read limit exceeded. Select a smaller period.');
        final day=group[j].data();
        if(marks[j].any((m)=>m.data()['classId']!=day['classId']||m.data()['studentId']!=m.id||m.data()['date']!=day['date']||!attendanceReportStatuses.contains(m.data()['status'])))throw StateError('Inconsistent attendance register.');
        accumulator.addRegister(day['date'].toString(),marks[j].map((m)=>m.data()['status']));
      }
    }
    _verifyTenant();return accumulator.finish();
  }
  Future<List<_Report>> _loadExams(){
    final period=_period;
    if(scoped&&!SchoolTenantScope.performanceEnabled)return Future.value([for(final title in _titles.skip(9))_Report(title,period.label,[],note:'Academic analytics unavailable.')]);
    if(scoped)return _loadTenantExams(period);
    return _batch.liveCache?.aggregate('exams','exams',dashboardPeriodKey(period),()=>_loadExamsLive(period),_encodeReports,_decodeReports)??_loadExamsLive(period);
  }
  Future<List<_Report>> _loadTenantExams(AnalyticsPeriod period)async{
    _verifyTenant();
    if(!SchoolTenantScope.examsEnabled)return [for(final title in _titles.skip(9))_Report(title,period.label,[],note:'Examination integration unavailable.')];
    final report=await TenantPerformanceRepository(widget.tenant!).load(period);
    return [
      _Report('Examination status',period.label+' • recorded papers and tests',[
        for(final e in report.status.entries)_Metric(e.key,e.value.toDouble()),
      ],note:'School-specific published examination records.'),
      _Report('Marks completion',period.label+' • frozen examination rosters',[
        _Metric('Marks recorded',report.marked.toDouble()),_Metric('Marks pending',(report.expected-report.marked).toDouble()),
      ],note:'Includes term papers and class tests.'),
      _Report('Marks performance','Mean percentage • latest 10 released papers',[
        for(final p in report.papers)_Metric(p.label,p.percentage,percent:true),
      ],note:'Only verified complete released marks. Not a school-wide average.'),
    ];
  }
  Future<List<_Report>> _loadExamsLive(AnalyticsPeriod period) async {
    final query=period.constrain(_db.collection('examinations'),'examDate',days:true);
    final papers=(await (_batch.liveCache?.read('exams','papers',query)??analyticsDocuments(query))).where((p)=>p.data()['active']==true||p.data()['resultStatus']=='released').toList();
    int status(String value) => papers.where((p) => (p.data()['resultStatus'] ?? 'draft') == value).length;
    final managed = papers.where((p) => p.data()['cycleId'] != null).toList();
    final expected = managed.fold<int>(0, (n, p) => n + examStrings(p.data()['expectedStudentIds']).length);
    final marked = managed.fold<int>(0, (n, p) {
      final d = p.data();
      return n + examStrings(d['markedStudentIds']).toSet()
        .intersection(examStrings(d['expectedStudentIds']).toSet()).length;
    });
    final eligible = papers.where((p) => p.data()['resultStatus'] == 'released').toList()
      ..sort((a,b) => (b.data()['examDate'] ?? '').toString().compareTo((a.data()['examDate'] ?? '').toString()));
    final sample = eligible.take(10).toList();
    List<_Metric> performance = [];
    var performanceUnavailable = false;
    try {
    final scoresByPaper = await Future.wait([
      for (final p in sample) () async {
        final max = p.data()['maxMarks'];
        final query=p.reference.collection('marks');
        final scores=await (_batch.liveCache?.read('exams','marks/'+p.id,query)??query.get(const GetOptions(source:Source.server)).then((s)=>s.docs));
        final values = scores.map((d) => d.data()['score']).whereType<num>()
            .where((v) => max is num && max > 0 && v >= 0 && v <= max).toList();
        if (max is! num || max <= 0 || values.isEmpty) return null;
        return _Metric('${p.data()['className'] ?? ''} • ${p.data()['subject'] ?? p.id}',
          values.fold<double>(0, (s, v) => s + v.toDouble()) / values.length / max * 100,
          percent: true);
      }(),
    ]).timeout(const Duration(seconds: 25));
    performance = scoresByPaper.whereType<_Metric>().toList();
    } catch (_) {
      performanceUnavailable = true;
    }
    return [
      _Report('Examination status', period.label+' • recorded papers and tests',[
        _Metric('Draft papers', status('draft').toDouble()),
        _Metric('Submitted for review', status('submitted').toDouble()),
        _Metric('Released papers', status('released').toDouble()),
      ],note:papers.length.toString()+' papers in selected period.'),
      _Report('Marks completion', period.label+' • managed term papers', [
        _Metric('Marks recorded', marked.toDouble()),
        _Metric('Marks pending', math.max(0, expected - marked).toDouble()),
      ], note: 'Based on the examination roster ledger; excludes older unmanaged papers.'),
      _Report('Marks performance', 'Mean percentage • latest 10 released papers in loaded records', performance,
        note: performanceUnavailable ? 'Marks could not be loaded. The next update will retry.' : 'Only recorded valid scores are included. Not a school-wide average.'),
    ];
  }

  Widget _report(int index) {
    final (future, offset) = switch (index) {
      <= 5 => (_finance, index),
      6 => (_canteen, 0),
      7 => (_stationery, 0),
      8 => (_attendance, 0),
      _ => (_exams, index - 9),
    };
    return FutureBuilder<List<_Report>>(
      key: ValueKey((index,_period)),
      future: future,
      builder: (context, snapshot) {
        if (snapshot.hasError) return Card(child: ListTile(
          title: Text(_titles[index]), subtitle: Text(schoolErrorMessage(snapshot.error!)),
        ));
        if (!snapshot.hasData) return const DashboardSkeleton();
        return _ReportCard(
          key: ValueKey(index),
          report: snapshot.data![offset],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context)=>LayoutBuilder(builder:(context,c){
    final columns=c.maxWidth>=900?3:c.maxWidth>=580?2:1;
    final height=columns==1?330.0:280.0;
    if(scoped&&FirebaseAuth.instance.currentUser?.uid!=widget.tenant!.uid)return const Text('School session changed.');
    final groups=[
      ...widget.leadingGroups,
      if(!scoped||_schoolFinance)for(var i=0;i<6;i+=2) [_report(i),_report(i+1)],
      if(!scoped)[_report(6),_report(7)],
      if(!scoped||SchoolTenantScope.performanceEnabled)for(var i=8;i<_titles.length;i+=2) [_report(i),_report(i+1)],
    ];
    final rows=(groups.fold<int>(1,(n,g)=>math.max(n,g.length))/columns).ceil();
    return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      if(widget.period==null)AnalyticsPeriodSelector(value:_period,onChanged:_selectPeriod),
      DashboardSlideDeck(label:'graph group',compactControls:true,height:height*rows+DashboardGraphPage.gap*(rows-1),
        autoplay:widget.slideshow,interval:const Duration(seconds:10),pages:[
          for(final group in groups)DashboardGraphPage(cards:group,columns:columns,cardHeight:height),
        ]),
    ]);
  });
}

class _ReportCard extends StatelessWidget {
  const _ReportCard({super.key, required this.report});
  final _Report report;
  @override
  Widget build(BuildContext context) {
    final max = report.metrics.every((m)=>m.percent)?100.0:report.metrics.fold<double>(1, (v,m) => math.max(v, m.value.abs()));
    return Card(
      margin: EdgeInsets.zero,
      child: SingleChildScrollView(child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(report.title,maxLines:2,overflow:TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text(report.subtitle,maxLines:2,overflow:TextOverflow.ellipsis, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 11)),
          const SizedBox(height: 10),
          if (report.metrics.isEmpty) const Text('No records available for this report.'),
          for (final metric in report.metrics) ...[
            Row(children: [
              Expanded(child: Text(metric.label,maxLines:2,overflow:TextOverflow.ellipsis,style:const TextStyle(fontSize:12))),
              const SizedBox(width: 8),
              Flexible(child:FittedBox(fit:BoxFit.scaleDown,alignment:Alignment.centerRight,child:Text(metric.formatted, style: const TextStyle(fontWeight: FontWeight.w700,fontSize:12)))),
            ]),
            const SizedBox(height: 5),
            TweenAnimationBuilder<double>(
              tween: Tween(begin: 0.0, end: metric.value.abs() / max),
              duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 850),
              curve: Curves.easeOutCubic,
              builder: (context, fraction, _) => Container(
                height: 9,
                decoration: BoxDecoration(color: Theme.of(context).colorScheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(5)),
                child: FractionallySizedBox(
                  alignment: Alignment.centerLeft,
                  widthFactor: fraction.clamp(0.0, 1.0).toDouble(),
                  child: DecoratedBox(decoration: BoxDecoration(
                    color: metric.value < 0 ? Theme.of(context).colorScheme.error : Theme.of(context).colorScheme.primary,
                    borderRadius: BorderRadius.circular(5),
                  )),
                ),
              ),
            ),
            const SizedBox(height: 8),
          ],
          if (report.note.isNotEmpty) Text(report.note, style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant)),
        ]),
      )),
    );
  }
}
