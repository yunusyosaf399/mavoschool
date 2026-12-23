import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../data/analytics_period.dart';
import '../data/school_tenant_scope.dart';
import '../data/tenant_performance.dart';
import '../data/school_errors.dart';
import 'analytics_period_selector.dart';

class TenantStudentPerformancePage extends StatefulWidget{
 const TenantStudentPerformancePage({super.key,required this.tenant,required this.studentId,required this.name});
 final SchoolTenantScope tenant;
 final String studentId,name;
 @override State<TenantStudentPerformancePage> createState()=>_TenantStudentPerformancePageState();
}
class _TenantStudentPerformancePageState extends State<TenantStudentPerformancePage>{
 late final repo=TenantPerformanceRepository(widget.tenant);
 AnalyticsPeriod period=AnalyticsPeriod.current(scope:AnalyticsScope.year);
 late Future<StudentPerformanceReport> future=repo.student(widget.studentId,period);
 void refresh([AnalyticsPeriod? next])=>setState((){period=next??period;future=repo.student(widget.studentId,period);});
 String pct(double? n)=>n==null?'No recorded data':n.toStringAsFixed(1)+'%';
 @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Academic performance'),actions:[IconButton(onPressed:()=>refresh(),icon:const Icon(Icons.refresh),tooltip:'Refresh')]),
 body:FirebaseAuth.instance.currentUser?.uid!=widget.tenant.uid?const Center(child:Text('School session changed.')):ListView(padding:const EdgeInsets.all(14),children:[
  Text(widget.name,style:Theme.of(context).textTheme.titleLarge),
  AnalyticsPeriodSelector(value:period,onChanged:refresh),
  FutureBuilder<StudentPerformanceReport>(key:ValueKey(period),future:future,builder:(context,snapshot){
   if(snapshot.connectionState==ConnectionState.waiting)return const LinearProgressIndicator();
   if(snapshot.hasError)return Text(schoolErrorMessage(snapshot.error!));
   final r=snapshot.data;if(r==null)return const SizedBox.shrink();
   final subjects=<String,List<StudentPaperResult>>{};
   for(final p in r.papers){subjects.putIfAbsent(p.subject,()=>[]).add(p);}
   return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    Card(child:ListTile(title:const Text('Raw released marks percentage'),subtitle:Text('${r.papers.length} recorded papers · weighted by maximum marks, not the DMC policy'),trailing:Text(pct(r.percentage)))),
    if(SchoolTenantScope.attendanceEnabled)Card(child:ListTile(title:const Text('Recorded attendance rate'),subtitle:Text(r.attendance.entries.map((e)=>'${e.key}: ${e.value}').join(' · ')+'\nPresent and late / recorded marked attendance'),trailing:Text(pct(r.attendanceRate)))),
    const Padding(padding:EdgeInsets.symmetric(vertical:8),child:Text('Subject performance',style:TextStyle(fontWeight:FontWeight.bold))),
    for(final e in subjects.entries)Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
     Row(children:[Expanded(child:Text(e.key)),Text(pct(e.value.fold<double>(0,(n,p)=>n+p.score)/e.value.fold<double>(0,(n,p)=>n+p.maximum)*100))]),
     for(final p in e.value)ListTile(dense:true,title:Text((p.data['sessionTitle']??p.data['title']??'Paper').toString()),subtitle:Text('${p.date} · ${p.data['className']}'),trailing:Text('${p.score.toStringAsFixed(1)} / ${p.maximum.toStringAsFixed(1)}')),
    ]))),
    if(r.papers.isEmpty)const Text('No released marks in this period.'),
    if(SchoolTenantScope.dmcEnabled)...[
     const Padding(padding:EdgeInsets.symmetric(vertical:8),child:Text('Issued DMC history',style:TextStyle(fontWeight:FontWeight.bold))),
     for(final c in r.issuedCards)Card(child:ListTile(title:Text((c['title']??'DMC').toString()),subtitle:Text('${c['className']} · Class position: ${c['classPosition']??"Not available"} · School position: ${c['schoolPosition']??"Not available"}'),trailing:Text('${c['percentage']}% · ${c['grade']}'))),
     if(r.issuedCards.isEmpty)const Text('No issued DMCs in this period.'),
    ],
    const Padding(padding:EdgeInsets.symmetric(vertical:12),child:Text('Attendance and marks cover the selected period, not necessarily the same classes or assessment dates. Missing attendance or marks are not counted as absences or zero.')),
   ]);
  }),
 ]));
}
