import '../data/analytics_period.dart';
import 'analytics_period_selector.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'dashboard_slide_deck.dart';
import 'package:firebase_core/firebase_core.dart';

import '../data/finance_models.dart';
import '../data/finance_repository.dart';
import '../data/school_report_batch.dart';
import '../data/school_errors.dart';
import 'finance_common.dart';
import 'inventory_sales_analytics_section.dart';

class FinanceAnalyticsTab extends StatefulWidget {
  const FinanceAnalyticsTab({super.key, required this.repository});
  final FinanceRepository repository;

  @override
  State<FinanceAnalyticsTab> createState() => _FinanceAnalyticsTabState();
}

class _FinanceAnalyticsTabState extends State<FinanceAnalyticsTab> {
  late AnalyticsPeriod _period=AnalyticsPeriod.current(scope:AnalyticsScope.recent);
  late Future<FinanceOverview> _overview = _load();
  Future<FinanceOverview> _load()=>_period.scope==AnalyticsScope.recent?widget.repository.loadOverview():widget.repository.loadPeriodOverview(_period);

  void _refresh() => setState(() {
    _overview = _load();
  });

  @override
  Widget build(BuildContext context) => Column(children:[Padding(padding:const EdgeInsets.symmetric(horizontal:12),child:AnalyticsPeriodSelector(value:_period,recentLabel:'Last 6 months',onChanged:(p){setState(()=>_period=p);_refresh();})),Expanded(child:FutureBuilder<FinanceOverview>(
    future: _overview,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return Center(child: Column(
          mainAxisSize: MainAxisSize.min, children: [
            Text(schoolErrorMessage(snapshot.error!)),
            OutlinedButton(
              onPressed: _refresh,
              child: const Text('Retry analytics')),
          ],
        ));
      }
      if (snapshot.connectionState==ConnectionState.waiting||!snapshot.hasData) {
        return const Center(child: CircularProgressIndicator());
      }
      final data = snapshot.data!;
      return RefreshIndicator(
        onRefresh: () async {
          _refresh();
          await _overview;
        },
        child: ListView(
          key: const Key('finance_analytics_scroll'),
          padding: const EdgeInsets.fromLTRB(14, 16, 14, 30),
          children: [
            Row(children: [
              Expanded(child: Text('Finance dashboard & analytics',
                style: Theme.of(context).textTheme.titleMedium)),
              IconButton(
                tooltip: 'Refresh finance analytics',
                onPressed: _refresh,
                icon: const Icon(Icons.refresh_outlined)),
            ]),
            const SizedBox(height: 5),
            Text((_period.scope==AnalyticsScope.recent?'Last six months':_period.label)+' of recorded cash transactions and generated but unpaid bills. Generated obligations are not counted as credit or debit.',
              style: TextStyle(fontSize: 12)),
            const SizedBox(height: 12),
            _FinanceCards(data: data,periodTotals:_period.scope!=AnalyticsScope.recent),
            const SizedBox(height: 14),
            Card(child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Monthly credits vs debits',
                    style: Theme.of(context).textTheme.titleSmall),
                  const SizedBox(height: 7),
                  const Text('Cash received (credit) and cash paid (debit)',
                    style: TextStyle(fontSize: 11)),
                  const SizedBox(height: 16),
                  _FinanceMonthlyChart(data: data.months),
                ],
              ),
            )),
            const SizedBox(height: 12),
            InventorySalesAnalyticsSection(
              key: const Key('finance_inventory_sales_analytics'),period:_period.scope==AnalyticsScope.recent?null:_period,
            ),
            const SizedBox(height: 10),
            Card(child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Recent ledger transactions',
                    style: Theme.of(context).textTheme.titleSmall),
                  if (data.recentEntries.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 20),
                      child: Text('No completed financial transactions yet.')),
                  for (final entry in data.recentEntries)
                    ListTile(
                      dense: true,
                      title: Text('${entry.displayName} · ${entry.category}'),
                      subtitle: Text(
                        '${entry.sourceType} · ${entry.postedMonth}\n'
                        '${entry.payerName.isNotEmpty ? 'Payer: ${entry.payerName} · ' : ''}Receipt ${entry.id} · ${entry.method}'),
                      isThreeLine: true,
                      trailing: Text(
                        '${entry.direction == 'credit' ? '+' : '-'}'
                        '${financeMoney(entry.amountMinor)}',
                        style: TextStyle(
                          color: entry.direction == 'credit'
                            ? Colors.green.shade700
                            : Theme.of(context).colorScheme.error,
                          fontWeight: FontWeight.bold)),
                    ),
                ],
              ),
            )),
            const SizedBox(height: 10),
            Text(_period.scope==AnalyticsScope.recent?'Recent view: six calendar months, limited historical records.':'Reporting scope: '+_period.label+'. Outstanding balances reflect current unpaid amounts on bills issued in this period.',
              style: TextStyle(fontSize: 11)),
          ],
        ),
      );
    },
  ))]);
}

