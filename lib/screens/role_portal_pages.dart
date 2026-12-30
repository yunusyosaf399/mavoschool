import 'package:flutter/services.dart';
import 'tenant_finance_session.dart';
import '../data/school_tenant_scope.dart';
import '../data/tenant_finance_member.dart';
import '../data/tenant_teacher_profile.dart';
import '../data/tenant_teacher_analytics.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'global_search_page.dart';
import '../data/analytics_period.dart';
import 'analytics_period_selector.dart';
export 'school_messages_page.dart';
import 'school_messages_page.dart';
import 'message_notifications.dart';
import 'student_avatar.dart';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:pdfrx/pdfrx.dart';
import '../data/admission_storage.dart';
import '../data/school_user_service.dart';
import '../data/school_portal_client.dart';
import '../data/teacher_portal_repository.dart';
import '../data/parent_portal_repository.dart';
import '../data/school_download_history.dart';
import '../data/school_downloads.dart';
import '../data/school_errors.dart';
import 'school_settings_page.dart';
import 'school_cached_module.dart';
import 'school_automation_page.dart';
import 'school_leave_page.dart';
import 'syllabus_page.dart';
import 'personal_timetable_page.dart';
import 'homework_submissions_page.dart';
import 'fee_concession_page.dart';

String _value(dynamic value)=>value==null||value.toString().trim().isEmpty?'—':value.toString();
String _money(dynamic minor)=>minor is num?'PKR ${(minor/100).toStringAsFixed(2)}':'—';
String _clock(dynamic value)=>value is int?'${(value~/60).toString().padLeft(2,'0')}:${(value%60).toString().padLeft(2,'0')}':'—';
num _amount(dynamic value)=>value is num?value:0;
Widget _entry(String name,dynamic value)=>ListTile(dense:true,title:Text(name),subtitle:Text(_value(value)));
Widget _notice(String text)=>Card(child:Padding(padding:const EdgeInsets.all(16),child:Text(text)));
Widget _heading(BuildContext context,String title)=>Padding(padding:const EdgeInsets.fromLTRB(4,14,4,6),
  child:Text(title,style:Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight:FontWeight.w700)));

class _PortalLoad extends StatefulWidget{
  const _PortalLoad({super.key,required this.load,this.refresh,required this.content});
  final Future<Map<String,dynamic>> Function() load;
  final Future<Map<String,dynamic>> Function()? refresh;
  final List<Widget> Function(BuildContext,Map<String,dynamic>) content;
  @override
  State<_PortalLoad> createState()=>_PortalLoadState();
}
class _PortalLoadState extends State<_PortalLoad>{
  late Future<Map<String,dynamic>> _future=widget.load();
  @override
  Widget build(BuildContext context)=>FutureBuilder<Map<String,dynamic>>(future:_future,builder:(context,snapshot){
    if(snapshot.connectionState==ConnectionState.waiting)return const Center(child:CircularProgressIndicator());
    final data=snapshot.data;
    return RefreshIndicator(onRefresh:()async{setState(()=>_future=(widget.refresh??widget.load)());try{await _future;}catch(_){}},
      child:ListView(physics:const AlwaysScrollableScrollPhysics(),padding:const EdgeInsets.all(16),children:[
        if(snapshot.hasError)...[
          _notice(schoolErrorMessage(snapshot.error!)),
          TextButton(onPressed:()=>setState(()=>_future=(widget.refresh??widget.load)()),child:const Text('Retry')),
        ]else if(data!=null)...[
          if(data['cachedOverviewAt'] is int)_notice('Saved records · '+DateTime.fromMillisecondsSinceEpoch(data['cachedOverviewAt'] as int).toLocal().toString().substring(0,16)+' · Pull down to refresh from the server.'),
          if(data['truncated']==true)_notice('Showing a limited set of records. Totals may not cover the complete history.'),
          ...widget.content(context,data),
        ],
      ]));
  });
}
typedef ParentModule=(String,String,String,IconData);
const _parentModules=<ParentModule>[
  ('profile','Profile','parent_profile',Icons.person_outline),
  ('fees','Fees and dues','parent_fees',Icons.receipt_long_outlined),
  ('attendance','Attendance','parent_attendance',Icons.fact_check_outlined),
  ('leave','Leave requests','parent_attendance',Icons.event_available_outlined),
  ('exams','Examinations and results','parent_exams',Icons.school_outlined),
  ('tests','Class and monthly tests','parent_exams',Icons.quiz_outlined),
  ('assignments','Assignments','parent_exams',Icons.assignment_outlined),
  ('homework','Homework','parent_exams',Icons.menu_book_outlined),
  ('documents','Documents','parent_documents',Icons.folder_outlined),
  ('timetable','Class timetable','parent_syllabus',Icons.view_week_outlined),
  ('syllabus','Syllabus & Planning','parent_syllabus',Icons.menu_book_outlined),
];
List<ParentModule> parentModulesFor(Map<String,bool> permissions)=>_parentModules.where((m)=>schoolPermission(permissions,m.$3)).toList();

