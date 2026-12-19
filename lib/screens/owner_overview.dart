import '../data/analytics_period.dart';
import 'dart:math' as math;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../data/finance_models.dart';
import '../data/school_report_batch.dart';
import '../data/dashboard_live_cache.dart';
import '../data/inventory_catalog.dart';
import '../data/school_errors.dart';
import 'owner_analytics.dart';

List<Color> _chartPalette(ColorScheme colors) => [
  colors.primary, colors.secondary, colors.tertiary, colors.primaryContainer,
  colors.secondaryContainer, colors.tertiaryContainer,
];

class OwnerOverview extends StatefulWidget {
  const OwnerOverview({super.key, required this.slideshow,
    required this.examCard,this.refreshRevision=0,this.period,this.reportBatch,this.sectionRevisions=const {}});
  final SchoolReportBatch? reportBatch;
  final Map<String,int> sectionRevisions;
  final AnalyticsPeriod? period;
  final int refreshRevision;
  final bool slideshow;
  final Widget examCard;

  @override
  State<OwnerOverview> createState() => _OwnerOverviewState();
}

class _OwnerOverviewState extends State<OwnerOverview> {
  final _db = FirebaseFirestore.instance;
  ColorScheme get _colors => Theme.of(context).colorScheme;
  late final _batch=widget.reportBatch??SchoolReportBatch();
  @override void dispose(){if(widget.reportBatch==null)_batch.dispose();super.dispose();}
  AnalyticsPeriod get _period=>widget.period??AnalyticsPeriod.current();
  late var _fees = _loadFees();
  late var _sales = _loadSales();
  late var _attendance = _loadAttendance();

  @override
  void initState() {
    super.initState();
    _observeLoads();
  }
  void _observeLoads(){
    for (final f in [_fees, _sales, _attendance]) {
      f.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    }
  }

  @override
  void didUpdateWidget(covariant OwnerOverview oldWidget){
    super.didUpdateWidget(oldWidget);
    final all=oldWidget.period!=widget.period||(_batch.liveCache==null&&oldWidget.refreshRevision!=widget.refreshRevision);
    bool changed(String s)=>all||oldWidget.sectionRevisions[s]!=widget.sectionRevisions[s];
    if(widget.reportBatch==null&&oldWidget.refreshRevision!=widget.refreshRevision)_batch.invalidate();
    if(changed('finance'))_fees=_loadFees();
    if(changed('inventory'))_sales=_loadSales();
    if(changed('attendance'))_attendance=_loadAttendance();
    if(all||changed('finance')||changed('inventory')||changed('attendance'))_observeLoads();
  }

  Future<FinanceReportSummary> _loadFees()=>_batch.finance(_period);
  Future<Map<String,Map<String,int>>> _loadSales(){
    final period=_period;
    return _batch.liveCache?.aggregate('inventory','inventory-categories',dashboardPeriodKey(period),()=>_loadSalesLive(period),(v)=>{'groups':v},(raw)=>{for(final e in (raw['groups'] as Map).entries)e.key as String:Map<String,int>.from(e.value as Map)})??_loadSalesLive(period);
  }
  Future<Map<String,Map<String,int>>> _loadSalesLive(AnalyticsPeriod period)async{
    final results=await Future.wait([
      _batch.liveCache?.read('inventory','items',_db.collection('inventory_items'))??analyticsDocuments(_db.collection('inventory_items')),
      _batch.liveCache?.read('inventory','sales',period.constrainTimestamp(_db.collection('inventory_sales'),'soldAt'))??analyticsDocuments(period.constrainTimestamp(_db.collection('inventory_sales'),'soldAt')),
    ]);
    final catalog={for(final d in results[0])d.id:d.data()},groups=<String,Map<String,int>>{};
    for(final d in results[1]){
      final data=d.data(),dept=data['department'];
      if(dept is! String)continue;
      final category=inventoryCategoryLabel(dept,(data['category']??catalog[data['itemId']]?['category']??'other').toString());
      final amount=(data['totalMinor'] as num?)?.toInt()??0;
      if(amount<=0)continue;
      groups.putIfAbsent(dept,()=>{}).update(category,(v)=>v+amount,ifAbsent:()=>amount);
    }
    return groups;
  }
  Future<AttendanceReportSummary> _loadAttendance()=>_batch.attendance(_period);

