import '../data/examination_repository.dart';
import '../data/analytics_period.dart';
import 'analytics_period_selector.dart';
import 'dart:async';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'owner_analytics.dart';
import 'owner_overview.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'school_keyboard_shortcuts.dart';

import '../data/school_repository.dart';
import '../data/exam_paper.dart';
import '../data/finance_repository.dart';
import '../data/school_report_batch.dart';
import '../data/dashboard_live_cache.dart';
import '../data/school_user_service.dart';
import 'message_notifications.dart';
import 'school_settings_page.dart';
import 'school_cached_module.dart';
import 'school_data_admin_page.dart';
import 'ai_configuration_page.dart';
import 'school_automation_page.dart';
import 'notification_diagnostics_page.dart';
import 'leave_management_page.dart';
import 'staff_attendance_page.dart';
import 'school_messages_page.dart';
import 'backup_export_page.dart';
import 'classes_page.dart';
import 'students_page.dart';
import 'student_exit_page.dart';
import 'alumni_page.dart';
import 'library_page.dart';
import 'student_discipline_page.dart';
import 'attendance_page.dart';
import 'staff_page.dart';
import 'examinations_page.dart';
import 'exam_term_overview.dart';
import 'global_search_page.dart';
import 'users_page.dart';
import 'finance_page.dart';
import 'finance_analytics_tab.dart';
import 'inventory_page.dart';
import 'student_documents_page.dart';
import 'syllabus_page.dart';
import 'syllabus_analytics.dart';

class OwnerDashboard extends StatefulWidget {
  const OwnerDashboard({
    super.key,
    required this.displayName,
    this.role = 'owner',
    this.summaryLoader,
    this.financePreview,
    this.moduleBuilder,
    this.financeRepository,
    this.permissions=const {},
    this.tenantSchoolName,
    this.tenantModuleBuilder,
    this.tenantModuleIndices=const {},
  });

  final String displayName;
  final String? tenantSchoolName;
  final Set<int> tenantModuleIndices;
  final Widget Function(int index,int tab,String filter,bool action,String financeAction)? tenantModuleBuilder;
  bool get tenantMode=>tenantSchoolName!=null;
  final String role;
  final Map<String,bool> permissions;
  final FinanceRepository? financeRepository;
  bool get examAccess=>role=='owner'||role=='it_admin'||schoolPermission(permissions,'principal_exams');
  bool get messageAccess=>!tenantMode&&(role=='owner'||schoolPermission(permissions,'messages'));
  bool get messageAdmin=>!tenantMode&&(role=='owner'||role=='principal');
  // Optional sources make navigation and scrolling testable without Firebase.
  final Future<SchoolSummary> Function()? summaryLoader;
  final Widget? financePreview;
  final Widget Function(int index)? moduleBuilder;

  @override
  State<OwnerDashboard> createState() => _OwnerDashboardState();
}

class _OwnerDashboardState extends State<OwnerDashboard> {
  SchoolRepository? _repository;
  Future<SchoolSummary> _loadSummary() =>
      widget.summaryLoader?.call() ??
      (_repository ??= SchoolRepository()).loadSummary();
  late Future<SchoolSummary> _summary = _loadSummary();
  int _financeRevision = 0;
  DashboardLiveCache? _liveCache;
  late final _reportBatch=SchoolReportBatch(liveCache:_liveCache);
  Map<String,int> _sectionRevisions=const {};
  final _pendingSections=<String>{};
  Timer? _fallbackTimer;
  void _dashboardDelta(Set<String> sections){
    if(!mounted)return;
    _pendingSections.addAll(sections);
    if(_selected!=-1)return;
    _applyDashboardDelta();
  }
  void _applyDashboardDelta(){
    if(!mounted||_pendingSections.isEmpty)return;
    final sections=Set<String>.of(_pendingSections);_pendingSections.clear();
    _reportBatch.invalidateSections(sections);
    setState((){
      _sectionRevisions={..._sectionRevisions,for(final s in sections)s:(_sectionRevisions[s]??0)+1};
      if(sections.contains('finance'))_financeRevision++;
    });
  }
  void _changePeriod(AnalyticsPeriod period){
    if(period==_dashboardPeriod)return;
    _pendingSections.clear();_liveCache?.reset();_reportBatch.invalidate();
    setState((){
      _dashboardPeriod=period;
      _sectionRevisions={..._sectionRevisions,'academic':(_sectionRevisions['academic']??0)+1};
    });
  }
  bool _summaryDirty=false,_financeDirty=false;
  int _pendingModuleExits=0;
  late AnalyticsPeriod _dashboardPeriod=AnalyticsPeriod.current();
  final _navigator = GlobalKey<NavigatorState>();
  final _routeTracker=_DashboardRouteTracker();
  bool _routeSyncScheduled=false;
  Map<String,String> _shortcuts=Map.of(defaultSchoolShortcuts);
  Timer? _shortcutTimer;
  String? _shortcutPrefix;
  Route<dynamic>? _shortcutRoute;
  bool _shortcutSettingsOpen=false;
  bool _keyboardBackPending=false;
  bool _shortcutsTouched=false;
  final _scaffold = GlobalKey<ScaffoldState>();
  int _selected = -1;
  int _navigationRevision = 0;
  final _dashboardChanges = ValueNotifier<int>(0);
  final _sidebarHovered = ValueNotifier<bool>(false);
  Timer? _hoverExitTimer;
  bool _expandOnHover = true;
  final _communicationActionsKey=GlobalKey();
  bool _floatingToolsExpanded=false,_floatingToolsFrozen=false,_floatingToolsTouched=false;
  Alignment _floatingToolsAlignment=const Alignment(1,.65);
  Future<void> _floatingPreferenceWrites=Future.value();

  String _floatingPreferenceKey(String uid)=>'school.desktop.quickActions.v1.$uid';

