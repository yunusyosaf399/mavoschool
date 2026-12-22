import 'dart:math' as math;
import 'dart:typed_data';
import '../data/school_tenant_scope.dart';
import '../data/school_print_identity.dart';
import '../data/admission_storage.dart';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../data/staff_attendance_print.dart';
import 'school_print_wizard.dart';
import '../data/analytics_period.dart';
import '../data/staff_attendance_analytics.dart';
import '../data/staff_repository.dart';
import '../data/school_errors.dart';
import 'analytics_period_selector.dart';

class StaffAttendanceAnalyticsPage extends StatefulWidget {
  const StaffAttendanceAnalyticsPage({super.key,this.tenant});
  final SchoolTenantScope? tenant;
  @override State<StaffAttendanceAnalyticsPage> createState()=>_StaffAttendanceAnalyticsPageState();
}
class _StaffAttendanceAnalyticsPageState extends State<StaffAttendanceAnalyticsPage>{
  late final _repo=StaffAttendanceAnalyticsRepository(tenant:widget.tenant);
  final _account=FirebaseAuth.instance.currentUser?.uid;
  bool _printing=false;
  Future<void> _print(StaffAttendanceReport report,{String? staffId})async{
    if(_printing||_account==null||FirebaseAuth.instance.currentUser?.uid!=_account)return;
    final period=_period,role=_role;
    setState(()=>_printing=true);
    try{
      final printable=StaffAttendancePrintReport(report,period,role,staffId:staffId);
      final tenant=widget.tenant;
      RegisteredPrintIdentity? branding;
      Uint8List? logo;
      if(tenant!=null){
        final verified=await SchoolTenantScope.verifyOwner(schoolId:tenant.schoolId);
        if(verified.uid!=tenant.uid)throw StateError('School session changed.');
        branding=RegisteredPrintIdentity.fromData(await verified.registeredIdentity());
        final storage=AdmissionStorage(tenant:verified);
        try{logo=await storage.downloadSchoolLogoIfPresent();}finally{storage.close();}
      }
      if(!mounted||FirebaseAuth.instance.currentUser?.uid!=_account)return;
      final bytes=await StaffAttendancePrint.build(printable,branding:branding,registeredLogo:logo);
      if(!mounted||FirebaseAuth.instance.currentUser?.uid!=_account)return;
      await Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>SchoolPrintWizard(bytes:bytes,
        name:printable.title+' - '+(printable.individual?printable.people.single.name+' - ':'')+printable.period)));
    }catch(e){if(mounted&&FirebaseAuth.instance.currentUser?.uid==_account)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(schoolErrorMessage(e))));}
    finally{if(mounted)setState(()=>_printing=false);}
  }
  AnalyticsPeriod _period=AnalyticsPeriod.current();
  String _role='all',_query='',_sort='name';
  late Future<StaffAttendanceReport> _future=_repo.load(_period,_role);
  void _refresh()=>setState(()=>_future=_repo.load(_period,_role));
  String _pct(double? n)=>n==null?'—':'${(n*100).toStringAsFixed(1)}%';
  String _roleName(String v)=>staffTypes[v]??v;
  Widget _metric(String label,String value,Color color,IconData icon)=>Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Row(children:[Icon(icon,color:color,size:18),const SizedBox(width:6),Expanded(child:Text(label,style:Theme.of(context).textTheme.labelMedium))]),
    const SizedBox(height:8),Text(value,style:Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight:FontWeight.w700,color:color)),
  ])));
  @override Widget build(BuildContext context){
    final c=Theme.of(context).colorScheme;
    final present=Theme.of(context).brightness==Brightness.dark?Colors.green.shade300:Colors.green.shade700;
    final late=Theme.of(context).brightness==Brightness.dark?Colors.orange.shade300:Colors.orange.shade800;
    return Column(children:[
      Padding(padding:const EdgeInsets.fromLTRB(12,6,12,4),child:Row(children:[
        Expanded(child:AnalyticsPeriodSelector(value:_period,onChanged:(p){setState(()=>_period=p);_refresh();})),
        IconButton(tooltip:'Refresh staff analytics',onPressed:_refresh,icon:const Icon(Icons.refresh)),
      ])),
      Padding(padding:const EdgeInsets.symmetric(horizontal:12),child:Row(children:[
        Expanded(child:DropdownButtonFormField<String>(initialValue:_role,isExpanded:true,decoration:const InputDecoration(labelText:'Staff category',isDense:true),
          items:[const DropdownMenuItem(value:'all',child:Text('All staff')),for(final e in staffTypes.entries)DropdownMenuItem(value:e.key,child:Text(e.value))],
          onChanged:(v){if(v!=null&&v!=_role){setState(()=>_role=v);_refresh();}})),
        const SizedBox(width:8),
        Expanded(child:TextField(decoration:const InputDecoration(hintText:'Find staff',prefixIcon:Icon(Icons.search),isDense:true),onChanged:(v)=>setState(()=>_query=v.trim().toLowerCase()))),
      ])),
      Expanded(child:FutureBuilder<StaffAttendanceReport>(future:_future,builder:(context,snapshot){
        if(snapshot.connectionState!=ConnectionState.done)return const Center(child:CircularProgressIndicator());
        if(snapshot.hasError)return Center(child:Padding(padding:const EdgeInsets.all(16),child:Column(mainAxisSize:MainAxisSize.min,children:[
          Text(schoolErrorMessage(snapshot.error!)),TextButton(onPressed:_refresh,child:const Text('Retry')),
        ])));
        final report=snapshot.data!,counts=report.total;
        if(counts.marked==0)return Center(child:Text('No saved staff attendance for ${_period.label}.'));
        final people=report.staff.where((p)=>'${p.name} ${p.staffNo} ${_roleName(p.role)}'.toLowerCase().contains(_query)).toList();
        if(_sort=='absent')people.sort((a,b)=>b.counts.absent.compareTo(a.counts.absent));
        if(_sort=='late')people.sort((a,b)=>b.counts.late.compareTo(a.counts.late));
        if(_sort=='rate')people.sort((a,b)=>(a.counts.rate??0).compareTo(b.counts.rate??0));
        final monthly=_period.scope!=AnalyticsScope.month,trend=report.trend(monthly:monthly);
        return ListView(padding:const EdgeInsets.all(12),children:[
          Row(children:[Expanded(child:Text(_period.label,style:Theme.of(context).textTheme.titleLarge)),
            FilledButton.tonalIcon(onPressed:_printing?null:()=>_print(report),icon:const Icon(Icons.picture_as_pdf_outlined),label:const Text('PDF report'))]),
          if(_printing)const LinearProgressIndicator(),
          const Text('PDF report includes all staff in the selected category and period. Use the individual PDF icon for one staff member.',style:TextStyle(fontSize:11)),
          Text('${report.staff.length} staff with records · ${report.days.length} recorded dates · ${counts.marked} marked staff-days'),
          const SizedBox(height:8),
          LayoutBuilder(builder:(context,box){
            final columns=box.maxWidth>=650?3:box.maxWidth>=300?2:1;
            final width=box.maxWidth/columns;
            return Wrap(children:[for(final metric in [
            _metric('Attendance rate',_pct(counts.rate),c.primary,Icons.insights),
            _metric('Present','${counts.present}',present,Icons.check_circle_outline),
            _metric('Absent','${counts.absent}',c.error,Icons.person_off_outlined),
            _metric('Late','${counts.late}',late,Icons.schedule),
            _metric('Leave','${counts.leave}',c.tertiary,Icons.event_available_outlined),
            _metric('Marked staff-days','${counts.marked}',c.secondary,Icons.fact_check_outlined),
            ])SizedBox(width:width,child:metric)]);
          }),
          const SizedBox(height:8),
          Card(child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Text('Attendance trend',style:Theme.of(context).textTheme.titleMedium),
            Text(monthly?'Monthly rate':'Daily rate'),
            const SizedBox(height:12),
            SizedBox(height:166,child:SingleChildScrollView(scrollDirection:Axis.horizontal,child:SizedBox(
              width:math.max(280.0,trend.length*64.0),
              child:Row(crossAxisAlignment:CrossAxisAlignment.end,children:[
                for(final e in trend.entries)Expanded(child:Column(mainAxisAlignment:MainAxisAlignment.end,children:[
                  Text(_pct(e.value.rate),style:const TextStyle(fontSize:10)),const SizedBox(height:4),
                  Tooltip(message:'${e.key}: ${e.value.present} present, ${e.value.late} late, ${e.value.absent} absent, ${e.value.leave} leave',
                    child:Container(width:26,height:math.max(3.0,110*(e.value.rate??0)),decoration:BoxDecoration(color:c.primary,borderRadius:const BorderRadius.vertical(top:Radius.circular(5))))),
                  const SizedBox(height:6),Text(monthly?e.key:e.key.substring(8),style:const TextStyle(fontSize:10)),
                ])),
              ]),
            ))),
            const SizedBox(height:8),
            const Text('Rate = (present + late) / all marked staff-days, including leave. Unmarked days and missing records are excluded.'),
          ]))),
          const SizedBox(height:8),
          Row(children:[Expanded(child:Text('Individual staff summary',style:Theme.of(context).textTheme.titleMedium)),
            DropdownButton<String>(value:_sort,items:const [
              DropdownMenuItem(value:'name',child:Text('Name')),
              DropdownMenuItem(value:'absent',child:Text('Most absent')),
              DropdownMenuItem(value:'late',child:Text('Most late')),
              DropdownMenuItem(value:'rate',child:Text('Lowest rate')),
            ],onChanged:(v){if(v!=null)setState(()=>_sort=v);})]),
          if(people.isEmpty)const Text('No staff match your search.'),
          for(final p in people)Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Row(children:[Expanded(child:Text(p.name,style:Theme.of(context).textTheme.titleSmall)),Text(_pct(p.counts.rate),style:TextStyle(color:c.primary,fontWeight:FontWeight.w700)),
              IconButton(tooltip:'Print individual attendance report',onPressed:_printing?null:()=>_print(report,staffId:p.id),icon:const Icon(Icons.picture_as_pdf_outlined,size:20))]),
            Text('${p.staffNo} · ${_roleName(p.role)}',style:Theme.of(context).textTheme.bodySmall),
            const SizedBox(height:8),
            Row(children:[for(final v in [(p.counts.present,present),(p.counts.late,late),(p.counts.absent,c.error),(p.counts.leave,c.tertiary)])if(v.$1>0)Expanded(flex:v.$1,child:Container(height:7,color:v.$2))]),
            const SizedBox(height:8),
            Wrap(spacing:12,runSpacing:4,children:[
              Text('Present ${p.counts.present}'),Text('Late ${p.counts.late}'),Text('Absent ${p.counts.absent}'),Text('Leave ${p.counts.leave}'),
            ]),
          ]))),
          const SizedBox(height:24),
        ]);
      })),
    ]);
  }
}
