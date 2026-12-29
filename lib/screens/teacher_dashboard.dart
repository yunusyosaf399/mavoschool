import 'employee_documents_page.dart';
import 'message_notifications.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../data/school_errors.dart';
import '../data/staff_repository.dart';
import 'teacher_examinations_page.dart';
import 'teacher_attendance_page.dart';
import '../data/school_user_service.dart';
import 'role_portal_pages.dart';
import 'school_settings_page.dart';
import 'school_cached_module.dart';
import 'school_automation_page.dart';
import 'syllabus_page.dart';
import 'personal_timetable_page.dart';
import 'teacher_leave_page.dart';
import 'syllabus_coverage_picker.dart';
import 'school_data_admin_page.dart';
import 'grade_policy_page.dart';
import 'classwork_scores_page.dart';
import '../data/tenant_teacher_classwork.dart';
import '../data/tenant_exam_member.dart';
import '../data/tenant_offline_classwork.dart';
import '../data/examination_repository.dart';
import '../data/offline_attendance.dart';
import '../data/school_sync_session.dart';
import '../data/school_downloads.dart';

import 'package:flutter/services.dart';
import '../data/teacher_portal_repository.dart';
import '../data/analytics_period.dart';
import 'analytics_period_selector.dart';
import 'global_search_page.dart';

/// The teacher's navigation catalog is also the search permission boundary.
/// Never pass the owner directory or admin navigation targets to this shell.
class TeacherModule {
  const TeacherModule(this.id,this.title,this.subtitle,this.icon,this.permission,{this.extraPermission,this.keywords=''});
  final String id,title,subtitle,permission,keywords;
  final String? extraPermission;
  final IconData icon;
}
const _teacherModules=[
  TeacherModule('notices','School notifications','Attendance, marks, classwork, schedule and payroll reminders',Icons.notifications_outlined,'',keywords:'alerts reminders notices unread'),
  TeacherModule('profile','My profile & contract','Employment and service details',Icons.person_outline,'teacher_profile',keywords:'staff personal employment'),
  TeacherModule('employment_docs','My employment documents','Download signed contract or prepare resignation letter',Icons.description_outlined,'teacher_profile',keywords:'signed contract PDF resignation letter employee documents download'),
  TeacherModule('salary','My salary','Salary bills, payments and dues',Icons.payments_outlined,'teacher_payroll',keywords:'payroll payslip finance salary receipt'),
  TeacherModule('analytics','Performance analytics','Released subject result outcomes',Icons.insights_outlined,'teacher_analytics',extraPermission:'teacher_academics',keywords:'results graphs statistics grades'),
  TeacherModule('messages','Messages','Contact school administration',Icons.forum_outlined,'messages',keywords:'chat call communication'),
  TeacherModule('exams','Examinations & marks','View exams and enter marks',Icons.fact_check_outlined,'teacher_academics',keywords:'term exam result marks'),
  TeacherModule('paper','Create Paper','Prepare a printable examination paper',Icons.edit_document,'teacher_academics',keywords:'create exam paper question paper maker generate prepare printable examination pdf mathematics urdu'),
  TeacherModule('policy','Grade Policy','Grading weights and grade bands',Icons.rule_outlined,'teacher_academics'),
  TeacherModule('tests','Class tests','Create monthly and class assessments',Icons.quiz_outlined,'teacher_academics'),
  TeacherModule('assignment','Assignments','Create class assignments',Icons.assignment_outlined,'teacher_classwork'),
  TeacherModule('homework','Homework','Set and review homework',Icons.menu_book_outlined,'teacher_classwork'),
  TeacherModule('activity','Other activities','Record graded classroom activities',Icons.sports_score,'teacher_classwork'),
  TeacherModule('leave','My leave requests','Request teacher leave and track approval',Icons.event_available_outlined,'',keywords:'teacher leave absence holiday request approval'),
  TeacherModule('timetable','My timetable','Only your assigned teaching periods',Icons.view_week_outlined,'teacher_syllabus'),
  TeacherModule('syllabus','Syllabus & Planning','Assigned curriculum and teaching progress',Icons.menu_book_outlined,'teacher_syllabus'),
  TeacherModule('attendance','My class attendance','Mark your assigned class',Icons.fact_check_outlined,'teacher_attendance'),
];
List<TeacherModule> teacherModulesFor(Map<String,bool> permissions)=>_teacherModules.where((m)=>
  (m.permission.isEmpty||schoolPermission(permissions,m.permission))&&(m.extraPermission==null||schoolPermission(permissions,m.extraPermission!))).toList();

/// Tenant permissions are explicit grants, unlike the legacy account defaults.
List<TeacherModule> tenantTeacherModulesFor(Map<String,bool> permissions,Set<String> available)=>_teacherModules.where((m)=>
  available.contains(m.id)&&(m.permission.isEmpty||permissions[m.permission]==true)&&
  (m.extraPermission==null||permissions[m.extraPermission]==true)).toList();

class TeacherDashboard extends StatefulWidget {
  const TeacherDashboard({super.key,required this.displayName,required this.staffId,this.permissions=const {},
    this.assignmentStream,this.analyticsLoader,this.moduleBuilder,this.searchRecordsLoader,this.testMode=false,
    this.tenantSchoolName,this.tenantModuleIds,this.tenantExamMember,this.tenantClassworkMember});
  final TenantExamMember? tenantExamMember;
  final TenantTeacherClasswork? tenantClassworkMember;
  final String? tenantSchoolName;
  final Set<String>? tenantModuleIds;
  final Map<String,bool> permissions;
  final String displayName,staffId;
  final Stream<List<TeacherAssignment>>? assignmentStream;
  final Future<Map<String,dynamic>> Function(String,AnalyticsPeriod)? analyticsLoader;
  final Widget Function(String)? moduleBuilder;
  final Future<List<SchoolNavigationTarget>> Function()? searchRecordsLoader;
  final bool testMode;
  @override State<TeacherDashboard> createState()=>_TeacherDashboardState();
}