  Widget _loaded<T>(Future<T> future, Widget Function(T) builder, {String title = 'Analytics'}) =>
    FutureBuilder<T>(key:ValueKey(_period),future: future, builder: (context, snapshot) {
      if (snapshot.hasError) return Card(child: ListTile(title: Text(title),
        subtitle: Text(schoolErrorMessage(snapshot.error!))));
      if (!snapshot.hasData) return const DashboardSkeleton();
      return builder(snapshot.data as T);
    });

  Widget _panel(String title, String subtitle, IconData icon, Widget body, {Widget? filter}) =>
    Card(margin: EdgeInsets.zero, child: Padding(padding: const EdgeInsets.all(10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Container(padding: const EdgeInsets.all(8), decoration: BoxDecoration(color:_colors.primaryContainer,
            borderRadius: BorderRadius.circular(10)), child: Icon(icon,color:_colors.onPrimaryContainer,size:23)),
          const SizedBox(width:9),
          Expanded(child: Text(title, maxLines:2,overflow:TextOverflow.ellipsis,style: const TextStyle(fontSize:15,fontWeight:FontWeight.w800))),
        ]),
        const SizedBox(height:5),
        Text(subtitle,maxLines:2,overflow:TextOverflow.ellipsis,style:TextStyle(fontSize:11,color:Theme.of(context).colorScheme.onSurfaceVariant)),
        if(filter != null) Align(alignment:Alignment.centerRight,child:filter),
        const SizedBox(height:8),
        body,
      ])));

  Widget _feeChart() => _loaded(_fees, (data) {
    final grouped=<String,BillingTotals>{};
    for(final entry in data.feesByMonth.entries){
      final label=_period.scope==AnalyticsScope.all&&entry.key.length>=4?entry.key.substring(0,4):entry.key;
      if(label.isEmpty)continue;
      grouped[label]=(grouped[label]??const BillingTotals())+entry.value;
    }
    final labels=grouped.keys.toList()..sort();
    final paid=[for(final label in labels)grouped[label]!.paid/100];
    final due=[for(final label in labels)grouped[label]!.outstanding/100];
    return _panel('Fees analytics',_period.label+' · Paid vs outstanding by bill period',Icons.payments_outlined,
      Column(children:[
        _AnimatedPlot(painter:(t)=>_TrendPainter(labels.map((m)=>m.length==7?m.substring(5):m).toList(),
          paid,due,progress:t,colors:_colors)),
        const SizedBox(height:8),
        Text(data.sourceLabel,style:const TextStyle(fontSize:10)),
        Wrap(spacing:12,runSpacing:4,children:[
          _Legend('Paid',_colors.primary),_Legend('Outstanding',_colors.tertiary),
        ]),
      ]));
  }, title:'Fees analytics');

  Widget _salesChart(String dept) => _loaded(_sales, (data) {
    final groups=data[dept]??{};
    final sorted=groups.entries.toList()..sort((a,b)=>b.value.compareTo(a.value));
    final entries=sorted.take(3).toList();
    if(sorted.length>3) entries.add(MapEntry('Remaining categories',sorted.skip(3).fold<int>(0,(s,e)=>s+e.value)));
    final total=entries.fold<int>(0,(s,e)=>s+e.value);
    return _panel(dept=='canteen'?'Canteen sales':'Stationery analytics',
      _period.label+' · Sales by product category',dept=='canteen'?Icons.restaurant:Icons.edit_outlined,
      LayoutBuilder(builder:(context,c){
        final ring = SizedBox(height:106,child:Stack(alignment:Alignment.center,children:[
          _AnimatedPlot(height:106,painter:(t)=>_RingPainter(entries.map((e)=>e.value.toDouble()).toList(),t,_colors)),
          SizedBox(width:100,child:Column(mainAxisSize:MainAxisSize.min,children:[
            FittedBox(fit:BoxFit.scaleDown,child:Text(financeMoney(total),style:const TextStyle(fontWeight:FontWeight.w800,fontSize:16))),
            Text('Total sales',style:TextStyle(fontSize:11,color:Theme.of(context).colorScheme.onSurfaceVariant)),
          ])),
        ]));
        final legend = Column(mainAxisSize:MainAxisSize.min,children:[
          if(entries.isEmpty)Text('No sales in this period',style:TextStyle(color:Theme.of(context).colorScheme.onSurfaceVariant)),
          for(var i=0;i<entries.length;i++) Padding(padding:const EdgeInsets.only(top:5),
            child:Row(children:[Expanded(child:_Legend(entries[i].key,_chartPalette(_colors)[i])),
              Text('${(entries[i].value*100/total).toStringAsFixed(0)}%',style:const TextStyle(fontSize:11,fontWeight:FontWeight.w700))])),
        ]);
        return ConstrainedBox(constraints:const BoxConstraints(minHeight:106),child:c.maxWidth>=285
          ? Row(children:[SizedBox(width:c.maxWidth*.49,child:ring),const SizedBox(width:8),Expanded(child:legend)])
          : Column(children:[ring,legend]));
      }));
  },title:dept=='canteen'?'Canteen sales':'Stationery analytics');

  Widget _attendanceChart() => _loaded(_attendance,(data){
    final values=data.trend.entries.toList()..sort((a,b)=>a.key.compareTo(b.key));
    final selected=values;
    return _panel('Attendance trend',_period.label+' · Present + late / recorded marks',Icons.event_available_outlined,
      Column(children:[
        _AnimatedPlot(painter:(t)=>_TrendPainter(selected.map((e)=>e.key.length>=7?e.key.substring(5):e.key).toList(),
          selected.map((e)=>e.value).toList(),const [],progress:t,line:true,colors:_colors)),
        if(selected.every((e)=>e.value==null))const Text('No attendance recorded in this period.'),
        Text(data.sourceLabel,style:const TextStyle(fontSize:10)),
        Text('Missing registers are gaps, not zero attendance.',style:TextStyle(fontSize:10,color:Theme.of(context).colorScheme.onSurfaceVariant)),
      ]));
  },title:'Attendance trend');

  @override
  Widget build(BuildContext context) => OwnerAnalytics(
    key:const ValueKey('school_detail_analytics'),slideshow:widget.slideshow,
    refreshRevision:widget.refreshRevision,period:_period,reportBatch:_batch,sectionRevisions:widget.sectionRevisions,leadingGroups:[
      [_feeChart(),_salesChart('canteen'),_salesChart('stationery')],
      [_attendanceChart(),widget.examCard],
    ],
  );
}

