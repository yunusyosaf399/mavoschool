import '../data/analytics_period.dart';
import '../data/school_tenant_scope.dart';
import '../data/dashboard_live_cache.dart';
import 'analytics_period_selector.dart';
import 'package:flutter/material.dart';
import '../data/syllabus_repository.dart';
import '../data/school_errors.dart';

/// The owner dashboard shares live query snapshots; other screens keep their
/// existing explicit refresh and access-scoped repository.
class SyllabusAnalyticsCard extends StatefulWidget{
  const SyllabusAnalyticsCard({super.key,this.yearId,this.onOpen,this.liveCache,this.refreshRevision=0,this.showRefresh=true,this.tenant});
  final SchoolTenantScope? tenant;
  final DashboardLiveCache? liveCache;
  final int refreshRevision;
  final bool showRefresh;
  final String? yearId;
  final VoidCallback? onOpen;
  @override State<SyllabusAnalyticsCard> createState()=>_SyllabusAnalyticsCardState();
}
class _SyllabusAnalyticsCardState extends State<SyllabusAnalyticsCard>{
  late final repo=SyllabusRepository(dashboardCache:widget.tenant==null?widget.liveCache:null,tenant:widget.tenant);
  @override void didUpdateWidget(covariant SyllabusAnalyticsCard oldWidget){
    super.didUpdateWidget(oldWidget);
    if(oldWidget.refreshRevision!=widget.refreshRevision||oldWidget.yearId!=widget.yearId)_future=_load();
  }
  AnalyticsPeriod _period=AnalyticsPeriod.current(scope:AnalyticsScope.recent);
  late Future<(String,List<SyllabusData>)> _future=_load();
  Future<(String,List<SyllabusData>)> _load(){
    final period=_period;
    return (widget.tenant==null?widget.liveCache:null)?.aggregate('academic','academic',dashboardPeriodKey(period),()=>_loadLive(period),(v)=>{'title':v.$1,'rows':v.$2},(raw)=>((raw['title'] as String)+' · Saved local snapshot',(raw['rows'] as List).map((r)=>Map<String,dynamic>.from(r as Map)).toList()))??_loadLive(period);
  }
  Future<(String,List<SyllabusData>)> _loadLive(AnalyticsPeriod period)async{
    final years=await ((widget.tenant==null?widget.liveCache:null)?.read('academic','years',repo.years)??repo.list(repo.years));
    final active=years.where((y){
      if(widget.yearId!=null&&y.id!=widget.yearId)return false;
      if(period.scope==AnalyticsScope.recent)return widget.yearId!=null||y.data()['status']=='active';
      if(period.scope==AnalyticsScope.all)return true;
      final start=syllabusText(y.data()['start']),end=syllabusText(y.data()['end']);
      return start.compareTo(period.toDay!)<=0&&end.compareTo(period.fromDay!)>=0;
    }).toList();
    final rows=<SyllabusData>[];
    for(final year in active)rows.addAll(await repo.analytics(year.id,period:period.scope==AnalyticsScope.recent?null:period));
    return (period.scope==AnalyticsScope.recent?active.map((y)=>syllabusText(y.data()['title'])).join(', '):period.label,rows);
  }
  double _sum(Iterable<SyllabusData> rows,String key)=>rows.fold<double>(0,(n,d)=>n+(d[key] as num? ?? 0));
  double _ratio(num a,num b)=>b==0?0:(a/b).clamp(0.0,1.0).toDouble();
  String _percent(double v)=>(v*100).round().toString()+'%';
  @override Widget build(BuildContext context)=>Card(child:Padding(padding:const EdgeInsets.all(16),child:FutureBuilder(
    key:ValueKey(_period),future:_future,builder:(context,snapshot){
      final data=snapshot.data;
      return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        Row(children:[
          const Expanded(child:Text('Academic progress',style:TextStyle(fontSize:17,fontWeight:FontWeight.w800))),
          if(widget.showRefresh)IconButton(tooltip:'Refresh academic analytics',onPressed:snapshot.connectionState==ConnectionState.waiting?null:()=>setState(()=>_future=_load()),icon:const Icon(Icons.refresh)),
        ]),
        AnalyticsPeriodSelector(value:_period,recentLabel:'Academic year',onChanged:(v)=>setState((){_period=v;_future=_load();})),
        if(snapshot.connectionState==ConnectionState.waiting&&data==null)const LinearProgressIndicator()
        else if(snapshot.hasError)Text(schoolErrorMessage(snapshot.error!))
        else if(data==null||data.$1.isEmpty)const Text('No active academic year. Open Syllabus & Planning to create or activate a year.')
        else...[
          Text(data.$1),
          const SizedBox(height:12),
          Wrap(spacing:14,runSpacing:10,children:[
            _metric('Completed',_percent(_ratio(_sum(data.$2,'completed'),_sum(data.$2,'total')))),
            _metric('Planned by today',_percent(_ratio(_sum(data.$2,'planned'),_sum(data.$2,'total')))),
            _metric('Periods overdue',_sum(data.$2,'overdue').toStringAsFixed(1)),
            _metric('Published subjects',data.$2.where((d)=>d['published']==true).length.toString()),
            _metric('Draft subjects',data.$2.where((d)=>d['published']!=true).length.toString()),
          ]),
          const SizedBox(height:12),
          LinearProgressIndicator(value:_ratio(_sum(data.$2,'completed'),_sum(data.$2,'total'))),
          const SizedBox(height:16),
          const Text('Class-wise completion',style:TextStyle(fontWeight:FontWeight.bold)),
          if(data.$2.isEmpty)const Text('No curriculum plans yet.'),
          for(final name in data.$2.map((d)=>syllabusText(d['class'])).toSet().toList()..sort())
            _classRow(name,data.$2.where((d)=>d['class']==name)),
          const SizedBox(height:8),
          const Text('Current completion of topics scheduled in the selected period, not a historical snapshot. Unscheduled topics are included in the academic-year and all-time views.',style:TextStyle(fontSize:11)),
        ],
        if(widget.onOpen!=null)TextButton(onPressed:widget.onOpen,child:const Text('Open syllabus & planning')),
      ]);
    })));
  Widget _metric(String label,String value)=>ConstrainedBox(constraints:const BoxConstraints(minWidth:110),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text(value,style:const TextStyle(fontSize:20,fontWeight:FontWeight.bold)),Text(label,style:const TextStyle(fontSize:12)),
  ]));
  Widget _classRow(String name,Iterable<SyllabusData> rows){
    final total=_sum(rows,'total'),done=_sum(rows,'completed');
    final progress=_ratio(done,total);
    return Padding(padding:const EdgeInsets.only(top:9),child:Column(children:[
      Row(children:[Expanded(child:Text(name)),Text(total==0?'Not published':_percent(progress))]),
      const SizedBox(height:4),LinearProgressIndicator(value:progress),
    ]));
  }
}