class _TeacherDashboardState extends State<TeacherDashboard>{
  final _navigator=GlobalKey<NavigatorState>();
  final _scaffold=GlobalKey<ScaffoldState>();
  final _refresh=ValueNotifier<int>(0);
  bool get _tenant=>widget.tenantModuleIds!=null;
  late final _assignments=widget.assignmentStream??(_tenant?Stream.value(<TeacherAssignment>[]):StaffRepository().watchAssignmentsForStaff(widget.staffId));
  bool _expanded=true,_searchOpen=false;
  String _selected='dashboard';
  int _revision=0;
  List<TeacherModule> get _modules=>_tenant?tenantTeacherModulesFor(widget.permissions,widget.tenantModuleIds!):teacherModulesFor(widget.permissions);
  bool _has(String id)=>_modules.any((m)=>m.id==id);
  @override void initState(){super.initState();HardwareKeyboard.instance.addHandler(_keyboard);}
  @override void dispose(){HardwareKeyboard.instance.removeHandler(_keyboard);_refresh.dispose();super.dispose();}
  bool _keyboard(KeyEvent event){
    if(event is KeyDownEvent&&event.logicalKey==LogicalKeyboardKey.keyF&&HardwareKeyboard.instance.isControlPressed&&
      !HardwareKeyboard.instance.isAltPressed&&!HardwareKeyboard.instance.isShiftPressed&&ModalRoute.of(context)?.isCurrent!=false){
      _search();return true;
    }
    return false;
  }
  Widget _page(String id)=>widget.moduleBuilder?.call(id)??(_tenant?const Center(child:Text('Module unavailable')):switch(id){
    'notices'=>SchoolAutomationNoticesPage(role:'teacher',availableSections:_modules.map((m)=>m.id).toSet(),onOpenSection:(id)=>_show(id)),
    'profile'=>const TeacherPersonalPage(section:'profile'),
    'employment_docs'=>const EmployeeDocumentsPage(),
    'salary'=>SchoolCachedModule(title:'My salary',categories:const ['My salary bills'],liveBuilder:(_)=>const TeacherPersonalPage(section:'salary')),
    'analytics'=>const TeacherPersonalPage(section:'analytics'),
    'messages'=>const SchoolMessagesPage(),
    'exams'=>TeacherExaminationsPage(staffId:widget.staffId),
    'paper'=>TeacherExaminationsPage(staffId:widget.staffId,initialCreatePaper:true),
    'policy'=>TeacherGradePolicyPage(staffId:widget.staffId),
    'tests'=>TeacherExaminationsPage(staffId:widget.staffId,testsOnly:true),
    'assignment'||'homework'||'activity'=>TeacherClassworkPage(staffId:widget.staffId,kind:id),
    'leave'=>TeacherLeavePage(staffId:widget.staffId),
    'timetable'=>PersonalTimetablePage(role:'teacher',staffId:widget.staffId,teacherName:widget.displayName),
    'syllabus'=>SyllabusPage(role:'teacher',staffId:widget.staffId),
    'attendance'=>TeacherAttendancePage(staffId:widget.staffId),
    _=>const SizedBox.shrink(),
  });
  Future<void> _show(String id,{Widget Function()? detail})async{
    if(!mounted||!_has(id))return;
    final nav=_navigator.currentState;
    if(nav==null)return;
    final revision=++_revision;
    setState(()=>_selected=id);
    final route=PageRouteBuilder<void>(transitionDuration:Duration.zero,reverseTransitionDuration:Duration.zero,
      pageBuilder:(_,__,___)=>HeroMode(enabled:false,child:detail?.call()??_page(id)));
    await nav.pushAndRemoveUntil<void>(route,(r)=>r.isFirst);
    await route.completed;
    if(mounted&&revision==_revision)setState(()=>_selected='dashboard');
  }
  void _home(){
    ++_revision;_navigator.currentState?.popUntil((r)=>r.isFirst);
    if(mounted)setState(()=>_selected='dashboard');
  }
  List<SchoolNavigationTarget> _targets()=>[
    SchoolNavigationTarget('teacher.dashboard','Dashboard','Dashboard','Screens',_home,keywords:'overview teaching assignments',icon:Icons.dashboard_outlined),
    for(final m in _modules)SchoolNavigationTarget('teacher.'+m.id,m.title,m.id=='paper'?'Examinations & marks':m.title,m.id=='paper'?'Actions':'Screens',
      ()=>_show(m.id),keywords:m.keywords+' '+m.subtitle,icon:m.icon),
  ];
  Future<List<SchoolNavigationTarget>> _records()async{
    if(widget.searchRecordsLoader!=null)return widget.searchRecordsLoader!();
    if(_tenant)return _tenantRecords();
    final db=FirebaseFirestore.instance;
    const server=GetOptions(source:Source.server);
    final uid=FirebaseAuth.instance.currentUser?.uid;
    if(uid==null)throw StateError('Sign in again.');
    // Reuse a complete verified teacher-scoped query, not projected disk
    // records. When unavailable or at its bound, retain the server read.
    Future<List<QueryDocumentSnapshot<Map<String,dynamic>>>> records(
        Query<Map<String,dynamic>> shared,Query<Map<String,dynamic>> fallback)async{
      final cached=SchoolSyncSession.instance.completeReadOnly(shared,bound:1000,uid:uid);
      final docs=cached==null?(await fallback.get(server)).docs:cached.take(100).toList();
      if(FirebaseAuth.instance.currentUser?.uid!=uid)throw StateError('School account changed.');
      return docs;
    }
    final examQuery=db.collection('examinations').where('staffId',isEqualTo:widget.staffId)
      .where('active',isEqualTo:true);
    final workQuery=db.collection('classwork').where('staffId',isEqualTo:widget.staffId);
    final results=await Future.wait([
      if(_has('exams'))records(examQuery.limit(1000),examQuery.limit(100))
      else Future.value(<QueryDocumentSnapshot<Map<String,dynamic>>>[]),
      if(_has('assignment'))records(workQuery,workQuery.limit(100))
      else Future.value(<QueryDocumentSnapshot<Map<String,dynamic>>>[]),
    ]);
    final targets=<SchoolNavigationTarget>[];
    // Use only the same staff-scoped queries as the existing teacher pages.
    // No student directory, school finances, other staff or admin actions.
    if(_has('exams')){
      for(final d in results[0]){
        final p=d.data(),id=p['kind']=='test'?'tests':'exams';
        if(!_has(id))continue;
        final title=(p['title']??'Examination').toString();
        final detail=[p['className']??p['classId'],p['subject'],p['examDate'],p['resultStatus']].whereType<Object>().join(' · ');
        targets.add(SchoolNavigationTarget('teacher.exam.'+d.id,title,id=='tests'?'Class tests':'Examinations & marks','Actions',
          ()=>_show(id,detail:()=>TeacherExamMarksPage(examId:d.id,exam:p,teacherRequests:true)),
          detail:detail,keywords:'marks '+detail,icon:Icons.fact_check_outlined));
      }
    }
    if(_has('assignment')){
      for(final d in results[1]){
        final p=d.data(),kind=(d.data()['kind']??'').toString();
        if(p['active']==false||!const ['assignment','homework','activity'].contains(kind)||!_has(kind))continue;
        final module=_modules.firstWhere((m)=>m.id==kind);
        final detail=[p['className']??p['classId'],p['subject'],p['dueDate']].whereType<Object>().join(' · ');
        targets.add(SchoolNavigationTarget('teacher.work.'+d.id,(p['title']??module.title).toString(),module.title,'Actions',
          ()=>_show(kind,detail:()=>ClassworkScoresPage(workId:d.id,work:p,role:'teacher')),
          detail:detail,keywords:kind+' '+detail,icon:module.icon));
      }
    }
    return targets;
  }
  Future<List<SchoolNavigationTarget>> _tenantRecords()async{
    final targets=<SchoolNavigationTarget>[];
    final exam=widget.tenantExamMember,work=widget.tenantClassworkMember;
    if(exam!=null&&(_has('exams')||_has('tests'))){
      final rows=await exam.list('examTeacherList');
      for(final p in rows.take(100)){
        final module=p['kind']=='test'?'tests':'exams',id=p['id'];
        if(!_has(module)||id is! String)continue;
        final detail=[p['className']??p['classId'],p['subject'],p['examDate'],p['resultStatus']].whereType<Object>().join(' · ');
        targets.add(SchoolNavigationTarget('teacher.exam.$id',(p['title']??'Examination').toString(),module=='tests'?'Class tests':'Examinations & marks','Actions',
          ()=>_show(module,detail:()=>TeacherExamMarksPage(examId:id,exam:p,member:exam)),detail:detail,keywords:'marks $detail',icon:Icons.fact_check_outlined));
      }
    }
    if(work!=null&&['assignment','homework','activity'].any(_has)){
      final rows=await work.items();
      for(final row in rows.take(100)){
        final p=row.data,kind=p['kind'];
        if(kind is! String||!_has(kind)||!['assignment','homework','activity'].contains(kind)||p['active']!=true)continue;
        final module=_modules.firstWhere((m)=>m.id==kind);
        final detail=[p['className']??p['classId'],p['subject'],p['dueDate']].whereType<Object>().join(' · ');
        targets.add(SchoolNavigationTarget('teacher.work.${row.id}',(p['title']??module.title).toString(),module.title,'Actions',
          ()=>_show(kind,detail:()=>ClassworkScoresPage(workId:row.id,work:p,role:'teacher',member:work)),detail:detail,keywords:'$kind $detail',icon:module.icon));
      }
    }
    return targets;
  }
  Future<void> _search()async{
    final nav=_navigator.currentState;
    if(_searchOpen||nav==null||!mounted)return;
    _searchOpen=true;
    final targets=_targets();
    final route=MaterialPageRoute<void>(builder:(_)=>_TeacherSearch(targets:targets,load:_records));
    try{await nav.push<void>(route);await route.completed;}
    finally{_searchOpen=false;}
  }
  Widget _menu(bool expanded,{bool drawer=false}){
    final c=Theme.of(context).colorScheme;
    void select(String id){
      if(drawer)_scaffold.currentState?.closeDrawer();
      if(id=='dashboard'){_home();}else{_show(id);}
    }
    Widget item(String id,String label,IconData icon)=>Padding(padding:const EdgeInsets.symmetric(horizontal:6,vertical:2),
      child:Tooltip(message:label,child:InkWell(
        borderRadius:BorderRadius.circular(10),onTap:()=>select(id),
        child:Container(height:46,padding:const EdgeInsets.symmetric(horizontal:12),
          decoration:BoxDecoration(borderRadius:BorderRadius.circular(10),color:_selected==id?c.primaryContainer:Colors.transparent),
          child:Row(children:[Icon(icon,size:22,color:_selected==id?c.onPrimaryContainer:c.onSurfaceVariant),
            if(expanded)...[const SizedBox(width:12),Expanded(child:Text(label,maxLines:1,overflow:TextOverflow.ellipsis,
              style:TextStyle(fontWeight:_selected==id?FontWeight.w700:FontWeight.normal)))]])))));
    return Material(color:c.surface,child:Column(children:[
      Padding(padding:const EdgeInsets.all(8),child:Row(children:[
        if(expanded)Expanded(child:Text(widget.tenantSchoolName??'Suffah High School',maxLines:2,overflow:TextOverflow.ellipsis,style:const TextStyle(fontWeight:FontWeight.w800))),
        IconButton(tooltip:drawer?'Close menu':expanded?'Collapse menu':'Expand menu',icon:Icon(drawer?Icons.close:expanded?Icons.keyboard_double_arrow_left:Icons.keyboard_double_arrow_right),
          onPressed:drawer?()=>_scaffold.currentState?.closeDrawer():()=>setState(()=>_expanded=!_expanded)),
      ])),
      Padding(padding:const EdgeInsets.symmetric(horizontal:8),child:expanded
        ?OutlinedButton.icon(onPressed:(){if(drawer)_scaffold.currentState?.closeDrawer();_search();},icon:const Icon(Icons.search),label:const Text('Search…  Ctrl+F'))
        :IconButton(tooltip:'Global search',onPressed:_search,icon:const Icon(Icons.search))),
      const SizedBox(height:8),
      Expanded(child:ListView(padding:EdgeInsets.zero,children:[
        item('dashboard','Dashboard',Icons.dashboard_outlined),
        for(final m in _modules)item(m.id,m.title,m.icon),
      ])),
      const Divider(),
      if(!widget.testMode)Padding(padding:const EdgeInsets.all(6),child:expanded
        ?TextButton.icon(onPressed:()=>_tenant?FirebaseAuth.instance.signOut():signOutSchool(),icon:const Icon(Icons.logout),label:const Text('Logout'))
        :IconButton(tooltip:'Logout',onPressed:()=>_tenant?FirebaseAuth.instance.signOut():signOutSchool(),icon:const Icon(Icons.logout))),
    ]));
  }
  @override Widget build(BuildContext context){
    final desktop=MediaQuery.sizeOf(context).width>=900;
    final toolbar=desktop||_selected=='dashboard';
    return SafeArea(top:!toolbar,bottom:false,left:false,right:false,child:Scaffold(key:_scaffold,
      appBar:PreferredSize(preferredSize:Size.fromHeight(toolbar?kToolbarHeight:0),child:Offstage(offstage:!toolbar,child:AppBar(
        title:Text(desktop?'${widget.tenantSchoolName??'Suffah High School'} · Teacher':'Teacher',maxLines:1,overflow:TextOverflow.ellipsis),actions:[
          IconButton(tooltip:'Global search (Ctrl+F)',onPressed:_search,icon:const Icon(Icons.search)),
          if(!widget.testMode&&!_tenant)SchoolNoticeBell(onPressed:()=>_show('notices')),
          if(!widget.testMode&&!_tenant&&_has('messages'))MessageNotificationBell(messageIcon:Icons.mark_chat_unread_outlined,onOpenNotices:()=>_show('notices'),onOpenChat:(_) => _show('messages')),
          if(!widget.testMode&&!_tenant)const SchoolSettingsButton(),
          IconButton(tooltip:'Refresh overview',onPressed:()=>_refresh.value++,icon:const Icon(Icons.refresh)),
        ],
      ))),
      drawer:desktop?null:Drawer(child:SafeArea(child:_menu(true,drawer:true))),
      body:SafeArea(child:Row(children:[
        if(desktop)AnimatedContainer(key:const Key('teacher_sidebar'),duration:const Duration(milliseconds:180),
          width:_expanded?235:72,child:ClipRect(child:LayoutBuilder(builder:(context,c)=>_menu(c.maxWidth>=200)))),
        if(desktop)const VerticalDivider(width:1),
        Expanded(child:NavigatorPopHandler<void>(onPopWithResult:(_)=>_navigator.currentState?.maybePop(),
          child:Navigator(key:_navigator,onGenerateRoute:(_)=>MaterialPageRoute<void>(builder:(_)=>ValueListenableBuilder<int>(
            valueListenable:_refresh,builder:(_,revision,__)=>_TeacherHome(key:ValueKey(revision),displayName:widget.displayName,
              assignments:_assignments,modules:_modules,onOpen:(id)=>_show(id),analyticsLoader:widget.analyticsLoader,
              testMode:widget.testMode,tenantMode:_tenant,force:revision>0),
          ))))),
      ]))));
  }
}
class _TeacherSearch extends StatefulWidget{
  const _TeacherSearch({required this.targets,required this.load});
  final List<SchoolNavigationTarget> targets;
  final Future<List<SchoolNavigationTarget>> Function() load;
  @override State<_TeacherSearch> createState()=>_TeacherSearchState();
}
class _TeacherSearchState extends State<_TeacherSearch>{
  Future<List<SchoolNavigationTarget>>? _records;
  void _startRecords(String query){
    if(query.trim().length<2||_records!=null)return;
    final pending=Future.sync(widget.load).timeout(const Duration(seconds:20));
    setState((){_records=pending;});
  }
  @override Widget build(BuildContext context)=>FutureBuilder<List<SchoolNavigationTarget>>(future:_records,builder:(context,s){
    return GlobalSearchPage(targets:[...widget.targets,...?s.data],recordRole:'teacher',onQueryChanged:_startRecords,
      statusMessage:_records==null?'Search screens and actions instantly. Type to find assigned records.':s.hasError?'Assigned records unavailable. Screen search is still available.':s.connectionState!=ConnectionState.done?'Loading assigned records…':'Search screens and up to 100 own exams and 100 own classwork records.');
  });
}