class _Legend extends StatelessWidget {
  const _Legend(this.text,this.color);
  final String text;
  final Color color;
  @override
  Widget build(BuildContext context)=>Row(mainAxisSize:MainAxisSize.min,children:[
    Icon(Icons.circle,size:10,color:color),const SizedBox(width:5),
    Flexible(child:Text(text,style:const TextStyle(fontSize:11),maxLines:2,overflow:TextOverflow.ellipsis)),
  ]);
}

class _AnimatedPlot extends StatelessWidget {
  const _AnimatedPlot({required this.painter,this.height=130});
  final CustomPainter Function(double) painter;
  final double height;
  @override
  Widget build(BuildContext context)=>TweenAnimationBuilder<double>(
    tween:Tween(begin:0,end:1),duration:MediaQuery.disableAnimationsOf(context)?Duration.zero:const Duration(milliseconds:850),
    curve:Curves.easeOutCubic,builder:(context,t,_)=>SizedBox(height:height,width:double.infinity,
      child:CustomPaint(painter:painter(t))));
}

class _RingPainter extends CustomPainter {
  const _RingPainter(this.values,this.progress,this.colors);
  final ColorScheme colors;
  final List<double> values;
  final double progress;
  @override
  void paint(Canvas canvas,Size size){
    final radius=math.max(0.0,math.min(size.width,size.height)/2-13);
    final rect=Rect.fromCircle(center:size.center(Offset.zero),radius:radius);
    final brush=Paint()..style=PaintingStyle.stroke..strokeWidth=21;
    canvas.drawArc(rect,0,2*math.pi,false,brush..color=colors.surfaceContainerHighest);
    final total=values.fold<double>(0,(s,v)=>s+v);
    if(total<=0)return;
    var angle=-math.pi/2;
    for(var i=0;i<values.length;i++){
      final sweep=2*math.pi*values[i]/total;
      canvas.drawArc(rect,angle,sweep*progress,false,brush..color=_chartPalette(colors)[i%6]);
      angle+=sweep;
    }
  }
  @override bool shouldRepaint(covariant _RingPainter old)=>true;
}