class _FinanceCards extends StatelessWidget {
  const _FinanceCards({required this.data,this.periodTotals=false});
  final FinanceOverview data;
  final bool periodTotals;

  @override
  Widget build(BuildContext context) {
    final current = periodTotals?FinanceMonthSummary(month:'',creditsMinor:data.months.fold<int>(0,(n,m)=>n+m.creditsMinor),debitsMinor:data.months.fold<int>(0,(n,m)=>n+m.debitsMinor)):data.months.last;
    final metrics = <({String label, int amount, IconData icon})>[
      (label: periodTotals?'Credit in period':'Credit this month', amount: current.creditsMinor,
        icon: Icons.south_west),
      (label: periodTotals?'Debit in period':'Debit this month', amount: current.debitsMinor,
        icon: Icons.north_east),
      (label: periodTotals?'Net cash in period':'Net cash this month', amount: current.netMinor,
        icon: Icons.account_balance_wallet_outlined),
      (label: periodTotals?'Outstanding fees':'Outstanding fees (6 mo)', amount: data.unpaidFeesMinor,
        icon: Icons.receipt_long_outlined),
      (label: periodTotals?'Unpaid salaries':'Unpaid salaries (6 mo)', amount: data.unpaidSalariesMinor,
        icon: Icons.badge_outlined),
      (label: periodTotals?'Unpaid recurring bills':'Unpaid recurring bills (6 mo)', amount: data.unpaidExpensesMinor,
        icon: Icons.home_work_outlined),
    ];
    return Wrap(spacing: 8, runSpacing: 8, children: [
      for (final metric in metrics)
        SizedBox(width: 175, child: Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(13),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(metric.icon,
                  color: Theme.of(context).colorScheme.primary, size: 21),
                const SizedBox(height: 9),
                Text(financeMoney(metric.amount),
                  style: const TextStyle(
                    fontSize: 17, fontWeight: FontWeight.w800)),
                const SizedBox(height: 4),
                Text(metric.label, style: const TextStyle(fontSize: 11)),
              ],
            ),
          ),
        )),
    ]);
  }
}

class _FinanceMonthlyChart extends StatelessWidget {
  const _FinanceMonthlyChart({required this.data});
  final List<FinanceMonthSummary> data;

  @override
  Widget build(BuildContext context) {
    final ceiling = math.max(1, data.fold<int>(0, (peak, month) =>
        math.max(peak, math.max(month.creditsMinor, month.debitsMinor))));
    return Column(
      children: [
        Row(children: [
          Icon(Icons.circle, color: Colors.green.shade700, size: 12),
          const Text(' Credits', style: TextStyle(fontSize: 11)),
          const SizedBox(width: 16),
          Icon(Icons.circle,
              color: Theme.of(context).colorScheme.error, size: 12),
          const Text(' Debits', style: TextStyle(fontSize: 11)),
        ]),
        const SizedBox(height: 12),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (final month in data)
                SizedBox(width: 72, child: Column(
                  children: [
                    SizedBox(height: 148, child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Container(
                          key: Key('finance_credit_bar_${month.month}'),
                          width: 24,
                          height: math.max(3, 134 * month.creditsMinor / ceiling),
                          color: Colors.green.shade600,
                        ),
                        const SizedBox(width: 4),
                        Container(
                          key: Key('finance_debit_bar_${month.month}'),
                          width: 24,
                          height: math.max(3, 134 * month.debitsMinor / ceiling),
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ],
                    )),
                    const SizedBox(height: 7),
                    Text(month.month,
                      style: const TextStyle(fontSize: 11)),
                  ],
                )),
            ],
          ),
        ),
      ],
    );
  }
}