class _TeacherHome extends StatefulWidget{
  const _TeacherHome({super.key,required this.displayName,required this.assignments,required this.modules,required this.onOpen,
    this.analyticsLoader,required this.testMode,required this.force,this.tenantMode=false});
  final String displayName;
  final Stream<List<TeacherAssignment>> assignments;
  final List<TeacherModule> modules;
  final ValueChanged<String> onOpen;
  final Future<Map<String,dynamic>> Function(String,AnalyticsPeriod)? analyticsLoader;
  final bool testMode,force,tenantMode;
  @override State<_TeacherHome> createState()=>_TeacherHomeState();
}
class _TeacherHomeState extends State<_TeacherHome>{
  AnalyticsPeriod _period=AnalyticsPeriod.current(scope:AnalyticsScope.all);
  Future<Map<String,dynamic>>? _academic,_salary;
  bool _has(String id)=>widget.modules.any((m)=>m.id==id);
  Future<Map<String,dynamic>> _load(String section,{bool force=false}){
    final period=_period;
    if(widget.tenantMode&&widget.analyticsLoader==null)return Future.error(StateError('School overview unavailable.'));
    return (widget.analyticsLoader?.call(section,period)??SchoolDownloads.instance.portalOverview('teacher',
      '$section/${period.scope.name}/${period.year}/${period.month}',
      ()=>TeacherPortalRepository().loadForPeriod(section,period),
      freshness:Duration(minutes:section=='analytics'?60:15),force:force)).timeout(const Duration(seconds:40));
  }
  void _reload({bool force=false}){_academic=_has('analytics')?_load('analytics',force:force):null;_salary=_has('salary')?_load('salary',force:force):null;}
  @override void initState(){super.initState();_reload(force:widget.force);}
  Widget _heading(String title)=>Padding(padding:const EdgeInsets.only(top:18,bottom:8),child:Text(title,style:Theme.of(context).textTheme.titleLarge));
  Widget _metric(String title,String value,IconData icon,Color color,{VoidCallback? open})=>SizedBox(width:210,child:Card(
    color:Theme.of(context).colorScheme.surface,shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(12),side:BorderSide(color:color.withValues(alpha:.55))),
    child:InkWell(onTap:open,borderRadius:BorderRadius.circular(12),child:Padding(padding:const EdgeInsets.all(14),child:Column(
      crossAxisAlignment:CrossAxisAlignment.start,children:[Icon(icon,color:color),const SizedBox(height:8),
        Text(value,style:Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight:FontWeight.w700,color:color)),
        Text(title,style:Theme.of(context).textTheme.bodySmall)])))));
  Widget _report(Future<Map<String,dynamic>>? future,Widget Function(Map<String,dynamic>) builder){
    if(future==null)return const SizedBox.shrink();
    return FutureBuilder<Map<String,dynamic>>(future:future,builder:(context,s){
      if(s.connectionState!=ConnectionState.done)return const LinearProgressIndicator();
      if(s.hasError)return _TeacherMessage(message:schoolErrorMessage(s.error!),icon:Icons.cloud_off_outlined);
      final data=s.data??{};
      return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        if(data['cachedOverviewAt'] is int)Text('Saved overview · '+DateTime.fromMillisecondsSinceEpoch(data['cachedOverviewAt'] as int).toLocal().toString().substring(0,16)+' · Refresh overview for current data.',style:Theme.of(context).textTheme.bodySmall),
        builder(data),
      ]);
    });
  }
  num _amount(Map row,String key)=>row[key] is num?row[key] as num:0;
  String _money(num minor)=>'PKR '+(minor/100).toStringAsFixed(2);
  @override Widget build(BuildContext context){
    final c=Theme.of(context).colorScheme;
    return ListView(key:const Key('teacher_dashboard_scroll'),padding:const EdgeInsets.all(20),children:[
      Text('Welcome, '+widget.displayName,style:Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight:FontWeight.bold)),
      Text('Your teaching assignments, academic progress and personal records.',style:TextStyle(color:c.onSurfaceVariant)),
      if(!widget.testMode&&!widget.tenantMode)const ChangeRequestCard(role:'teacher'),
      _heading('Teaching overview'),
      StreamBuilder<List<TeacherAssignment>>(stream:widget.assignments,builder:(context,s){
        if(s.hasError)return _TeacherMessage(message:schoolErrorMessage(s.error!),icon:Icons.cloud_off_outlined);
        if(!s.hasData)return const LinearProgressIndicator();
        final list=s.data!.where((a)=>a.active).toList();
        return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          Wrap(spacing:8,runSpacing:8,children:[
            _metric('Assigned classes',list.map((a)=>a.classId).toSet().length.toString(),Icons.school_outlined,c.primary),
            _metric('Distinct subjects',list.map((a)=>a.subject).toSet().length.toString(),Icons.menu_book_outlined,c.tertiary),
            _metric('Teaching assignments',list.length.toString(),Icons.assignment_ind_outlined,c.secondary),
          ]),
          const SizedBox(height:8),
          if(list.isEmpty)const Text('No active teaching assignments.')
          else for(final a in list)Card(child:ListTile(dense:true,leading:const Icon(Icons.school_outlined),
            title:Text(a.className.isEmpty?a.classId:a.className),subtitle:Text(a.subject))),
        ]);
      }),
      if(_academic!=null||_salary!=null)...[
        _heading('Analytics · '+_period.label),
        AnalyticsPeriodSelector(value:_period,onChanged:(v){if(v!=_period)setState((){_period=v;_reload();});}),
      ],
      _report(_academic,(data){
        final avg=data['average'];
        final rows=data['rows'] is List?data['rows'] as List:const [];
        return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          Wrap(spacing:8,runSpacing:8,children:[
            _metric('Released papers',(data['released']??0).toString(),Icons.fact_check_outlined,c.primary,open:()=>widget.onOpen('analytics')),
            _metric('Awaiting review',(data['submitted']??0).toString(),Icons.pending_actions,c.tertiary,open:()=>widget.onOpen('analytics')),
            _metric('Average released score',avg is num?avg.toStringAsFixed(1)+'%':'Not available',Icons.insights,c.secondary,open:()=>widget.onOpen('analytics')),
          ]),
          const SizedBox(height:8),
          Card(child:Padding(padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Text('Released scores by class and subject',style:Theme.of(context).textTheme.titleMedium),
            if(rows.isEmpty)const Padding(padding:EdgeInsets.only(top:12),child:Text('No released scores for this period.')),
            for(final row in rows.whereType<Map>().take(12))...[
              const SizedBox(height:12),
              Row(children:[Expanded(child:Text((row['name']??'').toString())),Text(row['average'] is num?(row['average'] as num).toStringAsFixed(1)+'%':'—')]),
              const SizedBox(height:5),
              if(row['average'] is num)LinearProgressIndicator(value:((row['average'] as num)/100).clamp(0.0,1.0).toDouble()),
            ],
            if(rows.length>12)TextButton(onPressed:()=>widget.onOpen('analytics'),child:const Text('View all subjects')),
            if(data['truncated']==true||(data['skipped'] is num&&(data['skipped'] as num)>0))const Text('Some results were excluded or limited by record access.'),
            const SizedBox(height:8),const Text('Student outcomes, not a formal teacher evaluation.',style:TextStyle(fontSize:12)),
          ]))),
        ]);
      }),
      _report(_salary,(data){
        final rows=data['rows'] is List?(data['rows'] as List).whereType<Map>().toList():<Map>[];
        final billed=rows.fold<num>(0,(sum,row)=>sum+_amount(row,'amountMinor'));
        final paid=rows.fold<num>(0,(sum,row)=>sum+_amount(row,'paidMinor'));
        final due=rows.fold<num>(0,(sum,row)=>sum+(_amount(row,'amountMinor')-_amount(row,'paidMinor')).clamp(0,double.infinity));
        return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          _heading('My salary · '+_period.label),
          Wrap(spacing:8,runSpacing:8,children:[
            _metric('Salary billed',_money(billed),Icons.receipt_long,c.primary,open:()=>widget.onOpen('salary')),
            _metric('Salary paid',_money(paid),Icons.check_circle_outline,Colors.green.shade700,open:()=>widget.onOpen('salary')),
            _metric('Outstanding',_money(due),Icons.account_balance_wallet_outlined,c.error,open:()=>widget.onOpen('salary')),
          ]),
        ]);
      }),
      _heading('Teacher workspace'),
      Wrap(spacing:8,runSpacing:8,children:[
        for(final m in widget.modules)SizedBox(width:240,child:Card(child:ListTile(
          leading:Icon(m.icon,color:c.primary),title:Text(m.title),subtitle:Text(m.subtitle,maxLines:2,overflow:TextOverflow.ellipsis),
          onTap:()=>widget.onOpen(m.id)))),
      ]),
    ]);
  }
}