class _TrendPainter extends CustomPainter {
  const _TrendPainter(this.labels,this.first,this.second,{required this.progress,required this.colors,this.line=false});
  final ColorScheme colors;
  final List<String> labels;
  final List<double?> first,second;
  final double progress;
  final bool line;
  void _text(Canvas c,String s,Offset o){
    final p=TextPainter(text:TextSpan(text:s,style:TextStyle(fontSize:9,color:colors.onSurfaceVariant)),
      textDirection:TextDirection.ltr)..layout();p.paint(c,o);
  }
  @override
  void paint(Canvas canvas,Size size){
    final left=42.0, top=8.0, bottom=size.height-22, width=math.max(1.0,size.width-left-8);
    final height=math.max(1.0,bottom-top);
    final max=line?100.0:[...first,...second].whereType<double>().fold<double>(1,(v,x)=>math.max(v,x));
    for(var i=0;i<=4;i++){
      final y=top+height*i/4;
      canvas.drawLine(Offset(left,y),Offset(size.width-4,y),Paint()..color=colors.outlineVariant);
      final value=max*(1-i/4);
      _text(canvas,line?'${value.round()}%':value>=1000?'${(value/1000).toStringAsFixed(1)}k':value.round().toString(),Offset(0,y-5));
    }
    final step=width/math.max(1,labels.length);
    double x(int i)=>left+step*(i+.5);
    double y(double v)=>bottom-height*(v/max)*progress;
    final brush=Paint()..color=colors.primary..strokeWidth=2.4;
    if(line){
      Offset? previous;
      for(var i=0;i<first.length;i++){
        final value=first[i];
        if(value==null){previous=null;continue;}
        final point=Offset(x(i),y(value));
        if(previous!=null)canvas.drawLine(previous,point,brush);
        canvas.drawCircle(point,3,brush);
        previous=point;
      }
    }else{
      for(var i=0;i<first.length;i++){
        final a=first[i]??0,b=second[i]??0,bar=step*.28;
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTRB(x(i)-bar,y(a),x(i),bottom),const Radius.circular(2)),brush..color=colors.primary);
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTRB(x(i)+2,y(b),x(i)+bar+2,bottom),const Radius.circular(2)),brush..color=colors.tertiary);
      }
    }
    for(var i=0;i<labels.length;i++){
      if(labels.length>7&&i%2!=0)continue;
      _text(canvas,labels[i],Offset(x(i)-10,bottom+5));
    }
  }
  @override bool shouldRepaint(covariant _TrendPainter old)=>true;
}