  Future<void> _restoreFloatingTools()async{
    final uid=FirebaseAuth.instance.currentUser?.uid;
    if(uid==null)return;
    try{
      final prefs=await SharedPreferences.getInstance();
      final saved=prefs.getStringList(_floatingPreferenceKey(uid));
      if(!mounted||_floatingToolsTouched||FirebaseAuth.instance.currentUser?.uid!=uid||saved==null||saved.length!=3)return;
      final x=double.tryParse(saved[1]),y=double.tryParse(saved[2]);
      if(x==null||y==null||!x.isFinite||!y.isFinite)return;
      _setNavigationState((){
        _floatingToolsAlignment=Alignment(x.clamp(-1.0,1.0).toDouble(),y.clamp(-1.0,1.0).toDouble());
        _floatingToolsFrozen=saved[0]=='frozen';
        _floatingToolsExpanded=_floatingToolsFrozen;
      });
    }catch(_){/* A missing local preference must not block the dashboard. */}
  }
  void _saveFloatingTools(){
    if(!_canSave)return;
    final uid=FirebaseAuth.instance.currentUser?.uid;
    if(uid==null)return;
    final saved=[_floatingToolsFrozen?'frozen':'movable',_floatingToolsAlignment.x.toString(),_floatingToolsAlignment.y.toString()];
    _floatingPreferenceWrites=_floatingPreferenceWrites.then((_)async{
      try{
        final prefs=await SharedPreferences.getInstance();
        if(FirebaseAuth.instance.currentUser?.uid!=uid)return;
        final ok=await prefs.setStringList(_floatingPreferenceKey(uid),saved);
        if(!ok)throw StateError('Preference write failed.');
      }catch(_){
        if(mounted&&FirebaseAuth.instance.currentUser?.uid==uid)ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content:Text('Quick actions updated for this session; the local preference could not be saved.')));
      }
    });
  }
  void _toggleFloatingFreeze(){
    _setNavigationState((){
      _floatingToolsTouched=true;
      _floatingToolsFrozen=!_floatingToolsFrozen;
      _floatingToolsExpanded=true;
    });
    _saveFloatingTools();
  }
  void _collapseFloatingTools(){
    if(mounted&&_floatingToolsExpanded&&!_floatingToolsFrozen)_setNavigationState(()=>_floatingToolsExpanded=false);
  }
  void _reloadDashboardFromMenu(){
    _collapseFloatingTools();
    final cache=_liveCache;
    if(cache==null){_refresh();return;}
    cache.reset(forceRefresh:true);
    _reportBatch.invalidate(livePeriod:_dashboardPeriod);
    _dashboardDelta({'finance','attendance','inventory','exams','academic'});
  }
  Widget _communicationActions({Axis axis=Axis.horizontal})=>Flex(
    direction:axis,key:_communicationActionsKey,mainAxisSize:MainAxisSize.min,children:[
      if(widget.summaryLoader==null)SchoolNoticeBell(onPressed:(){
        _collapseFloatingTools();unawaited(_openSchoolNotices());
      }),
      if(widget.messageAccess&&widget.summaryLoader==null)MessageNotificationBell(
        axis:axis,messageIcon:Icons.mark_chat_unread_outlined,admin:widget.messageAdmin,
        onOpenNotices:()async{_collapseFloatingTools();await _openSchoolNotices();},
        onOpenChat:(thread){_collapseFloatingTools();return _showPage(7,SchoolMessagesPage(
          admin:widget.messageAdmin,threadUid:widget.messageAdmin?thread:null));}),
    ]);
  Widget _floatingDesktopTools()=>LayoutBuilder(builder:(context,limits){
    // The normalized position remains valid when the window is resized.
    // A transparent material provides ink responses without a toolbar surface.
    final width=limits.maxWidth,height=limits.maxHeight;
    return Padding(padding:const EdgeInsets.all(12),child:Align(
      alignment:_floatingToolsAlignment,
      child:Material(
        key:const Key('desktop_floating_tools'),type:MaterialType.transparency,
        child:IconButtonTheme(
          data:IconButtonThemeData(style:IconButton.styleFrom(
            foregroundColor:_colors.onSurface,minimumSize:const Size(40,40),
            padding:const EdgeInsets.all(8),tapTargetSize:MaterialTapTargetSize.shrinkWrap)),
          child:Column(mainAxisSize:MainAxisSize.min,children:[
            // Keep listeners mounted when closed. Scroll in short desktop
            // windows rather than overflowing or hiding the unfreeze button.
            Flexible(fit:FlexFit.loose,child:Offstage(
              offstage:!_floatingToolsExpanded,
              child:SingleChildScrollView(child:Column(
                key:const Key('desktop_floating_actions'),
                mainAxisSize:MainAxisSize.min,children:[
                _communicationActions(axis:Axis.vertical),
                IconButton(tooltip:'Appearance and dashboard settings',
                  onPressed:(){_collapseFloatingTools();_settings();},icon:const Icon(Icons.settings_outlined)),
                IconButton(tooltip:'Reload dashboard cache',
                  onPressed:_reloadDashboardFromMenu,icon:const Icon(Icons.refresh_rounded)),
              ])),
            )),
            if(_floatingToolsExpanded)IconButton(
              key:const Key('desktop_floating_freeze'),
              tooltip:_floatingToolsFrozen?'Unfreeze quick actions':'Freeze quick actions',
              onPressed:_toggleFloatingFreeze,
              icon:Icon(_floatingToolsFrozen?Icons.push_pin:Icons.push_pin_outlined,
                color:_floatingToolsFrozen?_colors.primary:null)),
            GestureDetector(
              key:const Key('desktop_floating_drag_handle'),
              onPanUpdate:_floatingToolsFrozen?null:(event)=>_setNavigationState((){
                _floatingToolsTouched=true;
                final dx=2*event.delta.dx/(width-72).clamp(1.0,double.infinity);
                final dy=2*event.delta.dy/(height-72).clamp(1.0,double.infinity);
                _floatingToolsAlignment=Alignment(
                  (_floatingToolsAlignment.x+dx).clamp(-1.0,1.0).toDouble(),
                  (_floatingToolsAlignment.y+dy).clamp(-1.0,1.0).toDouble());
              }),
              onPanEnd:_floatingToolsFrozen?null:(_)=>_saveFloatingTools(),
              child:MouseRegion(cursor:_floatingToolsFrozen?SystemMouseCursors.basic:SystemMouseCursors.grab,child:IconButton(
                key:const Key('desktop_floating_tools_toggle'),
                tooltip:_floatingToolsFrozen?'Quick actions frozen':_floatingToolsExpanded?'Collapse quick actions':'Expand quick actions',
                onPressed:_floatingToolsFrozen?null:()=>_setNavigationState((){
                  _floatingToolsTouched=true;
                  _floatingToolsExpanded=!_floatingToolsExpanded;
                }),
                icon:Icon(_floatingToolsFrozen?Icons.lock_outline:_floatingToolsExpanded?Icons.close:Icons.more_vert))),
            ),
          ]),
        ),
      ),
    ));
  });


  void _hoverEnter() {
    _hoverExitTimer?.cancel();
    if (_expandOnHover && !_pinned) _sidebarHovered.value = true;
  }

  void _hoverExit() {
    _hoverExitTimer?.cancel();
    _hoverExitTimer = Timer(const Duration(milliseconds: 160), () {
      if (mounted) _sidebarHovered.value = false;
    });
  }

  void _resetHover() {
    _hoverExitTimer?.cancel();
    _sidebarHovered.value = false;
  }
  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    _dashboardChanges.value++;
  }
  // Selection changes should not rebuild the hidden dashboard route.
  // Route state, not the completion order of async push/pop futures, owns
  // the selected module. Search closes before it opens its chosen target.
  void _scheduleRouteSync(){
    if(!mounted||_routeSyncScheduled)return;
    _routeSyncScheduled=true;
    WidgetsBinding.instance.addPostFrameCallback((_){
      _routeSyncScheduled=false;
      if(!mounted)return;
      final route=_routeTracker.top;
      if(route==null)return;
      final name=route.settings.name;
      final index=route.isFirst||name=='/dashboard'
        ?-1
        :name!=null&&name.startsWith('/school-module/')
          ?int.tryParse(name.substring('/school-module/'.length))
          :null;
      if(index!=null&&index!=_selected)_setNavigationState(()=>_selected=index);
      if(index==-1&&_liveCache!=null){
        _summaryDirty=false;_financeDirty=false;
        _liveCache!.flush();_applyDashboardDelta();
      }
      if(index==-1&&_pendingModuleExits==0&&(_summaryDirty||_financeDirty)){
        final summary=_summaryDirty,finance=_financeDirty;
        _refresh(summary:summary,finance:finance);
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }
  void _setNavigationState(VoidCallback fn)=>super.setState(fn);
  @override
  void dispose(){HardwareKeyboard.instance.removeHandler(_handleShortcut);_shortcutTimer?.cancel();_hoverExitTimer?.cancel();_sidebarHovered.dispose();_dashboardChanges.dispose();_fallbackTimer?.cancel();_liveCache?.dispose();_reportBatch.dispose();super.dispose();}
  bool _pinned = true;
  bool _slideshow = true;
  bool _savingPreferences = false;
  bool _preferencesTouched = false;

  bool get _itAdmin => widget.role == 'it_admin';
  bool get _operator => widget.role == 'owner' || _itAdmin;
  String get _moduleRole => _itAdmin ? 'owner' : widget.role;
  bool get _realOwner => widget.role == 'owner' && widget.summaryLoader == null;
  bool get _canSave => widget.summaryLoader == null;
  ColorScheme get _colors => Theme.of(context).colorScheme;

  @override
  void initState() {
    super.initState();
    _routeTracker.onTopChanged=_scheduleRouteSync;
    HardwareKeyboard.instance.addHandler(_handleShortcut);
    if (_canSave){
      unawaited(_loadDashboardPreferences());
      unawaited(_restoreFloatingTools());
    }
    if(_realOwner&&widget.financeRepository==null&&widget.financePreview==null){
      _liveCache=DashboardLiveCache(onChanged:_dashboardDelta)..start();
    }else if(widget.summaryLoader==null){
      // Other roles retain the existing access-scoped report loaders.
      _fallbackTimer=Timer.periodic(const Duration(minutes:5),(_){
        if(mounted&&_selected==-1)_refresh(finance:false);
      });
    }
  }

  DocumentReference<Map<String, dynamic>>? _preferences() {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    return uid == null ? null :
      FirebaseFirestore.instance.collection('finance_dashboard_preferences').doc(uid);
  }

  Future<void> _loadDashboardPreferences() async {
    try {
      final ref = _preferences();
      if (ref == null) return;
      final data = (await ref.get()).data();
      if (!mounted || data == null) return;
      setState(() {
        if(!_shortcutsTouched&&widget.role=='owner'&&data['keyboardShortcuts'] is Map){
          final saved=data['keyboardShortcuts'] as Map;
          _shortcuts={};
          final used=<String>{};
          for(final entry in saved.entries){
            final value=entry.value is String?normalizeSchoolShortcut(entry.value as String):null;
            if(entry.key is String&&value!=null&&used.add(value))_shortcuts[entry.key as String]=value;
          }
        }
        if(_preferencesTouched)return;
        _pinned = data['navigationPinned'] != false;
        _expandOnHover = data['navigationExpandOnHover'] != false;
        _slideshow = data['dashboardCarouselAutoplay'] != false;
      });
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Dashboard preferences could not be loaded.')));
    }
  }

  Future<void> _setPreferences({bool? pinned, bool? slideshow, bool? expandOnHover}) async {
    if (_savingPreferences) return;
    if (pinned != null || expandOnHover != null) _resetHover();
    setState(() {
      _preferencesTouched = true;
      _pinned = pinned ?? _pinned;
      _expandOnHover = expandOnHover ?? _expandOnHover;
      _slideshow = slideshow ?? _slideshow;
      _savingPreferences = _canSave;
    });
    if (!_canSave) return;
    try {
      final ref = _preferences();
      if (ref == null) throw StateError('Sign in again.');
      await FirebaseFirestore.instance.runTransaction((tx) async {
        final previous = (await tx.get(ref)).data();
        tx.set(ref, {
          if (previous == null) ...{
            'uid': ref.id,
            'visibleCards': ['credit', 'debit', 'net', 'fees'],
            'rotate': false,
          },
          'navigationPinned': _pinned,
          'navigationExpandOnHover': _expandOnHover,
          'schoolSlideshow': _slideshow,
          'dashboardCarouselAutoplay': _slideshow,
          'updatedAt': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));
      });
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Changed for this session; preferences could not be saved.')));
    } finally {
      if (mounted) setState(() => _savingPreferences = false);
    }
  }

  void _home() {
    final revision=++_navigationRevision;
    _navigator.currentState?.popUntil((route) => route.isFirst);
    WidgetsBinding.instance.addPostFrameCallback((_){
      if(!mounted||revision!=_navigationRevision||_selected==-1)return;
      _setNavigationState(()=>_selected=-1);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  List<SchoolNavigationTarget> get _targets {
    final allowed=_shownModules.where((m)=>m.available).toSet();
    final result=<SchoolNavigationTarget>[];
    void add(String id,String title,String section,String kind,VoidCallback open,{String keywords=''}) {
      result.add(SchoolNavigationTarget(id,title,section,kind,open,keywords:keywords,shortcut:_shortcuts[id]??''));
    }
    void sub(int index,String id,String title,String kind,{int tab=0,String filter='term',bool action=false,String financeAction='',String keywords=''}) {
      if(!allowed.contains(_modules[index]))return;
      if(widget.tenantMode&&index==0&&['library','alumni','discipline','exit'].contains(filter))return;
      add(id,title,_modules[index].title,kind,()=>unawaited(_openModule(index,tab:tab,filter:filter,action:action,financeAction:financeAction,preserve:true)),keywords:keywords);
    }
    add('dashboard','Dashboard','Dashboard','Screens',()=>unawaited(_safeHome()));
    add('search','Global search','Dashboard','Screens',_search,keywords:'find command palette');
    add('settings','Dashboard settings','Settings','Screens',_settings);
    // Keep the original search/shortcut ID so saved owner shortcuts still work.
    if(widget.role=='owner'&&!widget.tenantMode)add('module.12','Backup & Export','Settings','Screens',_openBackupSettings,keywords:'backup export JSON Excel CSV database download');
    if(!_itAdmin&&!widget.tenantMode)add('settings.storageSync','Storage & synchronization','Settings','Screens',()=>unawaited(_showPage(-3,const SchoolSyncSettingsPage(),preserve:true)),keywords:'offline cache download history retention sync storage');
    if(widget.messageAdmin)add('school.notices','School notifications','Dashboard','Screens',()=>unawaited(_openSchoolNotices()),keywords:'alerts pending finance salary attendance marks inventory approvals');
    if(widget.messageAdmin){
      add('teacher.leave','Staff leave requests','Leave requests','Tabs',()=>unawaited(_showPage(-5,const LeaveManagementPage(initialTab:1),preserve:true)),keywords:'staff absence teacher leave approve reject substitution');
      add('leave.requests','Student leave requests','Leave requests','Tabs',()=>unawaited(_showPage(-5,const LeaveManagementPage(),preserve:true)),keywords:'parent leave approve reject');
      add('staff.attendance','Staff attendance','Staff','Screens',()=>unawaited(_showPage(-8,const StaffAttendancePage(),preserve:true)),keywords:'teacher staff daily register present absent late leave');
      add('staff.attendance.analytics','Staff attendance analytics','Staff attendance','Tabs',()=>unawaited(_showPage(-8,const StaffAttendancePage(initialTab:1),preserve:true)),keywords:'staff teacher attendance reports monthly yearly all time absence lateness statistics');
    }
    if(widget.role=='owner')add('shortcuts','Keyboard shortcuts','Settings','Screens',()=>unawaited(_openShortcutSettings()));
    for(final m in allowed){
      final index=_modules.indexOf(m);
      add('module.$index',m.title,m.title,'Screens',()=>unawaited(_openModule(index,preserve:true)),keywords:m.subtitle);
    }
    const finance=[
      ('Fee Setup','tuition transport monthly fee structure rates'),
      ('Generate Finance','generate monthly bills salary recurring expenses scheduler'),
      ('One-time Fees','certificate admission miscellaneous fee'),
      ('Collections','collect fee dues receipt payments outstanding balances'),
      ('Salary Setup','teacher payroll salary rates contract'),
      ('Pay Salary','salary payment unpaid salaries payroll receipt'),
      ('Expenses','recurring expense bills debit payment'),
      ('Analytics','cash flow credit debit ledger finance reports'),
      ('Quick Pay','student fee payment advance balance automatic allocation collect receipt'),
      ('Cashbook & transaction ledger','cashbook transaction ledger cash debit credit income expense salary fee name month year search'),
      ('Financial corrections','payment reversal refund correction approval audit receipt'),
      ('Financial reconciliation','daily cash closing opening balance cash in hand bank statement match reconciliation discrepancy'),
      ('Fee adjustments','scholarship sibling discount concession waiver approval fee reduction reversal parent letters'),
    ];
    for(var n=0;n<finance.length;n++)sub(3,'finance.$n',finance[n].$1,'Tabs',tab:n,keywords:finance[n].$2);
    if(_operator)sub(3,'action.tuition','Tuition fee setup','Actions',financeAction:'tuition');
    sub(3,'action.transport','Transport fee setup','Actions',financeAction:'transport');
    sub(3,'action.scheduler','Monthly finance scheduler','Actions',tab:1,financeAction:'scheduler');
    sub(3,'action.directExpense','Record direct expense','Actions',tab:6,financeAction:'directExpense');
    sub(3,'action.monthlyExpense','Monthly expense setup','Actions',tab:6,financeAction:'monthlyExpense');
    for(final status in ['all','active','graduated','withdrawn','dismissed','archived'])sub(0,'students.status.$status',status=='all'?'Student status register':(studentEnrollmentLabels[status]??status)+' students','Tabs',filter:'status:$status',keywords:'student enrollment status graduation withdrawal dismissal archive lifecycle');
    if(_operator)sub(0,'students.discipline','Discipline management','Tabs',filter:'discipline',keywords:'student behavioral history incident warning parent meeting corrective action dismissal discipline');
    if(['owner','principal'].contains(_moduleRole))sub(0,'students.library','Library management','Tabs',filter:'library',keywords:'books accession borrowing return overdue lost damaged library clearance');
    if(['owner','principal'].contains(_moduleRole))sub(0,'students.alumni','Alumni management','Tabs',filter:'alumni',keywords:'graduates graduation former students alumni historical results certificate verification');
    if(_operator)sub(0,'students.exit','Student exit clearance','Tabs',filter:'exit',keywords:'student graduation withdrawal dismissal clearance library property dues advance leaving certificate');
    if(_operator)sub(0,'students.promotion','Promotion','Tabs',filter:'promotion',keywords:'promote students enrollment class transfer');
    if(_moduleRole=='owner')sub(0,'students.yearClosing','Academic year closing','Tabs',filter:'yearClosing',keywords:'annual final results repeat class graduation next session rollover');
    sub(2,'attendance.0','Daily Register','Tabs',keywords:'mark attendance present absent');
    sub(2,'attendance.1','Reports & Analytics','Tabs',tab:1,keywords:'attendance history monthly reports');
    sub(11,'documents.files','Student files & invoices','Tabs',keywords:'documents center invoice ID cards certificates uploads');
    sub(11,'documents.studio','Document Studio','Actions',tab:6,keywords:'template designer custom document editor letterhead create print PDF shapes watermark Urdu English');
    sub(11,'documents.admission','Admission application form','Actions',tab:1,filter:'admission',keywords:'blank confidential new student application admission PDF');
    sub(11,'documents.profile','Student profile PDF','Actions',tab:1,filter:'profile',keywords:'student record profile print');
    sub(11,'documents.register','Class enrollment register','Actions',tab:2,filter:'register',keywords:'class student list roster blank register');
    if(_moduleRole=='owner')sub(11,'documents.history','Promotion history PDF','Actions',tab:2,filter:'history',keywords:'enrollment history promotion report');
    sub(11,'documents.verification','Student verification certificate','Actions',tab:3,filter:'verification',keywords:'bonafide enrollment confirmation certificate');
    sub(11,'documents.clearance','No-dues clearance form','Actions',tab:3,filter:'clearance',keywords:'clearance accounts fees manually verify');
    sub(11,'documents.leave','Student leave approval letter','Actions',tab:3,filter:'leave',keywords:'student leave approved letter');
    sub(11,'documents.meeting','Parent–teacher meeting notice','Actions',tab:3,filter:'meeting',keywords:'PTM invitation notice');
    sub(11,'documents.warning','Student warning letter','Actions',tab:3,filter:'warning',keywords:'discipline warning letter');
    sub(11,'documents.staff','Staff documents','Tabs',tab:4,keywords:'staff employment identity documents center');
    sub(11,'documents.staff.registration','Staff registration form','Actions',tab:4,filter:'registration',keywords:'employee application staff profile');
    sub(11,'documents.staff.appointment','Appointment letter','Actions',tab:4,filter:'appointment',keywords:'staff employment appointment');
    sub(11,'documents.staff.contract','Employment contract','Actions',tab:4,filter:'contract',keywords:'staff agreement contract handwritten electronic');
    sub(11,'documents.staff.experience','Experience certificate','Actions',tab:4,filter:'experience',keywords:'teacher work experience');
    sub(11,'documents.staff.verification','Employment verification letter','Actions',tab:4,filter:'verification',keywords:'staff employment verification');
    sub(11,'documents.staff.leave','Staff leave approval letter','Actions',tab:4,filter:'leave',keywords:'employee approved leave');
    sub(11,'documents.staff.resignation','Employee resignation letter','Actions',tab:4,filter:'resignation',keywords:'employee resignation');
    sub(11,'documents.staff.relieving','Relieving certificate','Actions',tab:4,filter:'relieving',keywords:'staff release');
    sub(11,'documents.staff.service','Staff service summary','Actions',tab:4,filter:'service',keywords:'employee service record');
    sub(11,'documents.finance.salary','Salary payment slips','Actions',tab:5,filter:'salary',keywords:'staff salary slip two copies payroll receipt');
    sub(11,'documents.finance.reminder','Outstanding fee reminder','Actions',tab:5,filter:'reminder',keywords:'parent fee reminder letter unpaid dues');
    sub(11,'documents.finance.clearance','Student financial clearance statement','Actions',tab:5,filter:'clearance',keywords:'fee balance no dues accounts');
    sub(11,'documents.finance.annual','Annual financial statement','Actions',tab:5,filter:'annual',keywords:'yearly financial report cash flow');
    sub(11,'documents.finance.cashbook','Cashbook PDF','Actions',tab:5,filter:'cashbook',keywords:'transaction ledger PDF export');
    sub(11,'documents.finance.concession','Fee concession approval letters','Actions',tab:5,filter:'concession',keywords:'fee discount approval parent letter');
    sub(5,'staff.0','Staff directory','Tabs');
    sub(5,'staff.1','Assignments','Tabs',tab:1,keywords:'assign teachers subjects classes');
    for(final item in const [('term','Term Exams'),('test','Class Tests'),('assignment','Assignments'),('homework','Homework'),('dmc','DMC'),('policy','Grade Policy')]){
      sub(4,'exams.${item.$1}',item.$2,'Tabs',filter:item.$1,keywords:'examinations papers marks results result card DMC grade policy');
    }
    if(canManageExamCentre(_moduleRole)){
      sub(4,'exams.marks_sheet','Marks Sheet','Tabs',filter:'marks_sheet',
        keywords:'marksheet mark sheet blank manual teacher marking register examination subject paper weightage grades print pdf');
      sub(4,'exams.exam_attendance','Exam Attendance','Tabs',filter:'exam_attendance',
        keywords:'exam attendance sheet examination attendance register invigilator presence absent signature print pdf');
      sub(4,'exams.roll_slips','Roll No. Slips','Tabs',filter:'roll_slips',
        keywords:'roll no slip roll number slip rollno rollno slips admit card admission ticket exam student photo print pdf');
    }
    // The paper creator is a distinct tab, not the assessment scheduler.
    // Use the same role check as the paper panel and the module permission.
    if(canCreateExamPaper(widget.role)){
      sub(4,'action.examPaper','Create Exam Paper','Actions',filter:'paper',
        keywords:'create paper question paper maker exam examination printable pdf generate prepare mathematics urdu question bank manual author');
    }
    for(final index in [9,10]){
      final tabs=index==9?const ['Sell','Stock','Purchases','Sales','Analytics']:const ['Sell','Stock','Purchases','Sales','Borrowed','Analytics'];
      for(var n=0;n<tabs.length;n++)sub(index,'inventory.$index.$n',tabs[n],'Tabs',tab:n,keywords:'inventory product sales stock profit');
    }
    if(widget.role=='owner'||widget.role=='principal'){
      sub(0,'action.admission','Add student','Actions',action:true,keywords:'new admission registration');
      sub(1,'action.class','Create class','Actions',action:true,keywords:'add section');
      sub(5,'action.staff','Add staff','Actions',action:true,keywords:'register teacher employee');
      sub(4,'action.exam','Create assessment','Actions',action:true,keywords:'schedule term examination date sheet');
      sub(4,'action.test','Create class test','Actions',filter:'test',action:true,keywords:'monthly test quiz assessment');
      sub(4,'action.assignment','Create assignment','Actions',filter:'assignment',action:true,keywords:'classwork assessment');
    }
    if(widget.role=='owner'){
      sub(8,'action.user','Create user account','Actions',action:true,keywords:'parent teacher login');
      for(final index in [9,10])sub(index,'action.product.$index','Add product','Actions',action:true,keywords:'inventory new stock');
    }
    return result;
  }

  Future<void> _safeHome()async{
    final nav=_navigator.currentState;
    if(nav==null)return;
    while(mounted&&nav.canPop()){
      final before=_routeTracker.top;
      if(!await nav.maybePop()||before==_routeTracker.top)return;
    }
  }
  void _search() {
    if(_selected==-2)return;
    // The search screen is not itself a search result; avoid recursive routes.
    unawaited(_showPage(-2,GlobalSearchPage(targets:_targets.where((t)=>t.id!='search').toList(),recordRole:widget.summaryLoader==null?widget.role:null,permissions:widget.permissions),preserve:true));
  }
  Future<void> _openShortcutSettings()async{
    if(widget.role!='owner'||_shortcutSettingsOpen)return;
    _shortcutSettingsOpen=true;
    _cancelShortcut();
    try{
      await _showPage(-5,SchoolShortcutSettings(targets:_targets,values:_shortcuts,onSave:_saveShortcuts),preserve:true);
    }finally{_shortcutSettingsOpen=false;}
  }
  Future<bool> _saveShortcuts(Map<String,String> values)async{
    if(widget.role!='owner'||!mounted)return false;
    final ids=_targets.map((t)=>t.id).toSet();
    final normalized=<String,String>{};
    for(final e in values.entries){
      final value=normalizeSchoolShortcut(e.value);
      if(ids.contains(e.key)&&value!=null&&!normalized.containsValue(value))normalized[e.key]=value;
    }
    try{
      if(_canSave){
        final ref=_preferences();
        if(ref==null)throw StateError('Sign in again.');
        await FirebaseFirestore.instance.runTransaction((tx)async{
          final previous=(await tx.get(ref)).data();
          tx.set(ref,{
            if(previous==null)...{'uid':ref.id,'visibleCards':['credit','debit','net','fees'],'rotate':false},
            'keyboardShortcuts':normalized,'updatedAt':FieldValue.serverTimestamp(),
          },SetOptions(merge:true));
        });
      }
      if(!mounted)return false;
      setState((){_shortcutsTouched=true;_shortcuts=normalized;});
      return true;
    }catch(_){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Could not save shortcuts. Please retry.')));
      return false;
    }
  }
  void _cancelShortcut(){_shortcutTimer?.cancel();_shortcutTimer=null;_shortcutPrefix=null;_shortcutRoute=null;}
  bool get _keyboardActive=>mounted&&widget.role=='owner'&&!_shortcutSettingsOpen&&
    (ModalRoute.of(context)?.isCurrent??true)&&_routeTracker.top is PageRoute;
  void _launchShortcut(String combination){
    if(!_keyboardActive)return;
    for(final target in _targets){
      if(_shortcuts[target.id]==combination){
        // Do not pop or discard a form/attendance register containing unsaved data.
        final route=_routeTracker.top;
        WidgetsBinding.instance.addPostFrameCallback((_) {if(_keyboardActive&&route==_routeTracker.top)target.open();});
        WidgetsBinding.instance.scheduleFrame();
        return;
      }
    }
  }
  bool get _keyboardBackActive{
    if(!mounted||!(ModalRoute.of(context)?.isCurrent??true)||_routeTracker.top is! PageRoute)return false;
    return MediaQuery.sizeOf(context).width>=900||
      const [TargetPlatform.windows,TargetPlatform.macOS,TargetPlatform.linux].contains(defaultTargetPlatform);
  }
  bool get _editingText{
    final focused=FocusManager.instance.primaryFocus?.context;
    if(focused==null||!focused.mounted)return false;
    return focused.widget is EditableText||focused.widget is TextField||
      focused.findAncestorWidgetOfExactType<EditableText>()!=null||
      focused.findAncestorWidgetOfExactType<TextField>()!=null;
  }
  bool _handleKeyboardBack(KeyEvent event){
    if(event is! KeyDownEvent||!_keyboardBackActive||_editingText)return false;
    final keyboard=HardwareKeyboard.instance;
    if(keyboard.isControlPressed||keyboard.isShiftPressed||keyboard.isAltPressed||keyboard.isMetaPressed)return false;
    final nav=_navigator.currentState;
    final route=_routeTracker.top;
    if(nav==null||route==null||!nav.canPop())return false;
    if(_keyboardBackPending)return true;
    _keyboardBackPending=true;
    WidgetsBinding.instance.addPostFrameCallback((_)async{
      try{
        if(_keyboardBackActive&&_routeTracker.top==route&&!_editingText&&nav.mounted&&nav.canPop()){
          // Use the normal back action, including PopScope and unsaved-form guards.
          await nav.maybePop();
        }
      }finally{_keyboardBackPending=false;}
    });
    WidgetsBinding.instance.scheduleFrame();
    return true;
  }
  bool _handleShortcut(KeyEvent event){
    if(event.logicalKey==LogicalKeyboardKey.backspace){
      _cancelShortcut();
      return _handleKeyboardBack(event);
    }
    if(!_keyboardActive){_cancelShortcut();return false;}
    if(event is! KeyDownEvent)return false;
    final prefix=_shortcutPrefix;
    final digit=event.logicalKey.keyLabel;
    if(prefix!=null){
      if(_shortcutRoute!=_routeTracker.top){_cancelShortcut();return false;}
      if(RegExp(r'^[0-9]$').hasMatch(digit)&&_shortcuts.containsValue('$prefix+$digit')){
        _cancelShortcut();_launchShortcut('$prefix+$digit');return true;
      }
      if([LogicalKeyboardKey.controlLeft,LogicalKeyboardKey.controlRight,LogicalKeyboardKey.shiftLeft,LogicalKeyboardKey.shiftRight,LogicalKeyboardKey.altLeft,LogicalKeyboardKey.altRight].contains(event.logicalKey))return false;
      _cancelShortcut();
    }
    final stroke=schoolShortcutStroke(event);
    if(stroke==null)return false;
    if(_shortcuts.values.any((s)=>s.startsWith('$stroke+'))){
      _shortcutPrefix=stroke;_shortcutRoute=_routeTracker.top;
      _shortcutTimer=Timer(const Duration(seconds:1),(){
        final same=_shortcutRoute==_routeTracker.top;
        _cancelShortcut();if(same)_launchShortcut(stroke);
      });
      return true;
    }
    if(!_shortcuts.containsValue(stroke))return false;
    _launchShortcut(stroke);return true;
  }

  void _openBackupSettings(){
    if(widget.role!='owner'||widget.tenantMode)return;
    unawaited(_showPage(-3,widget.moduleBuilder?.call(12)??const BackupExportPage(),preserve:true));
  }

  void _settings() {
    unawaited(_showPage(-3, _DashboardSettings(
      pinned: _pinned, slideshow: _slideshow, expandOnHover: _expandOnHover,
      owner: widget.role == 'owner',
      tenantMode:widget.tenantMode,
      onPinned: (v) => _setPreferences(pinned: v),
      onExpandOnHover: (v) => _setPreferences(expandOnHover: v),
      onSlideshow: (v) => _setPreferences(slideshow: v),
      onShortcuts:()=>unawaited(_openShortcutSettings()),
      onBackup: _openBackupSettings,
    ),preserve:true));
  }

  Widget _navigation(List<_DashboardModule> modules, {required bool expanded, bool drawer = false}) {
    Widget tile(int index, String title, IconData icon, VoidCallback action) {
      final selected = _selected == index;
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 7),
        child: Tooltip(message: title, child: Material(
          color: selected ? _colors.primary : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
          child: InkWell(
            borderRadius: BorderRadius.circular(9),
            onTap: () {
              if (drawer) _scaffold.currentState?.closeDrawer();
              action();
            },
            child: SizedBox(height: 43, child: Row(
              mainAxisAlignment: expanded ? MainAxisAlignment.start : MainAxisAlignment.center,
              children: [
                if (expanded) const SizedBox(width: 12),
                Icon(icon, size: 21, color: selected ? _colors.onPrimary : _colors.onSurfaceVariant),
                if (expanded) ...[
                  const SizedBox(width: 13),
                  Expanded(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: selected ? _colors.onPrimary : _colors.onSurface))),
                ],
              ],
            )),
          ),
        )),
      );
    }
    return Material(
      color: _colors.surface,
      child: Column(children: [
        Padding(padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 10),
          child: expanded ? Row(children: [
            Image.asset('assets/icon/app_icon.png',width:38,height:38,fit:BoxFit.contain),
            const SizedBox(width:8),
            Expanded(child: Text(widget.tenantSchoolName??'Suffah\nHigh School', style:const TextStyle(fontSize:16,fontWeight:FontWeight.w800))),
            if(!drawer) IconButton(tooltip:_pinned?'Collapse navigation':'Pin expanded navigation',onPressed:_savingPreferences?null:()=>_setPreferences(pinned:!_pinned),
              icon:Icon(_pinned?Icons.keyboard_double_arrow_left:Icons.push_pin_outlined,color:_colors.primary)),
          ]) : Column(children:[
            Image.asset('assets/icon/app_icon.png',width:35,height:35,fit:BoxFit.contain),
            IconButton(tooltip:'Pin expanded navigation',onPressed:_savingPreferences?null:()=>_setPreferences(pinned:true),
              icon:Icon(Icons.keyboard_double_arrow_right,color:_colors.primary)),
          ])),
        Expanded(child: ListView(padding: const EdgeInsets.only(bottom:8),children:[
          tile(-2,'Search...',Icons.search,_search),
          const SizedBox(height:10),
          tile(-1,'Dashboard',Icons.dashboard_outlined,_home),
          if(widget.messageAdmin)tile(-6,'School notifications',Icons.notifications_outlined,_openSchoolNotices),
          for(final module in modules)
            tile(_modules.indexOf(module),module.title,module.icon,()=>_openModule(_modules.indexOf(module))),
          if(widget.messageAdmin)tile(-5,'Leave requests',Icons.event_available_outlined,()=>_showPage(-5,const LeaveManagementPage())),
          if(widget.messageAdmin)tile(-8,'Staff attendance',Icons.fact_check_outlined,()=>_showPage(-8,const StaffAttendancePage())),
          tile(-3,'Settings',Icons.settings_outlined,_settings),
        ])),
        const Divider(indent:12,endIndent:12),
        Padding(padding:const EdgeInsets.only(bottom:12),child:tile(-4,'Logout',Icons.logout_rounded,()=>signOutSchool())),
      ]),
    );
  }

  static const _modules = [
    _DashboardModule('Students', Icons.groups_outlined, 'Admissions & profiles', true),
    _DashboardModule('Classes', Icons.school_outlined, 'Classes & sections', true),
    _DashboardModule('Attendance', Icons.fact_check_outlined, 'Daily class registers', true),
    _DashboardModule('Fees & Finance', Icons.receipt_long_outlined, 'Billing, salary, expenses & ledger', true),
    _DashboardModule('Examinations', Icons.assignment_outlined, 'Marks & results', true),
    _DashboardModule('Staff', Icons.badge_outlined, 'Team & assignments', true),
    _DashboardModule('Parents', Icons.family_restroom_outlined, 'Families & children', false),
    _DashboardModule('Messages', Icons.forum_outlined, 'School communications', true),
    _DashboardModule('Users', Icons.manage_accounts_outlined, 'Staff and parent sign-ins', true),
    _DashboardModule('Canteen Sales', Icons.fastfood_outlined, 'Quick selling, stock & receipts', true),
    _DashboardModule('Stationery & Books', Icons.menu_book_outlined, 'Products, customer sales & credit', true),
    _DashboardModule('Documents Center', Icons.folder_copy_outlined, 'Student forms, registers, letters, files, invoices, ID cards & certificates', true),
    // Reserved legacy module index 12. Backup now opens under Settings;
    // do not shift the indices used by existing navigation and shortcuts.
    _DashboardModule('Backup & Export', Icons.download_for_offline_outlined, 'JSON, Excel and CSV', true),
    _DashboardModule('Syllabus & Planning', Icons.menu_book_outlined, 'Academic years, curriculum and teaching progress', true),
    // Legacy index reserved to preserve existing navigation IDs.
    _DashboardModule('', Icons.admin_panel_settings_outlined, '', false),
  ];

  void _refresh({bool finance = true,bool summary=true}) {
    if (mounted) setState(() {
      if(summary){_summaryDirty=false;_summary=_loadSummary();}
      if(finance){_reportBatch.invalidate(livePeriod:_dashboardPeriod);_financeDirty=false;_financeRevision++;}
    });
  }

  Future<void> _showPage(int index, Widget page,{bool preserve=false}) async {
    final nav = _navigator.currentState;
    if (nav == null || !mounted) return;
    ++_navigationRevision;
    _setNavigationState(() => _selected = index);
    // Sidebar navigation replaces the previous module stack atomically.
    // Avoid a pop animation running concurrently with a new module push.
    // Modules live in a persistent sidebar shell. Avoid cross-route hero
    // flights and overlapping transition subtrees when closing a module.
    final route=PageRouteBuilder<void>(
      settings:RouteSettings(name:'/school-module/$index'),
      transitionDuration:Duration.zero,reverseTransitionDuration:Duration.zero,
      pageBuilder:(_,__,___)=>HeroMode(enabled:false,child:page),
    );
    final changesSummary=[0,1].contains(index),changesFinance=[2,3,4,9,10,12,14].contains(index);
    // Count potentially changing routes until their completion. A pop to
    // home can arrive before route.completed; don't refresh between exits.
    final affectsDashboard=changesSummary||changesFinance;
    if(affectsDashboard)_pendingModuleExits++;
    if(preserve){
      await nav.push<void>(route);
    }else{
      await nav.pushAndRemoveUntil<void>(route,(old)=>old.isFirst);
    }
    // The pop result is delivered before the outgoing overlay is removed.
    // Wait for completed instead, so rebuilding the shell cannot race disposal.
    await route.completed;
    if (!mounted) return;
    // A module exit may have changed data. Coalesce invalidation while
    // other modules are still open; refresh only when the dashboard returns.
    if(affectsDashboard)_pendingModuleExits--;
    if(changesFinance)_financeDirty=true;
    if(changesSummary)_summaryDirty=true;
    _scheduleRouteSync();
  }

  Set<String> get _noticeSections=>{
    if(widget.messageAdmin)...{'financeCollections','financeSalary','attendance','leave','staffLeave','changes','staff'},
    if(widget.messageAdmin&&widget.examAccess)'exams',
    if(widget.messageAdmin&&(widget.role=='owner'||schoolPermission(widget.permissions,'principal_syllabus')))'syllabus',
    if(widget.role=='owner')...{'canteen','stationery'},
  };
  Future<void> _openSchoolNotices()async{
    await _showPage(-6,SchoolAutomationNoticesPage(role:widget.role,availableSections:_noticeSections,onOpenSection:_openNoticeSection));
  }
  void _openNoticeSection(String section){
    if(!_noticeSections.contains(section))return;
    switch(section){
      case 'financeCollections':unawaited(_openModule(3,tab:3));
      case 'financeSalary':unawaited(_openModule(3,tab:5));
      case 'attendance':unawaited(_openModule(2));
      case 'exams':unawaited(_openModule(4));
      case 'staff':unawaited(_openModule(5));
      case 'canteen':unawaited(_openModule(9));
      case 'stationery':unawaited(_openModule(10));
      case 'syllabus':unawaited(_openModule(13));
      case 'staffLeave':unawaited(_showPage(-5,const LeaveManagementPage(initialTab:1)));break;
      case 'leave':unawaited(_showPage(-5,const LeaveManagementPage()));
      case 'changes':unawaited(_showPage(-7,ChangeRequestsPage(role:widget.role)));
    }
  }

  Future<void> _openModule(int index,{int tab=0,String filter='term',bool action=false,String financeAction='',bool preserve=false}) async {
    if (!_shownModules.contains(_modules[index])) return;
    final module = _modules[index];
    if (!module.available) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${module.title} is planned for a future version.')));
      return;
    }
    final page = widget.tenantMode ? (widget.tenantModuleBuilder?.call(index,tab,filter,action,financeAction)??const Center(child:Text('Module unavailable'))) : widget.moduleBuilder?.call(index) ?? (switch(index) {
      0 => filter=='library'?LibraryPage(role:_moduleRole):filter=='alumni'?const AlumniPage():filter=='discipline'?StudentDisciplinePage(role:_moduleRole):filter=='exit'?StudentExitRegisterPage(role:_moduleRole):SchoolCachedModule(title:'Students',categories:const ['Students','Classes'],initialCategory:'Students',
        enabled:!_itAdmin,liveBuilder:(restored)=>StudentsPage(role:_moduleRole,openAdmission:action&&!restored,openPromotion:filter=='promotion'||filter=='yearClosing',openYearClosing:filter=='yearClosing',initialStatus:filter.startsWith('status:')?filter.substring(7):'current')),
      1 => SchoolCachedModule(title:'Classes & sections',categories:const ['Classes'],
        enabled:!_itAdmin,liveBuilder:(restored)=>ClassesPage(openCreate:action&&!restored)),
      2 => AttendancePage(role:_moduleRole,initialTab:tab),
      3 => FinancePage(role:_moduleRole,initialTab:tab,initialAction:financeAction),
      4 => SchoolCachedModule(title:'Examinations',categories:const ['Examinations','Classwork'],
        initialCategory:filter=='assignment'||filter=='homework'?'Classwork':'Examinations',
        initialKind:const ['term','test','assignment','homework'].contains(filter)?filter:null,
        enabled:!_itAdmin,liveBuilder:(restored)=>ExaminationsPage(role:_moduleRole,initialFilter:filter,openCreate:action&&!restored)),
      5 => SchoolCachedModule(title:'Staff & teachers',categories:const ['Staff'],
        enabled:!_itAdmin,liveBuilder:(restored)=>StaffPage(role:_moduleRole,initialTab:tab,openAddStaff:action&&!restored)),
      7 => SchoolMessagesPage(admin:widget.messageAdmin),
      8 => UsersPage(role:widget.role,openCreate:action),
      9 => InventoryPage(role:_moduleRole,department:'canteen',initialTab:tab,openAddProduct:action),
      10 => InventoryPage(role:_moduleRole,department:'stationery',initialTab:tab,openAddProduct:action),
      11 => StudentDocumentsPage(role:_moduleRole,initialTab:tab,initialGenerator:filter),
      13 => SyllabusPage(role:_moduleRole),
      _ => const SizedBox.shrink(),
    });
    await _showPage(index,page,preserve:preserve);
  }

  List<_DashboardModule> get _shownModules => [
    for(final i in [0,1,13,2,3,4,5,9,10,11,8,6,7])
      if ((!widget.tenantMode||widget.tenantModuleIndices.contains(i)) && (widget.role=='owner'||(_itAdmin&&![8,12].contains(i))||![8,9,10,12,14].contains(i)) &&
          (i!=4||widget.examAccess) && (i!=7||widget.messageAccess) &&
          (i!=13||_operator||schoolPermission(widget.permissions,'principal_syllabus'))) _modules[i],
  ];

  Widget _dashboard() {
    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      body: LayoutBuilder(builder:(context,limits){
        final width=limits.maxWidth;
        final maxWidth=width;
        final gridColumns=width>=1060?4:width>=640?3:2;
        final scheme=Theme.of(context).colorScheme;
        final shownModules=_shownModules;
        return SingleChildScrollView(
          key:const Key('owner_dashboard_scroll'),
          physics:const AlwaysScrollableScrollPhysics(),
          padding:EdgeInsets.fromLTRB(17,_realOwner?10:18,17,_realOwner?12:32),
          child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
            Row(children:[
              Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                const Text('Dashboard',style:TextStyle(fontSize:28,fontWeight:FontWeight.w800)),
                Text('School overview and analytics',style:TextStyle(color:scheme.onSurfaceVariant)),
              ])),
              if(width>=900) ...[
                Flexible(flex:2,child:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:340),child:Material(
                  color:scheme.surface,borderRadius:BorderRadius.circular(24),
                  child:InkWell(key:const Key('dashboard_global_search'),borderRadius:BorderRadius.circular(24),onTap:_search,
                    child:Container(height:40,padding:const EdgeInsets.symmetric(horizontal:14),
                      decoration:BoxDecoration(border:Border.all(color:scheme.outlineVariant),borderRadius:BorderRadius.circular(24)),
                      child:Row(children:[Icon(Icons.search,color:scheme.primary,size:20),const SizedBox(width:10),
                        Expanded(child:Text('Global search',maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:scheme.onSurfaceVariant,fontSize:13))),
                      ]))),
                )))),
                const SizedBox(width:12),
              ] else IconButton(key:const Key('dashboard_global_search'),tooltip:'Global search',onPressed:_search,icon:const Icon(Icons.search)),
              if(widget.role=='owner'&&(!widget.tenantMode||widget.tenantModuleIndices.contains(3)))
                if(width>620)FilledButton.tonalIcon(key:const Key('dashboard_cashbook'),onPressed:()=>_openModule(3,tab:9),icon:const Icon(Icons.account_balance_wallet_outlined),label:const Text('Cashbook'))
                else IconButton(key:const Key('dashboard_cashbook'),tooltip:'Cashbook',onPressed:()=>_openModule(3,tab:9),icon:const Icon(Icons.account_balance_wallet_outlined))
              else if(width>620)ConstrainedBox(constraints:const BoxConstraints(maxWidth:110),child:Text(widget.displayName,maxLines:1,overflow:TextOverflow.ellipsis)),
            ]),
            SizedBox(height:_realOwner?6:18),
            if(widget.summaryLoader==null)ChangeRequestCard(role:widget.role,onDemand:true),
            if(widget.summaryLoader==null&&widget.financePreview==null)AnalyticsPeriodSelector(value:_dashboardPeriod,onChanged:_changePeriod),
            if(_realOwner&&widget.financePreview==null&&widget.financeRepository==null)
              Row(children:[const Expanded(child:Text('Low-read analytics · saved snapshots first · active changes batched every 10 seconds.',style:TextStyle(fontSize:11))),TextButton.icon(onPressed:_reloadDashboardFromMenu,icon:const Icon(Icons.refresh,size:16),label:const Text('Refresh analytics'))]),
            if(_realOwner && widget.financePreview==null) ...[
              FinanceDashboardPreview(key:const ValueKey('dashboard_finance_preview'),refreshRevision:_financeRevision,repository:widget.financeRepository,period:_dashboardPeriod,carousel:true,autoplay:_slideshow,
                reportBatch:widget.financeRepository==null?_reportBatch:null,
                showRefresh:false),
              const SizedBox(height:4),
              OwnerOverview(key:const ValueKey('owner_overview'),slideshow:_slideshow,
                refreshRevision:_financeRevision,period:_dashboardPeriod,reportBatch:_reportBatch,sectionRevisions:_sectionRevisions, examCard:ExamTermOverview(onOpen:()=>_openModule(4),compact:true,showEmpty:true)),
            ]
            else ...[
              const Text('School overview',style:TextStyle(fontSize:18,fontWeight:FontWeight.w800)),
              const SizedBox(height:12),
              FutureBuilder<SchoolSummary>(future:_summary,builder:(context,snapshot){
                if(!snapshot.hasData&&snapshot.connectionState==ConnectionState.waiting)return const DashboardSkeleton(full:true);
                if(snapshot.hasError)return const Text('School overview unavailable; it will retry automatically.');
                return Row(children:[
                  Expanded(child:_StatisticCard(item:_Stat('Student records','${snapshot.data?.students??"—"}',Icons.groups_outlined))),
                  const SizedBox(width:10),
                  Expanded(child:_StatisticCard(item:_Stat('Class sections','${snapshot.data?.classes??"—"}',Icons.school_outlined))),
                ]);
              }),
              const SizedBox(height:18),
              widget.financePreview??FinanceDashboardPreview(key:const ValueKey('dashboard_finance_preview'),refreshRevision:_financeRevision,repository:widget.financeRepository,period:widget.summaryLoader==null?_dashboardPeriod:null,showRefresh:false),
              if(widget.summaryLoader==null&&widget.examAccess)ExamTermOverview(onOpen:()=>_openModule(4)),
            ],
            if(widget.summaryLoader==null&&(widget.role=='owner'||schoolPermission(widget.permissions,'principal_syllabus')))
              SyllabusAnalyticsCard(key:const ValueKey('dashboard_academic'),onOpen:()=>_openModule(13),liveCache:_liveCache,refreshRevision:_liveCache==null?_financeRevision:(_sectionRevisions['academic']??0),showRefresh:false),
            if(widget.summaryLoader!=null || widget.role!='owner' || width<640) ...[
                    const SizedBox(height: 27),
                    Row(
                      children: [
                        Expanded(
                          child: Text('School management',
                            style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                        ),
                        Text('${shownModules.length} modules', style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
                      ],
                    ),
                    const SizedBox(height: 12),
                    // A single vertical Scrollable owns the entire dashboard.
                    // Avoid a nested GridView: it can swallow swipe gestures
                    // on the module cards on some Android devices.
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        for (final item in shownModules)
                          SizedBox(
                            width: (maxWidth - 34 - (gridColumns - 1) * 10) /
                                gridColumns,
                            height: 142,
                            child: Card(
                              elevation: 0,
                              margin: EdgeInsets.zero,
                              child: InkWell(
                                borderRadius: BorderRadius.circular(16),
                                onTap: () => _openModule(_modules.indexOf(item)),
                                child: Padding(
                                  padding: const EdgeInsets.all(14),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Icon(item.icon, color: scheme.primary,
                                              size: 27),
                                          const Spacer(),
                                          if (item.available)
                                            Icon(Icons.arrow_outward_rounded,
                                                size: 15, color: scheme.primary)
                                          else
                                            Text('Soon',
                                                style: TextStyle(
                                                  fontSize: 10,
                                                  color: scheme.onSurfaceVariant)),
                                        ],
                                      ),
                                      const Spacer(),
                                      Text(item.title, maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w700)),
                                      const SizedBox(height: 4),
                                      Text(item.subtitle, maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(fontSize: 10,
                                              color: scheme.onSurfaceVariant)),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),

            ],
          ]),
        );
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final desktop=MediaQuery.sizeOf(context).width>=900;
    // Desktop uses movable overlay controls, not a full-width app bar.
    // Mobile retains its header and its offstage communication listeners.
    final showMainHeader=!desktop&&(_selected==-1||(_routeTracker.top?.isFirst??false));
    final toolbarHeight=MediaQuery.sizeOf(context).width>=1100?42.0:(AppBarTheme.of(context).toolbarHeight??kToolbarHeight);
    // Scaffold consumes the top MediaQuery padding whenever an appBar
    // is present, even when that toolbar is offstage and zero-height.
    // Reserve the system status-bar/cutout inset outside the Scaffold
    // on mobile subpages so their own AppBars cannot overlap Android.
    return SafeArea(
      top:!showMainHeader,
      bottom:false,
      left:false,
      right:false,
      child:Scaffold(
      key:_scaffold,
      appBar:desktop?null:PreferredSize(
        preferredSize:Size.fromHeight(showMainHeader?toolbarHeight:0),
        child:Offstage(
          offstage:!showMainHeader,
          child:AppBar(
            toolbarHeight:toolbarHeight,
            key:const Key('school_main_toolbar'),
            title:Text(widget.tenantSchoolName??'Suffah High School'),actions:[
              _communicationActions(),
            ],
          ),
        ),
      ),
      drawer:desktop?null:Drawer(child:SafeArea(child:_navigation(_shownModules,expanded:true,drawer:true))),
      body:SafeArea(child:Stack(children:[
        Row(children:[
          // A compact rail reserves a fixed width. Hover expansion overlays
          // the content instead of resizing or rebuilding the page.
          if(desktop) SizedBox(width:_pinned?235:72),
          Expanded(key:const ValueKey('school_content'),child:NavigatorPopHandler<void>(
            onPopWithResult:(_){_navigator.currentState?.maybePop();},
            child:Navigator(key:_navigator,observers:[_routeTracker],onGenerateRoute:(_)=>MaterialPageRoute<void>(
              settings:const RouteSettings(name:'/dashboard'),
              builder:(_)=>_DashboardBody(builder:_dashboard),
            )),
          )),
        ]),
        if(desktop) Positioned(left:0,top:0,bottom:0,
          child:ValueListenableBuilder<bool>(
            valueListenable:_sidebarHovered,
            builder:(context,hovered,_){
              final expanded=_pinned||(_expandOnHover&&hovered);
              return MouseRegion(
                onEnter:(_)=>_hoverEnter(),
                onExit:(_)=>_hoverExit(),
                child:AnimatedContainer(
                  key:const Key('persistent_school_sidebar'),
                  duration:MediaQuery.disableAnimationsOf(context)?Duration.zero:const Duration(milliseconds:180),
                  curve:Curves.easeOutCubic,
                  width:expanded?235:72,
                  decoration:BoxDecoration(
                    color:_colors.surface,
                    border:Border(right:BorderSide(color:_colors.outlineVariant)),
                    boxShadow:expanded&&!_pinned?[BoxShadow(color:Colors.black.withValues(alpha:.15),blurRadius:12,offset:const Offset(4,0))]:null,
                  ),
                  child:ClipRect(child:LayoutBuilder(builder:(context,c)=>
                    _navigation(_shownModules,expanded:c.maxWidth>=204))),
                ),
              );
            },
          ),
        ),
        if(desktop)Positioned.fill(child:_floatingDesktopTools()),
      ])),
      ),
    );
  }
}