class _TeacherMessage extends StatelessWidget {
  const _TeacherMessage({required this.message, required this.icon});
  final String message;
  final IconData icon;
  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: Row(children: [
        Icon(icon, color: Theme.of(context).colorScheme.onSurfaceVariant),
        const SizedBox(width: 12),
        Expanded(child: Text(message, style: const TextStyle(fontSize: 12))),
      ]),
    ),
  );
}

class TeacherClassworkPage extends StatefulWidget {
  const TeacherClassworkPage({super.key, required this.staffId, required this.kind,this.member});
  final TenantTeacherClasswork? member;
  final String staffId;
  final String kind;
  @override
  State<TeacherClassworkPage> createState() => _TeacherClassworkPageState();
}

class _TeacherClassworkPageState extends State<TeacherClassworkPage> {
  late Stream<List<TeacherAssignment>> _assignments = widget.member?.assignments().asStream()??StaffRepository().watchAssignmentsForStaff(widget.staffId);
  late final TenantOfflineClasswork? _offline=widget.member!=null&&TenantOfflineClasswork.enabled&&OfflineAttendance.supported?TenantOfflineClasswork(member:widget.member!):null;
  bool _downloaded=false,_syncing=false;
  int _pendingRegisters=0;
  late Stream<List<({String id,Map<String,dynamic> data})>> _offlineWork=_records();
  Stream<List<({String id,Map<String,dynamic> data})>> _records(){
    if(widget.member==null)return OfflineAttendance.watchTeacherAssessments(widget.staffId,'classwork').map((rows)=>rows.map((r)=>(id:r.id,data:r.data)).toList());
    return _loadMember().asStream();
  }
  Future<List<({String id,Map<String,dynamic> data})>> _loadMember()async{
    final service=_offline;
    if(service==null)return widget.member!.items();
    final list=await service.listForDisplay();
    final pending=await service.pendingCount();
    _downloaded=list.offline;_pendingRegisters=pending;
    return list.items.map((row)=>(id:row['id'] as String,data:row)).toList();
  }
  void _refreshMember(){if(widget.member!=null&&mounted)setState((){_assignments=widget.member!.assignments().asStream();_offlineWork=_records();});}
  Future<void> _syncList()async{
    final service=_offline;
    if(service==null||_syncing)return;
    setState(()=>_syncing=true);
    try{
      final count=await service.syncPending();
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('$count queued mark(s) confirmed.')));
    }catch(error){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Unsent marks retained. ${schoolErrorMessage(error)}')));
    }finally{
      if(mounted){setState(()=>_syncing=false);_refreshMember();}
    }
  }
  Future<void> _openScores(String id,Map<String,dynamic> data)async{
    if(_syncing||widget.member!=null&&FirebaseAuth.instance.currentUser?.uid!=widget.member!.accountUid)return;
    await Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>ClassworkScoresPage(workId:id,work:data,role:'teacher',member:widget.member,offline:_offline)));
    _refreshMember();
  }
  String get _title => widget.kind == 'homework' ? 'Homework' : widget.kind=='activity'?'Other activities':'Assignments';

  Future<void> _create(List<TeacherAssignment> assignments) async {
    if (assignments.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Ask the school owner to assign you to a class and subject first.')));
      return;
    }
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _ClassworkEditor(
        kind: widget.kind,
        assignments: assignments,member:widget.member,
        onSave: (assignment, title, instructions, dueDate, coverage) async {
          final user = FirebaseAuth.instance.currentUser;
          if (user == null) throw StateError('Sign in again to continue.');
          if(widget.member!=null){await widget.member!.request('classworkCreate',{'assignmentId':assignment.id,'title':title,'instructions':instructions,'dueDate':dueDate,'syllabusCoverage':coverage,'kind':widget.kind});return;}
          await ExaminationRepository().createAssignment(assignment:assignment,title:title,
            instructions:instructions,dueDate:DateTime.parse(dueDate),syllabusCoverage:coverage,kind:widget.kind,role:'teacher');
        },
      ),
    );
    if (saved == true && mounted) {
      _refreshMember();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$_title created.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null||widget.member!=null&&user.uid!=widget.member!.accountUid) return const Scaffold(body: Center(child: Text('Sign in again.')));
    return Scaffold(
      appBar: AppBar(title: Text(_title,
        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),actions:[if(_offline!=null)IconButton(onPressed:_syncing?null:_syncList,icon:const Icon(Icons.cloud_sync_outlined),tooltip:'Synchronize queued marks'),if(widget.member!=null)IconButton(onPressed:_syncing?null:_refreshMember,icon:const Icon(Icons.refresh),tooltip:'Refresh classwork')]),
      floatingActionButton: StreamBuilder<List<TeacherAssignment>>(
        stream: _assignments,
        builder: (context, snapshot) => FloatingActionButton.extended(
          onPressed: snapshot.hasData&&snapshot.connectionState!=ConnectionState.waiting&&!_syncing ? () => _create(snapshot.data!) : null,
          icon: const Icon(Icons.add),
          label: Text('New ${widget.kind}'),
        ),
      ),
      body: StreamBuilder<List<({String id,Map<String,dynamic> data})>>(
        stream: _offlineWork,
        builder: (context, snapshot) {
          if (snapshot.hasError) return _TeacherMessage(
            message: schoolErrorMessage(snapshot.error!), icon: Icons.cloud_off_outlined);
          if (snapshot.connectionState==ConnectionState.waiting||!snapshot.hasData) return const _TeacherMessage(
            message: 'Loading your classwork…', icon: Icons.hourglass_top_rounded);
          final docs = snapshot.data!
              .where((doc) => doc.data['kind'] == widget.kind &&
                  doc.data['active'] != false)
              .toList()
            ..sort((a, b) {
              final at = a.data['createdAt'];
              final bt = b.data['createdAt'];
              if (at is Timestamp && bt is Timestamp) return bt.compareTo(at);
              return 0;
            });
          if (docs.isEmpty&&_offline==null) return _TeacherMessage(
            message: 'No ${widget.kind} created yet. Use the button to add one for an assigned class.',
            icon: Icons.assignment_outlined);
          return ListView.builder(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 88),
            itemCount: docs.length+(_offline==null?0:1),
            itemBuilder: (context, index) {
              if(_offline!=null&&index==0)return Card(child:ListTile(
                leading:Icon(_downloaded?Icons.cloud_off_outlined:Icons.download_done),
                title:Text(_downloaded?'Downloaded classwork · offline':'Classwork available for download'),
                subtitle:Text('$_pendingRegisters register(s) awaiting upload across classwork. Open a marks register online once before working offline.'),
                trailing:IconButton(tooltip:'Sync saved marks',onPressed:_syncing?null:_syncList,icon:const Icon(Icons.cloud_sync_outlined)),
              ));
              final doc=docs[index-(_offline==null?0:1)];
              final data = doc.data;
              return Card(
                margin: const EdgeInsets.only(bottom: 9),
                child: ListTile(
                  leading: CircleAvatar(child: Icon(widget.kind == 'homework'
                      ? Icons.menu_book_outlined : Icons.assignment_outlined)),
                  title: Text((data['title'] as String?) ?? '',
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                  subtitle: Text(
                    '${data['className'] ?? data['classId']} • ${data['subject']}\nDue: ${data['dueDate'] ?? 'Not set'}',
                    style: const TextStyle(fontSize: 11)),
                  isThreeLine: true,
                  trailing:Wrap(spacing:0,children:[IconButton(tooltip:'Record student marks',icon:const Icon(Icons.fact_check_outlined),onPressed:_syncing?null:()=>_openScores(doc.id,data)),if(widget.member==null)IconButton(tooltip:'Request edit or archive',icon:const Icon(Icons.edit_note),onPressed:()=>requestSchoolCorrection(context,path:'classwork/'+doc.id,data:data))]),
                  onTap: () => showModalBottomSheet<void>(
                    context: context,
                    showDragHandle: true,
                    builder: (_) => Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text((data['title'] as String?) ?? '',
                            style: Theme.of(context).textTheme.titleMedium),
                          const SizedBox(height: 10),
                          Text((data['instructions'] as String?) ?? 'No instructions.'),
                          if(data['syllabusCoverage'] is String)Text('Syllabus: '+data['syllabusCoverage'].toString()),
                          const SizedBox(height: 10),
                          Text('Due: ${data['dueDate'] ?? 'Not set'}',
                            style: const TextStyle(fontSize: 12)),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class _ClassworkEditor extends StatefulWidget {
  const _ClassworkEditor({required this.kind, required this.assignments, required this.onSave,this.member});
  final TenantTeacherClasswork? member;
  final String kind;
  final List<TeacherAssignment> assignments;
  final Future<void> Function(
    TeacherAssignment assignment, String title, String instructions, String dueDate, String coverage,
  ) onSave;
  @override
  State<_ClassworkEditor> createState() => _ClassworkEditorState();
}

class _ClassworkEditorState extends State<_ClassworkEditor> {
  final _form = GlobalKey<FormState>();
  final _title = TextEditingController();
  final _instructions = TextEditingController();
  late String _assignmentId = widget.assignments.first.id;
  DateTime _dueDate = DateTime.now().add(const Duration(days: 7));
  String _coverage='';
  bool _saving = false;
  String? _error;

  @override
  void dispose() { _title.dispose(); _instructions.dispose(); super.dispose(); }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    TeacherAssignment? assignment;
    for (final item in widget.assignments) {
      if (item.id == _assignmentId) assignment = item;
    }
    if (assignment == null) return;
    setState(() { _saving = true; _error = null; });
    try {
      await widget.onSave(
        assignment, _title.text.trim(), _instructions.text.trim(),
        '${_dueDate.year.toString().padLeft(4, '0')}-'
        '${_dueDate.month.toString().padLeft(2, '0')}-'
        '${_dueDate.day.toString().padLeft(2, '0')}', _coverage,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) setState(() => _error = schoolErrorMessage(error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text('New ${widget.kind}', style: const TextStyle(fontSize: 16)),
    content: SizedBox(
      width: 420,
      child: Form(
        key: _form,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          DropdownButtonFormField<String>(
            initialValue: _assignmentId,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Assigned class & subject'),
            items: widget.assignments.map((item) => DropdownMenuItem(
              value: item.id,
              child: Text('${item.className.isEmpty ? item.classId : item.className} • ${item.subject}',
                overflow: TextOverflow.ellipsis),
            )).toList(),
            onChanged: _saving ? null : (value) {
              if (value != null) setState(() { _assignmentId = value; _coverage=''; });
            },
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _title, maxLength: 100,
            decoration: const InputDecoration(labelText: 'Title *'),
            validator: (value) => value == null || value.trim().isEmpty
                ? 'Enter a title' : null,
          ),
          TextFormField(
            controller: _instructions, maxLength: 1000, maxLines: 4,
            decoration: const InputDecoration(labelText: 'Instructions'),
          ),
          const SizedBox(height: 12),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Due date', style: TextStyle(fontSize: 12)),
            subtitle: Text('${_dueDate.year}-${_dueDate.month.toString().padLeft(2, '0')}-${_dueDate.day.toString().padLeft(2, '0')}'),
            trailing: const Icon(Icons.calendar_month_outlined),
            onTap: _saving ? null : () async {
              final picked = await showDatePicker(
                context: context, initialDate: _dueDate,
                firstDate: DateTime.now().subtract(const Duration(days: 365)),
                lastDate: DateTime.now().add(const Duration(days: 730)),
              );
              if (picked != null && mounted) setState(() => _dueDate = picked);
            },
          ),
          OutlinedButton.icon(onPressed:_saving?null:()async{
            final result=await pickSyllabusCoverage(context,widget.assignments.firstWhere((a)=>a.id==_assignmentId),_dueDate,loader:widget.member==null?null:()=>widget.member!.topics(_assignmentId,examDateKey(_dueDate)));
            if(result!=null&&mounted)setState(()=>_coverage=result);
          },icon:const Icon(Icons.menu_book_outlined),label:Text(_coverage.isEmpty?'Select syllabus coverage':'Change syllabus coverage')),
          if(_coverage.isNotEmpty)Text(_coverage),
          if (_error != null) Text(_error!, style: TextStyle(
            fontSize: 12, color: Theme.of(context).colorScheme.error)),
        ]),
      ),
    ),
    actions: [
      TextButton(onPressed: _saving ? null : () => Navigator.pop(context, false),
        child: const Text('Cancel')),
      FilledButton(onPressed: _saving ? null : _save,
        child: Text(_saving ? 'Saving…' : 'Create')),
    ],
  );
}