class ParentPortalPage extends StatefulWidget {
  const ParentPortalPage({super.key,required this.displayName,required this.permissions,this.childrenLoader,this.sectionLoader,this.moduleBuilder,this.testMode=false});
  final String displayName;
  final Map<String,bool> permissions;
  final Future<Map<String,dynamic>> Function()? childrenLoader;
  final Future<Map<String,dynamic>> Function(String,String)? sectionLoader;
  final Widget Function(String,String)? moduleBuilder;
  final bool testMode;
  @override State<ParentPortalPage> createState()=>_ParentPortalPageState();
}
class _ParentPortalPageState extends State<ParentPortalPage>{
  late Future<Map<String,dynamic>> _children=_load();
  bool _forceOverview=false;
  Future<Map<String,dynamic>> _load({bool force=false})=>(widget.childrenLoader?.call()??
    SchoolDownloads.instance.portalOverview('parent','children',()=>ParentPortalRepository().children(),
      freshness:const Duration(minutes:15),force:force)).timeout(const Duration(seconds:30));
  void _reload()=>setState((){_forceOverview=true;_children=_load(force:true);});
  @override Widget build(BuildContext context)=>FutureBuilder<Map<String,dynamic>>(future:_children,builder:(context,s){
    if(s.connectionState!=ConnectionState.done||s.hasError)return Scaffold(appBar:AppBar(title:const Text('Parent portal'),actions:[
      if(!widget.testMode)SchoolNoticeBell(onPressed:()=>Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>const SchoolAutomationNoticesPage()))),
      if(!widget.testMode)const SchoolSettingsButton(),
      if(!widget.testMode)IconButton(tooltip:'Sign out',onPressed:()=>signOutSchool(),icon:const Icon(Icons.logout)),
    ]),body:Center(child:s.hasError?Column(mainAxisSize:MainAxisSize.min,children:[
      Text(schoolErrorMessage(s.error!)),TextButton(onPressed:_reload,child:const Text('Retry')),
    ]):const CircularProgressIndicator()));
    return _ParentWorkspace(config:widget,children:portalRows(s.data?['rows']),onRefresh:_reload,forceOverview:_forceOverview);
  });
}
class _ParentWorkspace extends StatefulWidget{
  const _ParentWorkspace({required this.config,required this.children,required this.onRefresh,required this.forceOverview});
  final ParentPortalPage config;
  final List<Map<String,dynamic>> children;
  final VoidCallback onRefresh;
  final bool forceOverview;
  @override State<_ParentWorkspace> createState()=>_ParentWorkspaceState();
}
class _ParentWorkspaceState extends State<_ParentWorkspace>{
  final _navigator=GlobalKey<NavigatorState>();
  final _scaffold=GlobalKey<ScaffoldState>();
  final _childIndex=ValueNotifier<int>(0);
  bool _expanded=true,_searchOpen=false;
  String _selected='dashboard';
  int _revision=0;
  bool get _messages=>schoolPermission(widget.config.permissions,'messages');
  List<ParentModule> get _modules=>parentModulesFor(widget.config.permissions);
  Map<String,dynamic>? get _child=>widget.children.isEmpty?null:widget.children[_childIndex.value];
  @override void initState(){super.initState();HardwareKeyboard.instance.addHandler(_keyboard);}
  @override void dispose(){HardwareKeyboard.instance.removeHandler(_keyboard);_childIndex.dispose();super.dispose();}
  bool _keyboard(KeyEvent e){
    if(e is KeyDownEvent&&e.logicalKey==LogicalKeyboardKey.keyF&&HardwareKeyboard.instance.isControlPressed&&
      !HardwareKeyboard.instance.isShiftPressed&&!HardwareKeyboard.instance.isAltPressed&&ModalRoute.of(context)?.isCurrent!=false){
      _search();return true;
    }
    return false;
  }
  void _home(){++_revision;_navigator.currentState?.popUntil((r)=>r.isFirst);if(mounted)setState(()=>_selected='dashboard');}
  void _choose(int? i){if(i==null||i<0||i>=widget.children.length)return;_home();_childIndex.value=i;setState((){});}
  Future<void> _show(String id,{bool currentOnly=false})async{
    final child=_child,nav=_navigator.currentState;
    final modules=_modules.where((m)=>m.$1==id);
    if(!mounted||nav==null||(id!='notices'&&!(_messages&&id=='messages')&&(child==null||modules.isEmpty)))return;
    final revision=++_revision,childId=child?['id']?.toString()??'',title=id=='notices'?'School notifications':modules.isEmpty?'Messages':modules.first.$2;
    setState(()=>_selected=id);
    final route=PageRouteBuilder<void>(transitionDuration:Duration.zero,reverseTransitionDuration:Duration.zero,
      pageBuilder:(_,__,___)=>HeroMode(enabled:false,child:widget.config.moduleBuilder?.call(childId,id)??switch(id){
        'messages'=>const SchoolMessagesPage(),
        'notices'=>SchoolAutomationNoticesPage(onOpenSection:(section)=>_show(section),availableSections:_child==null?const <String>{}:_modules.map((m)=>m.$1).toSet()),
        'leave'=>SchoolLeavePage(studentId:childId,studentName:_value(child?['name'])),
        'timetable'=>PersonalTimetablePage(role:'parent',studentId:childId),
        'syllabus'=>SyllabusPage(role:'parent',studentId:childId),
        'fees'||'attendance'=>SchoolCachedModule(title:title,categories:[(id=='fees'?'Fee bills · ':'Attendance · ')+childId],enabled:!widget.config.testMode,
          liveBuilder:(_)=>_ParentSection(childId:childId,section:id,title:title,currentOnly:currentOnly)),
        _=>_ParentSection(childId:childId,section:id,title:title,currentOnly:currentOnly),
      }));
    await nav.pushAndRemoveUntil<void>(route,(r)=>r.isFirst);
    await route.completed;
    if(mounted&&revision==_revision)setState(()=>_selected='dashboard');
  }
  Future<void> _search()async{
    final nav=_navigator.currentState;
    if(nav==null||_searchOpen||!mounted)return;
    _searchOpen=true;
    final targets=<SchoolNavigationTarget>[
      SchoolNavigationTarget('parent.dashboard','Dashboard','Dashboard','Screens',_home,icon:Icons.dashboard_outlined),
      for(var i=0;i<widget.children.length;i++)SchoolNavigationTarget('parent.child.'+i.toString(),_value(widget.children[i]['name']),'Linked children','Screens',
        (() {final index=i;return ()=>_choose(index);})(),detail:_value(widget.children[i]['className']),icon:Icons.school_outlined),
      if(_child!=null)for(final m in _modules)SchoolNavigationTarget('parent.'+m.$1,m.$2,'Selected child','Screens',()=>_show(m.$1),icon:m.$4),
      SchoolNavigationTarget('parent.notices','School notifications','School updates','Screens',()=>_show('notices'),icon:Icons.notifications_outlined),
      if(_messages)SchoolNavigationTarget('parent.messages','Messages','School office','Screens',()=>_show('messages'),icon:Icons.forum_outlined),
    ];
    final route=MaterialPageRoute<void>(builder:(_)=>GlobalSearchPage(targets:targets,recordRole:'parent',
      statusMessage:'Search linked children and permitted sections. No school-wide records are searched.'));
    try{await nav.push<void>(route);await route.completed;}finally{_searchOpen=false;}
  }
  Widget _menu(bool expanded,{bool drawer=false}){
    final c=Theme.of(context).colorScheme;
    void select(String id){if(drawer)_scaffold.currentState?.closeDrawer();if(id=='dashboard'){_home();}else{_show(id);}}
    Widget item(String id,String title,IconData icon,{bool enabled=true})=>Padding(padding:const EdgeInsets.symmetric(horizontal:6,vertical:2),
      child:Tooltip(message:title,child:InkWell(borderRadius:BorderRadius.circular(10),onTap:enabled?()=>select(id):null,
        child:Container(height:46,padding:const EdgeInsets.symmetric(horizontal:12),decoration:BoxDecoration(
          borderRadius:BorderRadius.circular(10),color:_selected==id?c.primaryContainer:Colors.transparent),
          child:Row(children:[Icon(icon,color:enabled?c.onSurfaceVariant:c.outline,size:22),
            if(expanded)...[const SizedBox(width:12),Expanded(child:Text(title,maxLines:1,overflow:TextOverflow.ellipsis,
              style:TextStyle(color:enabled?null:c.outline,fontWeight:_selected==id?FontWeight.bold:FontWeight.normal)))]])))));
    return Material(color:c.surface,child:Column(children:[
      Padding(padding:const EdgeInsets.all(8),child:Row(children:[
        if(expanded)const Expanded(child:Text('Suffah High School',style:TextStyle(fontWeight:FontWeight.w800))),
        IconButton(tooltip:drawer?'Close menu':expanded?'Collapse menu':'Expand menu',
          icon:Icon(drawer?Icons.close:expanded?Icons.keyboard_double_arrow_left:Icons.keyboard_double_arrow_right),
          onPressed:drawer?()=>_scaffold.currentState?.closeDrawer():()=>setState(()=>_expanded=!_expanded)),
      ])),
      Padding(padding:const EdgeInsets.symmetric(horizontal:8),child:expanded?
        OutlinedButton.icon(onPressed:(){if(drawer)_scaffold.currentState?.closeDrawer();_search();},
          icon:const Icon(Icons.search),label:const Text('Search… Ctrl+F')):
        IconButton(tooltip:'Global search',onPressed:_search,icon:const Icon(Icons.search))),
      const SizedBox(height:8),
      Expanded(child:ListView(padding:EdgeInsets.zero,children:[
        item('dashboard','Dashboard',Icons.dashboard_outlined),
        item('notices','School notifications',Icons.notifications_outlined),
        for(final m in _modules)item(m.$1,m.$2,m.$4,enabled:_child!=null),
        if(_messages)item('messages','Messages',Icons.forum_outlined),
      ])),
      const Divider(),
      if(!widget.config.testMode)expanded?TextButton.icon(onPressed:()=>signOutSchool(),icon:const Icon(Icons.logout),label:const Text('Logout')):
        IconButton(tooltip:'Logout',onPressed:()=>signOutSchool(),icon:const Icon(Icons.logout)),
    ]));
  }
  Widget _dashboard()=>ValueListenableBuilder<int>(valueListenable:_childIndex,builder:(context,index,_)=>_ParentOverview(
    key:ValueKey(index),displayName:widget.config.displayName,child:_child,modules:_modules,load:widget.config.sectionLoader,
    onOpen:(id)=>_show(id),current:(id)=>_show(id,currentOnly:true),testMode:widget.config.testMode,force:widget.forceOverview));
  @override Widget build(BuildContext context){
    final desktop=MediaQuery.sizeOf(context).width>=900;
    final toolbar=desktop||_selected=='dashboard';
    return SafeArea(top:!toolbar,bottom:false,left:false,right:false,child:Scaffold(key:_scaffold,
      appBar:PreferredSize(preferredSize:Size.fromHeight(toolbar?kToolbarHeight:0),child:Offstage(offstage:!toolbar,child:AppBar(
        title:Text(desktop?'Suffah High School · Parent':'Parent',maxLines:1,overflow:TextOverflow.ellipsis),actions:[
          IconButton(tooltip:'Global search (Ctrl+F)',onPressed:_search,icon:const Icon(Icons.search)),
          if(!widget.config.testMode)SchoolNoticeBell(onPressed:()=>_show('notices')),
          if(!widget.config.testMode)MessageNotificationBell(key:ValueKey(_messages),messagesEnabled:_messages,messageIcon:Icons.mark_chat_unread_outlined,onOpenChat:(_)=>_show('messages')),
          if(!widget.config.testMode)const SchoolSettingsButton(),
          IconButton(tooltip:'Refresh overview',onPressed:widget.onRefresh,icon:const Icon(Icons.refresh)),
        ]))),
      drawer:desktop?null:Drawer(child:SafeArea(child:_menu(true,drawer:true))),
      body:SafeArea(child:Row(children:[
        if(desktop)AnimatedContainer(key:const Key('parent_sidebar'),duration:const Duration(milliseconds:180),
          width:_expanded?235:72,child:ClipRect(child:LayoutBuilder(builder:(context,c)=>_menu(c.maxWidth>=200)))),
        if(desktop)const VerticalDivider(width:1),
        Expanded(child:Column(children:[
          if(toolbar&&widget.children.isNotEmpty)Padding(padding:const EdgeInsets.fromLTRB(16,6,16,4),
            child:DropdownButtonFormField<int>(key:ValueKey(_childIndex.value),initialValue:_childIndex.value,isExpanded:true,
              decoration:const InputDecoration(labelText:'Selected child',border:OutlineInputBorder()),
              items:[for(var i=0;i<widget.children.length;i++)DropdownMenuItem(value:i,child:Text(
                _value(widget.children[i]['name'])+' · '+_value(widget.children[i]['className']),overflow:TextOverflow.ellipsis))],
              onChanged:_choose)),
          Expanded(child:NavigatorPopHandler<void>(onPopWithResult:(_)=>_navigator.currentState?.maybePop(),
            child:Navigator(key:_navigator,onGenerateRoute:(_)=>MaterialPageRoute<void>(builder:(_)=>_dashboard())))),
        ])),
      ]))));
  }
}
/// Summaries use only the selected child's authorized records and never treat
/// missing results as zero scores.
Map<String,num?> parentOverviewMetrics(String section,List<Map<String,dynamic>> rows,AnalyticsPeriod period){
  if(section=='fees'){
    final chosen=rows.where((r)=>period.includesMonth((r['month']??'').toString()));
    return {'billed':chosen.fold<num>(0,(sum,r)=>sum+_amount(r['amountMinor'])),
      'paid':chosen.fold<num>(0,(sum,r)=>sum+_amount(r['paidMinor'])),
      'due':rows.fold<num>(0,(sum,r)=>sum+(_amount(r['amountMinor'])-_amount(r['paidMinor'])).clamp(0,double.infinity))};
  }
  if(section=='attendance'){
    final chosen=rows.where((r)=>period.includesDate((r['date']??'').toString()));
    final present=chosen.where((r)=>['present','late'].contains(r['status'])).length;
    final absent=chosen.where((r)=>r['status']=='absent').length;
    final leave=chosen.where((r)=>r['status']=='leave').length;
    final days=present+absent+leave;
    return {'present':present,'absent':absent,'leave':leave,'rate':days==0?null:present*100/days};
  }
  final released=rows.where((r)=>period.includesDate((r['examDate']??'').toString())&&
    r['resultStatus']=='released'&&r['score'] is num&&r['maxMarks'] is num&&_amount(r['maxMarks'])>0);
  final total=released.fold<num>(0,(sum,r)=>sum+_amount(r['maxMarks']));
  final scored=released.fold<num>(0,(sum,r)=>sum+_amount(r['score']));
  return {'released':released.length,'average':total==0?null:100*scored/total};
}
class _ParentOverview extends StatefulWidget{
  const _ParentOverview({super.key,required this.displayName,required this.child,required this.modules,required this.load,
    required this.onOpen,required this.current,required this.testMode,required this.force});
  final String displayName;
  final Map<String,dynamic>? child;
  final List<ParentModule> modules;
  final Future<Map<String,dynamic>> Function(String,String)? load;
  final ValueChanged<String> onOpen,current;
  final bool testMode,force;
  @override State<_ParentOverview> createState()=>_ParentOverviewState();
}
SchoolDownloadHistory _parentAttendancePeriod(AnalyticsPeriod period){
  if(period.scope==AnalyticsScope.all)return const SchoolDownloadHistory();
  final start=schoolHistoryDate(period.fromDay),end=schoolHistoryDate(period.toDay);
  if(start==null||end==null)throw StateError('Invalid attendance period.');
  final clock=schoolHistoryNow();
  final today=DateTime(clock.year,clock.month,clock.day);
  final last=!today.isBefore(start)&&today.isBefore(end)?today:end;
  return SchoolDownloadHistory(period:SchoolHistoryPeriod.custom,start:start,end:last);
}
class _ParentOverviewState extends State<_ParentOverview>{
  AnalyticsPeriod _period=AnalyticsPeriod.current();
  final _reports=<String,Future<Map<String,dynamic>>>{};
  @override void initState(){
    super.initState();
    final id=widget.child?['id']?.toString();
    if(id!=null&&widget.child?['needsSync']!=true){
      for(final section in ['attendance','fees','exams']){
        if(widget.modules.any((m)=>m.$1==section)){
          _reports[section]=_loadReport(id,section,_period,force:widget.force);
        }
      }
    }
  }
  Future<Map<String,dynamic>> _loadReport(String id,String section,AnalyticsPeriod period,{bool force=false})async{
    if(widget.load!=null)return widget.load!(id,section).timeout(const Duration(seconds:40));
    // Exams currently load released marks across periods; store the compact
    // metrics for the selected period rather than entire private registers.
    return SchoolDownloads.instance.portalOverview('parent',
      section=='exams'?'child/$id/exams/all-periods':'child/$id/$section/${period.scope.name}/${period.year}/${period.month}',()async{
        final report=await ParentPortalRepository().section(id,section,
          attendanceHistory:section=='attendance'?_parentAttendancePeriod(period):null,
          feeOverviewPeriod:section=='fees'?period:null);
        final rows=portalRows(report['rows']);
        if(section=='exams'){
          // Keep monthly totals, not individual marks, and recombine locally
          // when a parent switches periods.
          final months=<String,Map<String,num>>{};
          for(final row in rows){
            final day=(row['examDate']??'').toString();
            if(day.length<10||row['resultStatus']!='released'||row['score'] is! num||row['maxMarks'] is! num||_amount(row['maxMarks'])<=0)continue;
            final bucket=months.putIfAbsent(day.substring(0,7),()=>{'count':0,'score':0,'maximum':0});
            bucket['count']=bucket['count']!+1;bucket['score']=bucket['score']!+_amount(row['score']);bucket['maximum']=bucket['maximum']!+_amount(row['maxMarks']);
          }
          return {'examMonths':months};
        }
        return {'metrics':parentOverviewMetrics(section,rows,period)};
      },freshness:Duration(minutes:section=='exams'?60:15),force:force).timeout(const Duration(seconds:40));
  }
  void _selectPeriod(AnalyticsPeriod value){
    if(value==_period)return;
    final id=widget.child?['id']?.toString();
    final pending=<String,Future<Map<String,dynamic>>>{
      if(id!=null&&widget.load==null)
        for(final section in ['attendance','fees'])
          if(_reports.containsKey(section))section:_loadReport(id,section,value),
    };
    setState((){
      _period=value;
      _reports.addAll(pending);
    });
  }
  Widget metric(String label,String value,IconData icon,Color color)=>SizedBox(width:195,child:Card(
    shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(12),side:BorderSide(color:color.withValues(alpha:.55))),
    child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Icon(icon,color:color),const SizedBox(height:8),Text(value,style:Theme.of(context).textTheme.headlineSmall?.copyWith(color:color,fontWeight:FontWeight.w700)),
      Text(label,style:Theme.of(context).textTheme.bodySmall),
    ]))));
  String percent(num? x)=>x==null?'Not available':x.toStringAsFixed(1)+'%';
  Widget report(String section,Future<Map<String,dynamic>> future)=>FutureBuilder<Map<String,dynamic>>(future:future,builder:(context,s){
    if(s.connectionState!=ConnectionState.done)return const LinearProgressIndicator();
    if(s.hasError)return _notice(section+': '+schoolErrorMessage(s.error!));
    final stored=s.data?['metrics'];
    final months=s.data?['examMonths'];
    Map<String,num?> m;
    if(months is Map){
      num count=0,score=0,maximum=0;
      for(final entry in months.entries){
        if(entry.key is String&&_period.includesMonth(entry.key as String)&&entry.value is Map){
          final v=entry.value as Map;count+=_amount(v['count']);score+=_amount(v['score']);maximum+=_amount(v['maximum']);
        }
      }
      m={'released':count,'average':maximum==0?null:100*score/maximum};
    }else{m=stored is Map?Map<String,num?>.from(stored):parentOverviewMetrics(section,portalRows(s.data?['rows']),_period);}
    final c=Theme.of(context).colorScheme;
    final rate=m[section=='attendance'?'rate':'average'];
    return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      _heading(context,section=='fees'?'Fees and dues':section=='attendance'?'Attendance':'Released examination results'),
      if(s.data?['cachedOverviewAt'] is int)Text('Saved overview · '+DateTime.fromMillisecondsSinceEpoch(s.data!['cachedOverviewAt'] as int).toLocal().toString().substring(0,16)+' · Refresh overview for current data.',style:Theme.of(context).textTheme.bodySmall),
      Wrap(spacing:8,runSpacing:8,children:[
        if(section=='fees')...[
          metric('Billed',_money(m['billed']),Icons.receipt_long,c.primary),
          metric('Paid',_money(m['paid']),Icons.check_circle_outline,Colors.green.shade700),
          metric('Outstanding · all periods',_money(m['due']),Icons.account_balance_wallet_outlined,c.error),
        ]else if(section=='attendance')...[
          metric('Present or late',m['present'].toString(),Icons.check_circle_outline,Colors.green.shade700),
          metric('Absent',m['absent'].toString(),Icons.event_busy,c.error),
          metric('Leave',m['leave'].toString(),Icons.event_available,c.tertiary),
          metric('Recorded attendance',percent(m['rate']),Icons.insights,c.primary),
        ]else...[
          metric('Released papers',m['released'].toString(),Icons.fact_check_outlined,c.primary),
          metric('Weighted result average',percent(m['average']),Icons.insights,c.tertiary),
        ],
      ]),
      if(rate!=null)Padding(padding:const EdgeInsets.all(10),child:LinearProgressIndicator(value:(rate/100).clamp(0.0,1.0).toDouble())),
      Align(alignment:Alignment.centerRight,child:TextButton(onPressed:()=>widget.onOpen(section),child:const Text('View detailed records'))),
    ]);
  });
  @override Widget build(BuildContext context){
    final child=widget.child,c=Theme.of(context).colorScheme;
    return ListView(key:const Key('parent_dashboard_scroll'),padding:const EdgeInsets.fromLTRB(20,20,20,100),children:[
      Text('Welcome, '+widget.displayName,style:Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight:FontWeight.bold)),
      const Text('Your linked children, academic progress and school records.'),
      if(child==null)_notice('No child is linked to this account. Ask the school owner to link your child.')
      else...[
        Card(child:ListTile(leading:widget.testMode?const Icon(Icons.school_outlined):StudentAvatar(studentId:_value(child['id']),name:_value(child['name'])),
          title:Text(_value(child['name'])),subtitle:Text(_value(child['className'])))),
        if(child['needsSync']==true)_notice('Ask the school owner to sync this child’s parent records.'),
        if(_reports.isNotEmpty)...[
          _heading(context,'Child overview · '+_period.label),
          AnalyticsPeriodSelector(value:_period,onChanged:_selectPeriod),
          for(final e in _reports.entries)report(e.key,e.value),
        ],
        _heading(context,'Student records'),
        Wrap(spacing:8,runSpacing:8,children:[
          for(final m in widget.modules)SizedBox(width:245,child:Card(child:ListTile(leading:Icon(m.$4,color:c.primary),title:Text(m.$2),
            trailing:const Icon(Icons.chevron_right),onTap:()=>widget.onOpen(m.$1)))),
        ]),
        if(widget.modules.any((m)=>m.$1=='exams'))...[
          _heading(context,'Current school activities'),
          for(final m in const [('exams','Upcoming examinations'),('tests','Upcoming tests'),('assignments','Active assignments'),('homework','Active homework')])
            Card(child:ListTile(leading:const Icon(Icons.event_note_outlined),title:Text(m.$2),onTap:()=>widget.current(m.$1))),
        ],
      ],
    ]);
  }
}
class _ParentSection extends StatelessWidget {
  const _ParentSection({required this.childId,required this.section,required this.title,this.currentOnly=false});
  final bool currentOnly;
  final String childId,section,title;
  Future<Map<String,dynamic>> _load({bool force=false}){
    final load=()=>ParentPortalRepository().section(childId,section);
    // Documents and personal profiles are deliberately not persisted here.
    if(!(const ['fees','exams','tests','assignments','homework']).contains(section))return load();
    return SchoolDownloads.instance.portalOverview('parent','detail/$childId/$section',load,
      freshness:Duration(minutes:section=='fees'?5:15),force:force);
  }
  @override
  Widget build(BuildContext context)=>section=='attendance'?_ParentAttendanceSection(childId:childId,title:title):Scaffold(appBar:AppBar(title:Text(title)),
    body:_PortalLoad(load:_load,refresh:()=>_load(force:true),
      content:(context,data){
        final rows=portalRows(data['rows']);
        if(section=='profile'){
          final p=portalMap(data['profile']);
          return [for(final field in const [('fullName','Name'),('admissionNo','Admission number'),('rollNo','Roll number'),
            ('className','Class'),('dateOfBirth','Date of birth'),('gender','Gender'),('nationality','Nationality'),('admissionDate','Admission date'),('status','Status')])
            _entry(field.$2,p[field.$1])];
        }
        if(section=='fees')return [ OutlinedButton.icon(onPressed:()=>Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>FeeConcessionPage(studentId:childId))),icon:const Icon(Icons.description_outlined),label:const Text('Fee concession approval letters')),if(data['advanceMinor']!=null)_notice('Available fee advance: '+_money(data['advanceMinor'])),_ParentHistory(rows:rows,section:section) ];
        if(['attendance','exams','tests','assignments','homework'].contains(section))return [_ParentHistory(rows:rows,section:section,currentOnly:currentOnly,childId:childId)];
        return [
          if(rows.isEmpty)_notice('No documents available.'),
          for(final file in rows)Card(child:ListTile(leading:const Icon(Icons.insert_drive_file_outlined),
            title:Text(_value(file['name'])),subtitle:Text(_value(file['kind']??file['contentType'])),trailing:const Icon(Icons.visibility_outlined),
            onTap:()=>Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>_ParentDocument(file:file))))),
        ];
      }));
}
/// Selecting a month/year changes the actual server query. All time is an
/// explicit request and is never the default attendance register.
class _ParentAttendanceSection extends StatefulWidget{
  const _ParentAttendanceSection({required this.childId,required this.title});
  final String childId,title;
  @override State<_ParentAttendanceSection> createState()=>_ParentAttendanceSectionState();
}
class _ParentAttendanceSectionState extends State<_ParentAttendanceSection>{
  AnalyticsPeriod _period=AnalyticsPeriod.current();
  bool _summary=false;
  bool _busy=true,_more=true;
  Object? _error;
  int _generation=0;
  ParentAttendancePage? _page;
  final _rows=<String,Map<String,dynamic>>{};
  late ParentPortalRepository _repository;
  @override void initState(){
    super.initState();
    _repository=ParentPortalRepository();
    _load(reset:true);
  }
  @override void didUpdateWidget(covariant _ParentAttendanceSection oldWidget){
    super.didUpdateWidget(oldWidget);
    if(oldWidget.childId!=widget.childId)_load(reset:true);
  }
  @override void dispose(){_generation++;super.dispose();}
  Future<void> _load({bool reset=false})async{
    if(!reset&&(_busy||!_more))return;
    final request=++_generation;
    final child=widget.childId;
    final period=_period;
    setState((){
      if(reset){_rows.clear();_page=null;_more=true;}
      _busy=true;_error=null;
    });
    try{
      final next=await _repository.attendancePage(child,_parentAttendancePeriod(period),after:_page?.cursor);
      if(!mounted||request!=_generation)return;
      setState((){
        _rows.addAll(next.rows);_page=next;_more=next.hasMore;_busy=false;
      });
    }catch(error){
      if(!mounted||request!=_generation)return;
      setState((){_busy=false;_error=error;});
    }
  }
  @override Widget build(BuildContext context)=>Scaffold(
    appBar:AppBar(title:Text(widget.title)),
    body:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      Padding(padding:const EdgeInsets.symmetric(horizontal:16),child:AnalyticsPeriodSelector(
        value:_period,onChanged:(value){
          if(value==_period)return;
          setState(()=>_period=value);
          _load(reset:true);
        })),
      Padding(padding:const EdgeInsets.symmetric(horizontal:16),child:SwitchListTile(
        title:const Text('Full-period attendance summary'),
        subtitle:const Text('Daily history loads 50 records per page.'),
        value:_summary,onChanged:(value)=>setState(()=>_summary=value))),
      Expanded(child:_summary?_PortalLoad(key:ValueKey((widget.childId,_period)),
        load:()=>_repository.section(widget.childId,'attendance',attendanceHistory:_parentAttendancePeriod(_period)),
        content:(context,data)=>[_ParentHistory(rows:portalRows(data['rows']),section:'attendance')]):
        RefreshIndicator(onRefresh:()=>_load(reset:true),child:ListView.builder(
          physics:const AlwaysScrollableScrollPhysics(),padding:const EdgeInsets.all(16),
          itemCount:_rows.length+2,
          itemBuilder:(context,index){
            if(index==0)return Padding(padding:const EdgeInsets.only(bottom:8),
              child:Text('${_rows.length} marked records loaded. Summary uses the complete selected period.'));
            if(index<=_rows.length){
              final row=_rows.values.elementAt(index-1);
              return Card(child:ListTile(title:Text(_value(row['date'])),trailing:Text(_value(row['status']))));
            }
            if(_busy)return const Center(child:Padding(padding:EdgeInsets.all(16),child:CircularProgressIndicator()));
            if(_error!=null)return Column(children:[
              _notice(schoolErrorMessage(_error!)),
              TextButton(onPressed:()=>_load(),child:const Text('Retry')),
            ]);
            if(_more)return OutlinedButton.icon(onPressed:()=>_load(),
              icon:const Icon(Icons.expand_more),label:const Text('Load more attendance'));
            return _notice(_rows.isEmpty?'No marked attendance for this period.':'End of attendance history.');
          }))),
    ]));
}
class _ParentHistory extends StatefulWidget {
  const _ParentHistory({required this.rows,required this.section,this.currentOnly=false,this.childId=''});
  final String childId;
  final bool currentOnly;
  final List<Map<String,dynamic>> rows;
  final String section;
  @override
  State<_ParentHistory> createState()=>_ParentHistoryState();
}
class _ParentHistoryState extends State<_ParentHistory>{
  String period='All';
  String year='All';
  String selectedMonth='All';
  bool matchesMonth(String d)=>selectedMonth=='All'||(d.length>=7&&d.substring(5,7)==selectedMonth);
  String group='Daily';
  late String activity=widget.currentOnly?'Current':'All';
  String category='All';
  String session='All';
  bool paymentsOnly=false;
  String date(Map<String,dynamic> r)=>(r['month']??r['date']??r['examDate']??r['dueDate']??'').toString();
  String month(DateTime d)=>'${d.year}-${d.month.toString().padLeft(2,'0')}';
  bool isCurrent(Map<String,dynamic> r,String today){
    if(widget.section=='exams'||widget.section=='tests')return r['active']==true&&r['cycleStatus']!='closed'&&date(r).compareTo(today)>=0;
    return r['active']==true&&date(r).compareTo(today)>=0;
  }
  Widget select(String label,String value,List<String> options,ValueChanged<String> update)=>Padding(
    padding:const EdgeInsets.only(bottom:10),child:DropdownButtonFormField<String>(
      initialValue:options.contains(value)?value:options.first,isExpanded:true,
      decoration:InputDecoration(labelText:label,border:const OutlineInputBorder()),
      items:options.map((s)=>DropdownMenuItem(value:s,child:Text(s))).toList(),
      onChanged:(s){if(s!=null)setState(()=>update(s));}));
  @override
  Widget build(BuildContext context){
    final now=DateTime.now().toUtc().add(const Duration(hours:5));
    final today='${month(now)}-${now.day.toString().padLeft(2,'0')}';
    final fees=widget.section=='fees',attendance=widget.section=='attendance';
    final exams=widget.section=='exams'||widget.section=='tests';
    final years=widget.rows.map(date).where((d)=>d.length>=4).map((d)=>d.substring(0,4)).toSet().toList()..sort((a,b)=>b.compareTo(a));
    final sessions=widget.rows.map((r)=>r['academicSession']).whereType<String>().where((s)=>s.isNotEmpty).toSet().toList()..sort((a,b)=>b.compareTo(a));
    final cats=widget.rows.map((r)=>(r['category']??'Other').toString()).toSet().toList()..sort();
    final months=period=='This month'?1:period=='Last 6 months'?6:12;
    final first=month(DateTime(now.year,now.month-months+1));
    final rows=widget.rows.where((r){
      final d=date(r);
      if(year!='All'&&!d.startsWith(year))return false;
      if(!matchesMonth(d))return false;
      if(exams&&session!='All'&&r['academicSession']!=session)return false;
      if((fees||attendance)&&period!='All'&&(d.length<7||d.substring(0,7).compareTo(first)<0||d.substring(0,7).compareTo(month(now))>0))return false;
      if(fees&&category!='All'&&r['category']!=category)return false;
      if(!fees&&!attendance&&activity!='All'&&(isCurrent(r,today)!=(activity=='Current')))return false;
      return true;
    }).toList();
    final grouped=<String,List<Map<String,dynamic>>>{};
    if(attendance)for(final r in rows){
      final d=date(r),length=group=='Yearly'?4:group=='Monthly'?7:10;
      final key=d.length>=length?d.substring(0,length):d;
      grouped.putIfAbsent(key,()=>[]).add(r);
    }
    Widget attendanceCard(String title,List<Map<String,dynamic>> records){
      final present=records.where((r)=>['present','late'].contains(r['status'])).length;
      final absent=records.where((r)=>r['status']=='absent').length;
      final leave=records.where((r)=>r['status']=='leave').length;
      final marked=present+absent+leave;
      final rate=marked==0?0.0:present/marked;
      return Card(child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text(title,style:Theme.of(context).textTheme.titleMedium),
        Text('Present / late: $present • Absent: $absent • Leave: $leave'),
        const SizedBox(height:8),LinearProgressIndicator(value:rate),
        Text('${(rate*100).toStringAsFixed(1)}% of recorded days present or late'),
      ])));
    }
    return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      if(fees)select('Period',period,['All','This month','Last 6 months','Last 12 months'],(s)=>period=s),
      select('Year',year,['All',...years],(s)=>year=s),
      select('Month (01–12)',selectedMonth,['All',for(var i=1;i<=12;i++)i.toString().padLeft(2,'0')],(s)=>selectedMonth=s),
      if(fees)select('Fee or purchase type',category,['All',...cats],(s)=>category=s),
      if(attendance)select('Attendance view',group,['Daily','Monthly','Yearly'],(s)=>group=s),
      if(!fees&&!attendance)select('Activity',activity,['All','Current','History'],(s)=>activity=s),
      if(exams)select('Academic session / term',session,['All',...sessions],(s)=>session=s),
      if(fees)SwitchListTile(title:const Text('Individual payment history'),value:paymentsOnly,onChanged:(v)=>setState(()=>paymentsOnly=v)),
      if(fees&&!paymentsOnly)..._bills(rows),
      if(fees&&paymentsOnly)...[
        const Text('Payment dates use the selected period, independently of the original bill month.'),
        for(final bill in widget.rows)
          if(category=='All'||bill['category']==category)
            for(final receipt in portalRows(bill['receipts']))
              if(matchesMonth((receipt['date']??'').toString())&&(year=='All'||(receipt['date']??'').toString().startsWith(year))&&
                (period=='All'||((receipt['date']??'').toString().compareTo(first)>=0&&(receipt['date']??'').toString().compareTo(today)<=0)))
                Card(child:ListTile(title:Text(_value(bill['title'])),subtitle:Text('${_value(receipt['date'])} • ${_value(receipt['method'])}\\nReceipt: ${_value(receipt['id'])}'),trailing:Text(_money(receipt['amountMinor'])))),
      ],
      if(attendance)...[
        attendanceCard('Selected period',rows),
        if(group=='Daily')for(final r in rows)Card(child:ListTile(title:Text(date(r)),trailing:Text(_value(r['status'])))),
        if(group!='Daily')for(final e in grouped.entries)attendanceCard(e.key,e.value),
      ],
      if(!fees&&!attendance)for(final r in rows)Card(child:ListTile(
        title:Text(_value(exams?r['subject']:r['title'])),
        subtitle:Text((exams?'${_value(r['sessionTitle']??r['title'])}\n${date(r)} • ${_clock(r['startMinute'])}–${_clock(r['endMinute'])} PKT\n${r['resultStatus']=='released'?'Result declared':r['cycleStatus']=='closed'?'Completed':'Result pending'}':'${_value(r['subject'])} • Due ${date(r)}\n${_value(r['instructions'])}')+(r['syllabusCoverage'] is String?'\nSyllabus: '+r['syllabusCoverage'].toString():'')),
        isThreeLine: true,
        trailing:exams&&r['score'] is num?Text('${r['score']} / ${_value(r['maxMarks'])}'):
          (['assignments','homework'].contains(widget.section)&&widget.childId.isNotEmpty&&r['id'] is String?const Icon(Icons.chevron_right):null),
        onTap:['assignments','homework'].contains(widget.section)&&widget.childId.isNotEmpty&&r['id'] is String?
          ()=>Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>ParentHomeworkSubmissionPage(workId:r['id'] as String,studentId:widget.childId,work:r))):null,
      )),
      if(rows.isEmpty&&!fees)_notice('No records for the selected filters.'),
    ]);
  }
}
List<Widget> _bills(List<Map<String,dynamic>> rows){
  final total=rows.fold<num>(0,(sum,r)=>sum+_amount(r['amountMinor']));
  final paid=rows.fold<num>(0,(sum,r)=>sum+_amount(r['paidMinor']));
  return [
    _notice('Total: ${_money(total)}\nPaid: ${_money(paid)}\nOutstanding: ${_money(total-paid)}'),
    if(rows.isEmpty)_notice('No bills recorded.'),
    for(final r in rows)Card(child:ExpansionTile(title:Text('${_value(r['title'])} • ${_value(r['month'])}'),
      subtitle:Text('${_value(r['category'])} • ${_value(r['status'])} • Paid: ${_money(r['paidMinor'])}\nOutstanding: ${_money(_amount(r['amountMinor'])-_amount(r['paidMinor']))}${_amount(r['adjustmentMinor'])>0?'\nOriginal: '+_money(r['originalAmountMinor'])+' · Reduction: '+_money(r['adjustmentMinor']):''}${r['scholarshipBasisPoints'] is num?'\nMonthly scholarship: '+((r['scholarshipBasisPoints'] as num)/100).toString()+'% · '+_value(r['scholarshipNote']):''}'),
      trailing:Text(_money(r['amountMinor'])),children:[
        if(portalRows(r['receipts']).isEmpty)const ListTile(title:Text('No individual receipt recorded.')),
        for(final receipt in portalRows(r['receipts']))ListTile(title:Text(_money(receipt['amountMinor'])),subtitle:Text('${_value(receipt['date'])} • ${_value(receipt['method'])}\\nReceipt: ${_value(receipt['id'])}')),
      ])),
  ];
}
class _ParentDocument extends StatefulWidget{
  const _ParentDocument({required this.file});
  final Map<String,dynamic> file;
  @override
  State<_ParentDocument> createState()=>_ParentDocumentState();
}
class _ParentDocumentState extends State<_ParentDocument>{
  late final _storage=AdmissionStorage();
  late Future<Uint8List> _bytes=_storage.downloadFile(widget.file['path'].toString(),parentReadOnly:true);
  bool _saving=false;
  Future<void> _save()async{
    setState(()=>_saving=true);
    try{await _storage.saveDocumentToDevice(widget.file,parentReadOnly:true);}
    catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(schoolErrorMessage(e))));}
    finally{if(mounted)setState(()=>_saving=false);}
  }
  @override
  Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:Text(_value(widget.file['name'])),
    actions:[IconButton(tooltip:'Download',onPressed:_saving?null:_save,icon:const Icon(Icons.download_outlined))]),
    body:FutureBuilder<Uint8List>(future:_bytes,builder:(context,s){
      if(s.connectionState==ConnectionState.waiting)return const Center(child:CircularProgressIndicator());
      if(s.hasError||!s.hasData)return Center(child:Column(mainAxisSize:MainAxisSize.min,children:[
        Text(schoolErrorMessage(s.error??StateError('File unavailable.'))),
        TextButton(onPressed:()=>setState(()=>_bytes=_storage.downloadFile(widget.file['path'].toString(),parentReadOnly:true)),child:const Text('Retry')),
      ]));
      final name=_value(widget.file['name']).toLowerCase();
      final type=_value(widget.file['contentType']);
      if(type=='application/pdf'||name.endsWith('.pdf'))return PdfViewer.data(s.data!,sourceName:'parent-document');
      if(type.startsWith('image/')||RegExp(r'\.(jpg|jpeg|png|webp)$').hasMatch(name))return InteractiveViewer(child:Center(child:Image.memory(s.data!,fit:BoxFit.contain)));
      return const Center(child:Text('Use Download to open this file.'));
    }));
}
int? completedServiceMonths(String date,{DateTime? now}){
  final start=DateTime.tryParse(date);
  final end=now??DateTime.now();
  if(start==null||start.isAfter(end))return null;
  return (end.year-start.year)*12+end.month-start.month-(end.day<start.day?1:0);
}
class TenantParentFeesPage extends StatelessWidget{
  const TenantParentFeesPage({super.key,required this.member});
  final TenantFinanceMember member;
  @override Widget build(BuildContext context)=>TenantFinanceSession(member:member,child:Scaffold(
    appBar:AppBar(title:const Text('Fees and dues')),
    body:_PortalLoad(load:member.children,content:(context,data){
      final children=portalRows(data['children']);
      return [
        if(children.isEmpty)_notice('No verified linked children. Contact the school office.'),
        for(final child in children)Card(child:ListTile(
          title:Text(_value(child['name'])),subtitle:Text(_value(child['id'])),
          trailing:const Icon(Icons.chevron_right),
          onTap:child['id'] is String?()=>Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>
            _TenantParentFeeDetails(member:member,studentId:child['id'] as String,name:_value(child['name'])))):null,
        )),
      ];
    }),
  ));
}
class _TenantParentFeeDetails extends StatelessWidget{
  const _TenantParentFeeDetails({required this.member,required this.studentId,required this.name});
  final TenantFinanceMember member;
  final String studentId,name;
  @override Widget build(BuildContext context)=>TenantFinanceSession(member:member,child:Scaffold(
    appBar:AppBar(title:Text('Fees and dues · $name')),
    body:_PortalLoad(key:ValueKey(studentId),load:()=>member.fees(studentId),content:(context,data)=>[
      if(data['advanceMinor']!=null)_notice('Available fee advance: '+_money(data['advanceMinor'])),
      _ParentHistory(rows:portalRows(data['rows']),section:'fees'),
      if(SchoolTenantScope.feeAdjustmentsEnabled)OutlinedButton.icon(
        onPressed:()=>Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>FeeConcessionPage(studentId:studentId,member:member))),
        icon:const Icon(Icons.description_outlined),label:const Text('Fee concession approval letters')),
      const Text('Inventory purchase history is not available in this tenant pilot yet.'),
    ]),
  ));
}
class TeacherPersonalPage extends StatefulWidget{
  const TeacherPersonalPage({super.key,required this.section,this.financeMember,this.profileMember,this.analyticsMember});
  final TenantTeacherProfile? profileMember;
  final TenantTeacherAnalytics? analyticsMember;
  final String section;
  final TenantFinanceMember? financeMember;
  @override State<TeacherPersonalPage> createState()=>_TeacherPersonalPageState();
}
class _TeacherPersonalPageState extends State<TeacherPersonalPage>{
  late final _profileAuth=FirebaseAuth.instance.authStateChanges();
  String get section=>widget.section;
  Future<Map<String,dynamic>> _loadTeacherSection({bool force=false}){
    final analytics=widget.analyticsMember;
    if(analytics!=null){
      if(section!='analytics'||widget.profileMember!=null||widget.financeMember!=null)throw StateError('Invalid teacher analytics section.');
      return analytics.load(_period);
    }
    final profile=widget.profileMember;
    if(profile!=null){
      if(section!='profile'||widget.financeMember!=null)throw StateError('Invalid teacher profile section.');
      return profile.load();
    }
    final member=widget.financeMember;
    if(member!=null){
      if(section!='salary')throw StateError('This school member path supports salary only.');
      return member.salary();
    }
    final period=_period;
    final load=()=>TeacherPortalRepository().loadForPeriod(section,section=='profile'?null:period);
    if(section=='profile')return load();
    return SchoolDownloads.instance.portalOverview('teacher','${section}/${period.scope.name}/${period.year}/${period.month}',load,
      freshness:Duration(minutes:section=='analytics'?60:15),force:force);
  }
  late AnalyticsPeriod _period=AnalyticsPeriod.current(scope:section=='salary'?AnalyticsScope.month:AnalyticsScope.all);
  @override
  Widget build(BuildContext context){
    final analytics=widget.analyticsMember;
    if(analytics!=null)return StreamBuilder<User?>(stream:_profileAuth,builder:(context,snapshot){
      if(snapshot.connectionState==ConnectionState.waiting)return const Scaffold(body:Center(child:CircularProgressIndicator()));
      if(snapshot.hasError||snapshot.data?.uid!=analytics.accountUid||!analytics.isCurrent)return const Scaffold(body:Center(child:Text('School account changed.')));
      return _buildPage(context);
    });
    final profile=widget.profileMember;
    if(profile!=null)return StreamBuilder<User?>(stream:_profileAuth,builder:(context,snapshot){
      if(snapshot.connectionState==ConnectionState.waiting)return const Scaffold(body:Center(child:CircularProgressIndicator()));
      if(snapshot.hasError||snapshot.data?.uid!=profile.accountUid||!profile.isCurrent)return const Scaffold(body:Center(child:Text('School account changed.')));
      return _buildPage(context);
    });
    final page=_buildPage(context);
    final member=widget.financeMember;
    return member==null?page:TenantFinanceSession(member:member,child:page);
  }
  Widget _buildPage(BuildContext context)=>Scaffold(
    appBar:AppBar(title:Text(section=='profile'?'My profile & contract':section=='salary'?'My salary':'Performance analytics')),
    body:Column(children:[if(section!='profile')Padding(padding:const EdgeInsets.symmetric(horizontal:12),child:AnalyticsPeriodSelector(value:_period,onChanged:(v)=>setState(()=>_period=v))),Expanded(child:_PortalLoad(key:widget.profileMember!=null?ValueKey([widget.profileMember!.schoolId,widget.profileMember!.accountUid,widget.profileMember!.staffId].join(':')):widget.financeMember==null?ValueKey(_period):ValueKey(widget.financeMember!.accountUid+':'+widget.financeMember!.schoolId),load:()=>_loadTeacherSection(),refresh:()=>_loadTeacherSection(force:true),content:(context,data){
      if(section=='profile'){
        final p=portalMap(data['profile']),c=portalMap(data['contract']);
        final months=completedServiceMonths(p['joinDate']?.toString()??'');
        return [
          for(final field in const [('fullName','Name'),('staffNo','Staff number'),('designation','Designation'),('email','Email'),('phone','Phone'),('qualification','Qualification'),('subjectSpecialization','Specialization'),('joinDate','Joining date')])
            _entry(field.$2,p[field.$1]),
          _entry('Completed months since joining',months),
          _heading(context,'Contract'),
          if(c.isEmpty)_notice('No contract details recorded. Ask the school owner to add them.'),
          for(final field in const [('type','Contract type'),('startDate','Start date'),('endDate','End date'),('details','Terms')])if(c.isNotEmpty)_entry(field.$2,c[field.$1]),
        ];
      }
      final rows=portalRows(data['rows']);
      if(section=='salary'){
        final rate=portalMap(data['rate']);
        return [_heading(context,'Current salary rate'),_notice(rate.isEmpty?'No salary rate set.':'Basic: ${_money(rate['basicMinor'])}\nAllowances: ${_money(rate['allowanceMinor'])}\nBonus: ${_money(rate['bonusMinor'])}\nTotal: ${_money(rate['amountMinor'])}'),
          _heading(context,'Salary history'),_notice('Paid salaries: '+_period.label+'. Outstanding salaries from all months remain included.'),..._bills(widget.financeMember==null?rows:tenantSalaryRowsForPeriod(rows,_period))];
      }
      String percent(dynamic v)=>v is num?'${v.toStringAsFixed(1)}%':'Not available';
      return [
        _notice('Released papers: ${_value(data['released'])}\nAwaiting review: ${_value(data['submitted'])}\nAverage released score: ${percent(data['average'])}'),
        const Text('These statistics describe recorded student outcomes for your papers, not a formal evaluation of teaching quality.'),
        if((data['skipped'] as int? ?? 0)>0)_notice('Some historical papers have no current assignment access and were excluded from score averages.'),
        for(final r in rows)Card(child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          Text(_value(r['name']),style:const TextStyle(fontWeight:FontWeight.w700)),
          Text('${_value(r['papers'])} papers • ${_value(r['marks'])} marks • ${percent(r['average'])}'),
          if(r['average'] is num)LinearProgressIndicator(value:((r['average'] as num)/100).clamp(0.0,1.0).toDouble()),
        ]))),
      ];
    }))]));
}