/// Compact owner/principal overview with persisted card choices and optional
/// 10-second rotation. No timers are started when rotation is off.
class FinanceDashboardPreview extends StatefulWidget {
  const FinanceDashboardPreview({super.key, this.refreshRevision = 0, this.repository,this.carousel=false,this.autoplay=true,this.period,this.reportBatch,this.onSharedRefresh,this.showRefresh=true});
  final SchoolReportBatch? reportBatch;
  final VoidCallback? onSharedRefresh;
  final bool showRefresh;
  final AnalyticsPeriod? period;
  final bool carousel,autoplay;
  final int refreshRevision;
  final FinanceRepository? repository;
  @override
  State<FinanceDashboardPreview> createState() => _FinanceDashboardPreviewState();
}

class _FinanceDashboardPreviewState extends State<FinanceDashboardPreview>
    with WidgetsBindingObserver {
  late final FinanceRepository _repo = widget.repository ?? FinanceRepository();
  // Retain only the authorized dashboard session's last successful totals.
  // No financial figures are written to shared preferences or disk.
  FinanceOverview? _cached;
  DateTime? _syncedAt;
  bool _publishedSummary=false,_localSummary=false;
  String get _syncLabel=>_publishedSummary&&_syncedAt!=null?
    'Published snapshot · ${_syncedAt!.toUtc().toIso8601String().substring(0,10)} UTC':'Last synced';
  Object? _syncError;
  Future<void>? _inFlight;
  bool _refreshQueued = false;
  Timer? _syncTimerHandle;
  static const _syncInterval = Duration(minutes: 5);

  bool get _stale => _syncedAt == null ||
      DateTime.now().difference(_syncedAt!) >= _syncInterval ||
      (widget.period==null&&financeMonth(DateTime.now()) != _cached?.months.lastOrNull?.month);

  bool get _active => mounted &&
      (WidgetsBinding.instance.lifecycleState == null ||
       WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) &&
      (ModalRoute.of(context)?.isCurrent ?? true);

  Future<void> _refresh({bool force = false}) {
    if (!mounted) return Future<void>.value();
    final pending = _inFlight;
    if (pending != null) {
      if (force) _refreshQueued = true;
      return pending;
    }
    if (!force && !_stale) return Future<void>.value();
    final next = Future<void>.microtask(_synchronize);
    setState(() { _inFlight = next; });
    return next;
  }

  void _requestRefresh(){
    final shared=widget.onSharedRefresh;
    if(shared!=null){shared();}else{unawaited(_refresh(force:true));}
  }

  Future<void> _synchronize() async {
    try {
      final period=widget.period;
      final batch=widget.reportBatch;
      final summary=period!=null&&batch!=null?await batch.finance(period):null;
      final value=summary?.overview??(period==null?await _repo.loadOverview():await _repo.loadPeriodOverview(period));
      if (!mounted||widget.period!=period) return;
      setState(() {
        _cached = value;
        _syncedAt = summary?.verifiedAt??DateTime.now();
        _publishedSummary=summary?.published??false;
        _localSummary=summary?.localCache??false;
        _syncError = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _syncError = error;
        // Never retain totals after authorization has been revoked.
        if (error is FirebaseException &&
            (error.code == 'permission-denied' || error.code == 'unauthenticated')) {
          _cached = null;
          _syncedAt = null;
        }
      });
    } finally {
      if (mounted) {
        final queued = _refreshQueued;
        setState(() { _inFlight = null; _refreshQueued = false; });
        if (queued) unawaited(_refresh(force: true));
      }
    }
  }

  @override
  void didUpdateWidget(covariant FinanceDashboardPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshRevision != widget.refreshRevision || oldWidget.period!=widget.period) {
      if(oldWidget.period!=widget.period){_cached=null;_syncedAt=null;_syncError=null;_localSummary=false;}
      // Defer until the parent route has finished rebuilding.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_refresh(force: true));
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _active && widget.reportBatch==null) {
      unawaited(_refresh());
    }
  }
  final Set<String> _shown = {'credit', 'debit', 'net', 'fees'};
  bool _rotate = false;
  int _rotationIndex = 0;
  Timer? _timer;

  static const options = <String, String>{
    'credit': 'Credit this month',
    'debit': 'Debit this month',
    'net': 'Net cash this month',
    'fees': 'Outstanding fees (6 mo)',
    'salaries': 'Unpaid salaries (6 mo)',
    'expenses': 'Unpaid recurring expenses (6 mo)',
  };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_loadSettings());
    // Run once after the first frame, then refresh only while the dashboard
    // is active. Scrolling and card rotation never cause another read.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_refresh());
    });
    _syncTimerHandle = Timer.periodic(_syncInterval, (_) {
      if (_active&&widget.reportBatch==null) unawaited(_refresh(force: true));
    });
  }

  Future<void> _loadSettings() async {
    try {
      final saved = await _repo.loadDashboardPreferences();
      if (!mounted || saved == null) return;
      final stored = (saved['visibleCards'] as List?)
          ?.whereType<String>()
          .where(options.containsKey)
          .toSet();
      setState(() {
        if (stored != null && stored.isNotEmpty) {
          _shown
            ..clear()
            ..addAll(stored);
        }
        _rotate = saved['rotate'] == true;
      });
      _syncTimer();
    } catch (_) {
      // No persisted preferences yet; default cards remain available.
    }
  }

  void _syncTimer() {
    _timer?.cancel();
    _timer = null;
    if (widget.carousel || !_rotate || _shown.length <= 1) return;
    _timer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (mounted) setState(() => _rotationIndex++);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _syncTimerHandle?.cancel();
    _timer?.cancel();
    _cached = null;
    super.dispose();
  }

  Future<void> _customize() async {
    final selected = {..._shown};
    var rotate = _rotate;
    final approved = await showDialog<bool>(
      context: context,
      builder: (_) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          scrollable: true,
          title: const Text('Customize finance cards'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final entry in options.entries)
                CheckboxListTile(
                  value: selected.contains(entry.key),
                  title: Text(entry.value,
                    style: const TextStyle(fontSize: 12)),
                  onChanged: (v) => update(() {
                    if (v == true) {
                      selected.add(entry.key);
                    } else if (selected.length > 1) {
                      selected.remove(entry.key);
                    }
                  }),
                ),
              SwitchListTile(
                value: rotate,
                title: const Text('Rotate cards every 10 seconds'),
                subtitle: const Text('Show one selected metric at a time'),
                onChanged: (v) => update(() => rotate = v),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
            FilledButton(
              key: const Key('finance_save_dashboard_preferences'),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Apply cards')),
          ],
        ),
      ),
    );
    if (approved != true || !mounted) return;
    setState(() {
      _shown
        ..clear()
        ..addAll(selected);
      _rotate = rotate;
      _rotationIndex = 0;
    });
    _syncTimer();
    try {
      await _repo.saveDashboardPreferences(
        visibleCards: _shown.toList(),
        rotate: _rotate,
      );
    } catch (error) {
      if (mounted) financeSnack(context,
          'Cards changed for this session, but preferences were not saved: '
          '${schoolErrorMessage(error)}');
    }
  }

  List<({String key, String label, int minor, IconData icon})>
      _metrics(FinanceOverview data) {
    final now = widget.period==null?data.months.last:FinanceMonthSummary(month:'',creditsMinor:data.creditsMinor,debitsMinor:data.debitsMinor);
    return [
      (key: 'credit', label: widget.period==null?options['credit']!:'Credit in period',
       minor: now.creditsMinor, icon: Icons.south_west),
      (key: 'debit', label: widget.period==null?options['debit']!:'Debit in period',
       minor: now.debitsMinor, icon: Icons.north_east),
      (key: 'net', label: widget.period==null?options['net']!:'Net cash in period',
       minor: now.netMinor, icon: Icons.account_balance_wallet_outlined),
      (key: 'fees', label: widget.period==null?options['fees']!:'Outstanding fees',
       minor: data.unpaidFeesMinor, icon: Icons.receipt_long_outlined),
      (key: 'salaries', label: widget.period==null?options['salaries']!:'Unpaid salaries',
       minor: data.unpaidSalariesMinor, icon: Icons.badge_outlined),
      (key: 'expenses', label: widget.period==null?options['expenses']!:'Unpaid recurring bills',
       minor: data.unpaidExpensesMinor, icon: Icons.home_work_outlined),
    ];
  }

  Color _metricColor(String key,int amount, bool dark) {
    final green=dark?const Color(0xFF76D6A0):const Color(0xFF187B49);
    final orange=dark?const Color(0xFFFFC078):const Color(0xFFAE570D);
    final red=dark?const Color(0xFFFF9094):const Color(0xFFC43848);
    if(key=='net')return amount<0?red:green;
    if(key=='credit'||amount==0)return green;
    if(key=='debit'||key=='fees')return orange;
    return red;
  }

  Widget _compactFinance(BuildContext context) {
    final data=_cached;
    final theme=Theme.of(context);
    final colors=theme.colorScheme;
    final dark=theme.brightness==Brightness.dark;
    final status=_inFlight!=null
      ? (data==null?'Loading totals…':'Syncing · showing saved totals')
      : _syncError!=null
        ? (data==null?'Could not load totals':'Sync failed · showing last saved totals')
        : _syncedAt==null?'Not synced yet':
          _localSummary?'Saved local totals · verifying server':_publishedSummary?_syncLabel:'Last synced: ${MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(_syncedAt!))}';
    return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      Row(children:[
        Expanded(child:Text(status,key:const Key('finance_dashboard_sync_status'),
          maxLines:1,overflow:TextOverflow.ellipsis,
          style:TextStyle(fontSize:10,color:colors.onSurfaceVariant))),
        if(widget.showRefresh)IconButton(tooltip:'Refresh financial data',iconSize:18,
          visualDensity:VisualDensity.compact,padding:EdgeInsets.zero,
          constraints:const BoxConstraints(minWidth:32,minHeight:30),
          onPressed:_inFlight==null?_requestRefresh:null,
          icon:const Icon(Icons.refresh)),
      ]),
      if(data==null) SizedBox(height:88,child:Center(child:_syncError!=null&&_inFlight==null
        ?Text(schoolErrorMessage(_syncError!),maxLines:2,overflow:TextOverflow.ellipsis)
        :const LinearProgressIndicator()))
      else LayoutBuilder(builder:(context,c){
        final metrics=_metrics(data);
        final wide=c.maxWidth>=680;
        return DashboardSlideDeck(key:const Key('compact_finance_deck'),
          label:'finance cards',height:88,compactControls:true,
          interval:const Duration(seconds:6),autoplay:widget.autoplay,pages:[
          for(var i=0;i<metrics.length;i+=3)Row(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
            for(var j=i;j<i+3&&j<metrics.length;j++) ...[
              if(j>i)const SizedBox(width:8),
              Expanded(child:Builder(builder:(context){
                final metric=metrics[j];
                final tone=_metricColor(metric.key,metric.minor,dark);
                final value=Text(financeMoney(metric.minor),maxLines:1,
                  style:TextStyle(fontSize:wide?23:17,fontWeight:FontWeight.w800,color:tone));
                final details=Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
                  FittedBox(fit:BoxFit.scaleDown,alignment:Alignment.centerLeft,child:value),
                  const SizedBox(height:3),
                  Text(metric.label,maxLines:2,overflow:TextOverflow.ellipsis,
                    style:TextStyle(fontSize:wide?12:10,color:colors.onSurfaceVariant)),
                ]);
                return Tooltip(message:'${metric.label}: ${financeMoney(metric.minor)}',child:Container(
                  key:ValueKey(metric.key),
                  padding:EdgeInsets.symmetric(horizontal:wide?14:7,vertical:7),
                  decoration:BoxDecoration(
                    color:Color.alphaBlend(tone.withValues(alpha: dark ? .10 : .055),colors.surface),
                    border:Border.all(color:tone.withValues(alpha: dark ? .8 : .62)),
                    borderRadius:BorderRadius.circular(14)),
                  child:wide?Row(children:[
                    Container(width:38,height:38,decoration:BoxDecoration(
                      color:tone.withValues(alpha:.12),borderRadius:BorderRadius.circular(10)),
                      child:Icon(metric.icon,color:tone,size:21)),
                    const SizedBox(width:12),
                    Expanded(child:details),
                  ]):Column(mainAxisAlignment:MainAxisAlignment.center,
                    crossAxisAlignment:CrossAxisAlignment.start,children:[
                    Icon(metric.icon,color:tone,size:16),const SizedBox(height:4),details,
                  ]),
                ));
              })),
            ],
          ]),
        ]);
      }),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    if(widget.carousel)return _compactFinance(context);
    return Card(
    margin: EdgeInsets.zero,
    child: Padding(
      padding: const EdgeInsets.all(13),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Expanded(child: Text('Finance at a glance',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700))),
            if(!widget.carousel) IconButton(
              key: const Key('finance_dashboard_customize'),
              tooltip: 'Show/hide or rotate finance cards',
              icon: const Icon(Icons.tune_outlined),
              onPressed: _customize),
            if(widget.showRefresh)IconButton(
              tooltip: 'Refresh financial data',
              icon: const Icon(Icons.refresh),
              onPressed: _inFlight == null ? _requestRefresh : null),
          ]),
          Builder(
            builder: (context) {
              final data = _cached;
              if (data == null) {
                if (_syncError != null && _inFlight == null) {
                  return Text(schoolErrorMessage(_syncError!),
                    style: const TextStyle(fontSize: 11));
                }
                return const LinearProgressIndicator();
              }
              final metrics = _metrics(data)
                  .where((metric) => widget.carousel||_shown.contains(metric.key)).toList();
              final displayed = _rotate && metrics.isNotEmpty
                  ? [metrics[_rotationIndex % metrics.length]]
                  : metrics;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_inFlight != null ? 'Syncing · showing saved totals' :
                      _syncError != null ? 'Sync failed · showing last saved totals' :
                      _publishedSummary?_syncLabel:'Last synced: ${MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(_syncedAt!))}',
                    key: const Key('finance_dashboard_sync_status'),
                    style: TextStyle(fontSize: 10, color: Theme.of(context).colorScheme.onSurfaceVariant)),
                  if (_rotate&&!widget.carousel)
                    const Text('Rotating selected cards every 10 seconds',
                      style: TextStyle(fontSize: 11)),
                  const SizedBox(height: 9),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    for (final metric in displayed)
                      SizedBox(width: 160, child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.primaryContainer
                              .withValues(alpha: 0.35),
                          borderRadius: BorderRadius.circular(12)),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(metric.icon, size: 20),
                            const SizedBox(height: 6),
                            Text(financeMoney(metric.minor),
                              style: const TextStyle(
                                fontWeight: FontWeight.w800, fontSize: 17)),
                            Text(metric.label,
                              style: const TextStyle(fontSize: 10)),
                          ],
                        ),
                      )),
                  ]),
                ],
              );
            },
          ),
        ],
      ),
    ),
    );
  }
}