// The root route is retained by the nested navigator; rebuild it when
// shell preferences or refreshed data change without resetting the stack.
class _DashboardBody extends StatelessWidget {
  const _DashboardBody({required this.builder});
  final Widget Function() builder;
  @override
  Widget build(BuildContext context){
    final state=context.findAncestorStateOfType<_OwnerDashboardState>()!;
    return AnimatedBuilder(animation:state._dashboardChanges,builder:(_,__)=>builder());
  }
}

class _DashboardSettings extends StatefulWidget {
  const _DashboardSettings({required this.pinned,required this.slideshow,required this.owner,
    required this.expandOnHover,required this.onPinned,required this.onSlideshow,required this.onExpandOnHover,required this.onShortcuts,required this.onBackup,this.tenantMode=false});
  final VoidCallback onShortcuts,onBackup;
  final bool pinned,slideshow,owner,expandOnHover,tenantMode;
  final ValueChanged<bool> onPinned,onSlideshow,onExpandOnHover;
  @override State<_DashboardSettings> createState()=>_DashboardSettingsState();
}
class _DashboardSettingsState extends State<_DashboardSettings>{
  late bool pinned=widget.pinned, slideshow=widget.slideshow, expandOnHover=widget.expandOnHover;
  @override Widget build(BuildContext context)=>Scaffold(appBar: AppBar(toolbarHeight: MediaQuery.sizeOf(context).width>=1100?42:kToolbarHeight,title:const Text('Dashboard settings')),
    body:ListView(padding:const EdgeInsets.all(16),children:[
      if(!widget.tenantMode)ListTile(leading:const Icon(Icons.palette_outlined),title:const Text('Appearance and account settings'),onTap:()=>Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>const SchoolSettingsPage()))),
      SwitchListTile(title:const Text('Expanded desktop sidebar'),value:pinned,onChanged:(v){setState(()=>pinned=v);widget.onPinned(v);}),
      SwitchListTile(key:const Key('sidebar_hover_setting'),title:const Text('Expand sidebar on hover'),
        subtitle:const Text('Temporarily expand a collapsed desktop sidebar when the mouse enters it.'),
        value:expandOnHover,onChanged:(v){setState(()=>expandOnHover=v);widget.onExpandOnHover(v);}),
      if(!widget.tenantMode)ListTile(leading:const Icon(Icons.notifications_outlined),title:const Text('Automatic notices'),onTap:()=>Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>const SchoolAutomationNoticesPage()))),
      if(!widget.tenantMode)ListTile(leading:const Icon(Icons.fact_check_outlined),title:const Text('Notification diagnostics'),onTap:()=>Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>const NotificationDiagnosticsPage()))),
      if(widget.owner&&!widget.tenantMode)ListTile(key:const Key('dashboard_backup_settings'),leading:const Icon(Icons.download_for_offline_outlined),title:const Text('Backup & Export'),subtitle:const Text('Download school data on request'),trailing:const Icon(Icons.chevron_right),onTap:widget.onBackup),
      if(widget.owner&&!widget.tenantMode)ListTile(leading:const Icon(Icons.settings_outlined),title:const Text('Automation & notifications'),onTap:()=>Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>const SchoolAutomationSettingsPage()))),
      if(widget.owner&&!widget.tenantMode)ListTile(leading:const Icon(Icons.auto_awesome),title:const Text('AI configuration'),onTap:()=>Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>const AiConfigurationPage()))),
      if(widget.owner)ListTile(leading:const Icon(Icons.keyboard),title:const Text('Keyboard shortcuts'),subtitle:const Text('Customize shortcuts for screens, tabs and actions'),onTap:widget.onShortcuts),
      if(widget.owner)SwitchListTile(title:const Text('Dashboard slideshow'),subtitle:const Text('Rotate finance cards every 6 seconds and graphs every 10 seconds'),
        value:slideshow,onChanged:(v){setState(()=>slideshow=v);widget.onSlideshow(v);}),
    ]));
}
class _DashboardModule {
  const _DashboardModule(this.title, this.icon, this.subtitle, this.available);
  final String title;
  final IconData icon;
  final String subtitle;
  final bool available;
}

class _Stat {
  const _Stat(this.label, this.value, this.icon);
  final String label;
  final String value;
  final IconData icon;
}

class _StatisticCard extends StatelessWidget {
  const _StatisticCard({required this.item});
  final _Stat item;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 17, horizontal: 15),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(item.icon, color: scheme.primary, size: 23),
            const SizedBox(height: 10),
            Text(item.value, style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w800)),
            const SizedBox(height: 3),
            Text(item.label, style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
          ],
        ),
      ),
    );
  }
}

class _DashboardRouteTracker extends NavigatorObserver{
  Route<dynamic>? top;
  VoidCallback? onTopChanged;
  @override void didChangeTop(Route<dynamic> topRoute,Route<dynamic>? previousTopRoute){
    top=topRoute;
    onTopChanged?.call();
  }
}
