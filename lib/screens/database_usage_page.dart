import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import '../data/database_usage.dart';
import '../data/school_user_service.dart' show schoolOwnerUid;

class DatabaseUsagePage extends StatefulWidget{
  const DatabaseUsagePage({super.key});
  @override State<DatabaseUsagePage> createState()=>_DatabaseUsagePageState();
}
class _DatabaseUsagePageState extends State<DatabaseUsagePage>{
  final _usage=DatabaseUsage.instance;
  bool _month=false;
  @override void initState(){
    super.initState();
    if(FirebaseAuth.instance.currentUser?.uid==schoolOwnerUid){
      _usage.initialize();
    }
  }
  Widget _metric(String name,int value,{int? quota}){
    final ratio=quota==null?0.0:value/quota;
    final scheme=Theme.of(context).colorScheme;
    final color=ratio>=1?scheme.error:ratio>=.8?Colors.orange:scheme.primary;
    return Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(
      crossAxisAlignment:CrossAxisAlignment.start,children:[
      Text(name,style:Theme.of(context).textTheme.bodySmall),
      Text('$value',style:Theme.of(context).textTheme.headlineSmall),
      if(quota!=null)...[
        const SizedBox(height:8),
        LinearProgressIndicator(value:ratio.clamp(0.0,1.0).toDouble(),color:color),
        Text('$quota daily reference · ${(ratio*100).toStringAsFixed(1)}%'),
        if(ratio>=.8)Text(ratio>=1?'Reference reached':'Approaching reference',style:TextStyle(color:color)),
      ],
    ])));
  }
  @override Widget build(BuildContext context)=>Scaffold(
    appBar:AppBar(title:const Text('Database Usage')),
    body:StreamBuilder<User?>(stream:FirebaseAuth.instance.authStateChanges(),builder:(context,auth){
      if(FirebaseAuth.instance.currentUser?.uid!=schoolOwnerUid){
        return const Center(child:Text('Owner access required.'));
      }
      return ListenableBuilder(listenable:_usage,builder:(context,_){
        if(!_usage.loaded)return const Center(child:CircularProgressIndicator());
        final totals=_usage.totals(month:_month);
        int sum(String metric)=>totals.values.fold<int>(0,(n,row)=>n+(row[metric]??0));
        final history=_usage.daily('reads');
        final writeHistory=_usage.daily('writes');
        final maxReads=history.values.fold<int>(1,(a,b)=>a>b?a:b);
        final maxWrites=writeHistory.values.fold<int>(1,(a,b)=>a>b?a:b);
        return Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:860),
          child:RefreshIndicator(onRefresh:()async{await _usage.flush();if(mounted)setState((){});},
            child:ListView(physics:const AlwaysScrollableScrollPhysics(),padding:const EdgeInsets.all(16),children:[
              const Card(child:Padding(padding:EdgeInsets.all(14),child:Text(
                'Partial estimates from this owner account on this device only. Not official Firebase usage or billing. Other devices, Cloudflare, backend jobs, index reads, retries and uninstrumented operations are excluded. A zero count does not prove no usage.'))),
              SegmentedButton<bool>(segments:const [
                ButtonSegment(value:false,label:Text('Today (UTC)')),
                ButtonSegment(value:true,label:Text('This month (UTC)')),
              ],selected:{_month},onSelectionChanged:(v)=>setState(()=>_month=v.first)),
              const SizedBox(height:12),
              LayoutBuilder(builder:(context,constraints){
                final width=(constraints.maxWidth-8)/2;
                return Wrap(spacing:8,runSpacing:8,children:[
                  SizedBox(width:width,child:_metric('Estimated reads',sum('reads'),quota:_month?null:50000)),
                  SizedBox(width:width,child:_metric('Observed writes',sum('writes'),quota:_month?null:20000)),
                  SizedBox(width:width,child:_metric('Observed deletes',sum('deletes'),quota:_month?null:20000)),
                  SizedBox(width:width,child:_metric('Shared cache deliveries',sum('cacheHits'))),
                  SizedBox(width:width,child:_metric('Observed queries',sum('queries'))),
                  SizedBox(width:width,child:_metric('Listener events',sum('listenerEvents'))),
                ]);
              }),
              const SizedBox(height:12),
              const Text('Reference thresholds: 80% and 100%. UTC diagnostic days differ from Firebase quota reset times. Monthly values are observations, not a monthly quota.'),
              const SizedBox(height:16),
              Text('Usage by module',style:Theme.of(context).textTheme.titleLarge),
              for(final module in DatabaseUsage.modules)
                Card(child:ListTile(title:Text(module),subtitle:Text(
                  'Reads: ${totals[module]?['reads']??0} · Writes: ${totals[module]?['writes']??0} · Deletes: ${totals[module]?['deletes']??0} · Cache: ${totals[module]?['cacheHits']??0}'),
                  trailing:Text('${totals[module]?['queries']??0} queries'))),
              const SizedBox(height:16),
              Text('Last 14 days (UTC)',style:Theme.of(context).textTheme.titleLarge),
              const Text('Reads and writes use separate scales. No recorded usage may mean no monitoring data.'),
              for(final day in history.entries)
                Padding(padding:const EdgeInsets.symmetric(vertical:5),child:Column(
                  crossAxisAlignment:CrossAxisAlignment.start,children:[
                  Text('${day.key} · ${day.value} reads · ${writeHistory[day.key]??0} writes'),
                  LinearProgressIndicator(value:day.value/maxReads),
                  const SizedBox(height:3),
                  LinearProgressIndicator(value:(writeHistory[day.key]??0)/maxWrites,color:Theme.of(context).colorScheme.tertiary),
                ])),
              const SizedBox(height:12),
              const Text('Counters are saved locally in batches. Approximately 30 days are retained. Abrupt app termination may lose recent observations.'),
            ]))));
      });
    }));
}
