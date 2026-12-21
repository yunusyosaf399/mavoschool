import 'dart:async';
import 'dart:io' as io;
import 'dart:ui' show PlatformDispatcher;
import 'data/school_runtime_diagnostics.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart' show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'screens/incoming_call_notifications.dart';
import 'screens/owner_dashboard.dart';
import 'screens/examinations_page.dart';
import 'screens/school_cached_module.dart';
import 'data/school_user_service.dart';
import 'data/school_sync_session.dart';
import 'data/school_downloads.dart';
import 'data/offline_attendance.dart';
import 'screens/sign_in_page.dart';
import 'screens/platform_home.dart';
import 'data/login_preferences.dart';
import 'data/school_startup_sequence.dart';
import 'data/student_photo_cache.dart';
import 'data/account_picture_cache.dart';
import 'data/chat_local_cache.dart';
import 'screens/teacher_dashboard.dart';
import 'screens/school_data_admin_page.dart';
import 'screens/inventory_sections_page.dart';
import 'screens/inventory_page.dart';
import 'firebase_options.dart';
import 'screens/school_settings_page.dart';
import 'screens/role_portal_pages.dart';
import 'screens/teacher_leave_page.dart';
import 'screens/school_message_shortcut.dart';
import 'screens/message_notifications.dart';
import 'screens/school_automation_page.dart';

// File-based early trace does not depend on a working Flutter renderer,
// method channel or Firebase plugin. Fixed stage labels only.
void _windowsStartupTrace(String stage){
  if(kIsWeb||!io.Platform.isWindows)return;
  try{
    final root=io.Platform.environment['LOCALAPPDATA'];
    if(root==null)return;
    final folder=io.Directory('$root\\MavoSchool');
    folder.createSync(recursive:true);
    io.File('${folder.path}\\startup.log').writeAsStringSync(
      '${DateTime.now().toIso8601String()} dart: $stage\n',mode:io.FileMode.append,flush:true);
  }catch(_){}
}

void main(List<String> args) {
  _windowsStartupTrace('main entered');
  WidgetsFlutterBinding.ensureInitialized();
  // Limit retained decoded images, not full process memory or uploaded files.
  PaintingBinding.instance.imageCache.maximumSizeBytes=48*1024*1024;
  PaintingBinding.instance.imageCache.maximumSize=400;
  _windowsStartupTrace('binding initialized');
  final previousErrorHandler=FlutterError.onError;
  FlutterError.onError=(details){
    SchoolRuntimeDiagnostics.instance.record('framework');
    _windowsStartupTrace('framework error: ${details.exception.runtimeType}');
    previousErrorHandler?.call(details);
  };
  final previousPlatformHandler=PlatformDispatcher.instance.onError;
  PlatformDispatcher.instance.onError=(error,stack){
    SchoolRuntimeDiagnostics.instance.record('uncaught');
    return previousPlatformHandler?.call(error,stack)??false;
  };
  // Release-mode widget errors must not produce an uninformative grey or
  // white page. Keep sensitive exception details in the local debug stream.
  ErrorWidget.builder=(details)=>const Directionality(
    textDirection:TextDirection.ltr,
    child:ColoredBox(color:Color(0xFFF6F4FB),child:Center(child:Padding(
      padding:EdgeInsets.all(24),child:Text('Unable to display this screen. Close and reopen the application.',
        textAlign:TextAlign.center,style:TextStyle(color:Color(0xFF302540),fontSize:16))))));
  final smoke=!kIsWeb&&defaultTargetPlatform==TargetPlatform.windows&&
      args.length==1&&args.single=='--startup-smoke-test';
  // The smoke test exercises the actual AOT entrypoint and first frame
  // without signing into Firebase or touching school records.
  runApp(SchoolStartup(initialize:smoke?()=>Completer<void>().future:null));
  _windowsStartupTrace('runApp returned');
}

/// Draw the first frame before native/network initialization so the Windows
/// runner does not remain hidden behind a pending Firebase future.
class SchoolStartup extends StatefulWidget {
  const SchoolStartup({super.key,this.initialize});
  final Future<void> Function()? initialize;
  @override State<SchoolStartup> createState()=>_SchoolStartupState();
}
class _SchoolStartupState extends State<SchoolStartup>{
  bool _ready=false,_busy=false;
  Object? _error;
  String _stage='Starting school application…';
  int _attempt=0;
  Timer? _watchdog,_ackRetry;
  @override void dispose(){_watchdog?.cancel();_ackRetry?.cancel();super.dispose();}
  @override void initState(){
    super.initState();
    _windowsStartupTrace('startup widget initialized');
    WidgetsBinding.instance.addPostFrameCallback((_){
      if(!mounted)return;
      _windowsStartupTrace('first widget frame completed');
      if(!kIsWeb&&defaultTargetPlatform==TargetPlatform.windows)unawaited(_acknowledgeFrame());
      _start();
    });
  }
  Future<void> _acknowledgeFrame([int attempt=0])async{
    try{
      await const MethodChannel('suffah/startup').invokeMethod<void>('uiReady')
        .timeout(const Duration(seconds:2));
      _windowsStartupTrace('native channel acknowledged');
    }catch(_){
      if(mounted&&attempt<4){
        _ackRetry=Timer(const Duration(seconds:1),()=>unawaited(_acknowledgeFrame(attempt+1)));
      }else{
        _windowsStartupTrace('native acknowledgement unavailable');
      }
    }
  }
  void _trace(String phase){
    if(!kIsWeb&&defaultTargetPlatform==TargetPlatform.windows){
      unawaited(const MethodChannel('suffah/startup').invokeMethod<void>('phase',phase)
        .catchError((Object _){ }));
    }
  }
  Future<void> _initialize()async{
    _trace('firebase');
    _stageChanged('Connecting and restoring settings…');
    await prepareSchoolStartup(
      initializeFirebase:()async{
        final options = DefaultFirebaseOptions.currentPlatform;
        if (options.projectId == 'suffah-high-school') {
          throw StateError('MavoSchool must use a separate Firebase project.');
        }
        if(Firebase.apps.isEmpty)await Firebase.initializeApp(options:options);
        if(!kIsWeb&&defaultTargetPlatform==TargetPlatform.android){
          FirebaseMessaging.onBackgroundMessage(schoolCallBackgroundMessage);
        }
      },
      readRememberSession:()async=>(await LoginPreferences.load()).remember,
      loadAppearance:loadSchoolTheme,
      signOut:()=>FirebaseAuth.instance.signOut(),
      onTiming:(phase,ms){
        debugPrint('Startup timing: $phase ${ms}ms');
        _windowsStartupTrace('timing $phase ${ms}ms');
      },
    );
  }
  void _stageChanged(String text){if(mounted)setState(()=>_stage=text);debugPrint(text);}
  Future<void> _start()async{
    if(_busy||!mounted)return;
    final attempt=++_attempt;
    final elapsed=Stopwatch()..start();
    setState((){_busy=true;_error=null;_stage='Starting school application…';});
    // A slow operation must remain visible. Do not start a second Firebase
    // initialization while the original native operation is still running.
    _watchdog?.cancel();
    _watchdog=Timer(const Duration(seconds:20),(){
      if(mounted&&_busy&&attempt==_attempt)_stageChanged('Startup is taking longer than expected. Check your connection. You can close and reopen the app.');
    });
    try{
      await (widget.initialize??_initialize)();
      _trace('ready');
      debugPrint('Startup timing: initialization ready ${elapsed.elapsedMilliseconds}ms');
      _windowsStartupTrace('timing initialization ready ${elapsed.elapsedMilliseconds}ms');
      if(mounted)setState(()=>_ready=true);
    }catch(error,stack){
      _trace('failed');
      SchoolRuntimeDiagnostics.instance.record('startup');
      debugPrint('School startup failed: $error');debugPrintStack(stackTrace:stack);
      if(mounted)setState(()=>_error=error);
    }finally{_watchdog?.cancel();if(mounted)setState(()=>_busy=false);}
  }
  @override Widget build(BuildContext context){
    if(_ready)return const SchoolApp();
    return MaterialApp(debugShowCheckedModeBanner:false,title:'MavoSchool',theme:SchoolApp.buildTheme(),
      home:Scaffold(body:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:450),
        child:Padding(padding:const EdgeInsets.all(24),child:Column(mainAxisSize:MainAxisSize.min,children:[
          Image.asset('assets/icon/app_icon.png',width:88,height:88,errorBuilder:(_,__,___)=>const Icon(Icons.school,size:72)),
          const SizedBox(height:20),
          const Text('MavoSchool',style:TextStyle(fontSize:22,fontWeight:FontWeight.bold)),
          const SizedBox(height:18),
          if(_error==null)...[const CircularProgressIndicator(),const SizedBox(height:14),Text(_stage,textAlign:TextAlign.center)]
          else...[const Icon(Icons.cloud_off_outlined,size:36),const SizedBox(height:8),
            const Text('Unable to start the application.'),Text('Initialization failed during $_stage (${_error.runtimeType}).',textAlign:TextAlign.center),
            const SizedBox(height:12),FilledButton.icon(onPressed:_busy?null:_start,icon:const Icon(Icons.refresh),label:const Text('Retry startup'))],
        ]))))));
  }
}
class SchoolApp extends StatelessWidget {
  const SchoolApp({super.key});

  // Shared with layout regression tests: tests must use the actual school
  // theme, rather than MaterialApp's unconstrained default button style.
  static ThemeData buildTheme({Brightness brightness=Brightness.light, SchoolPalette palette=SchoolPalette.violet}) {
    final seed = palette.seed;
    final color = ColorScheme.fromSeed(seedColor: seed,brightness:brightness);
    final dark=brightness==Brightness.dark;
    return ThemeData(
        useMaterial3: true,
        colorScheme: color,
        scaffoldBackgroundColor: dark?color.surface:color.surfaceContainerLow,
        appBarTheme: AppBarTheme(backgroundColor: dark?color.surface:color.surfaceContainerLow, elevation: 0),
        cardTheme: CardThemeData(
          color: dark?color.surfaceContainer:color.surface,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: color.outlineVariant)),
        ),
        inputDecorationTheme: InputDecorationTheme(
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 13, vertical: 15),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
        ),
        filledButtonTheme: FilledButtonThemeData(
          // Size.fromHeight(46) has INFINITE width. It crashes constraints
          // whenever a FilledButton appears in an unconstrained Row, as in
          // the Sell and Stock toolbar. Always use a finite minimum width.
          style: FilledButton.styleFrom(minimumSize: const Size(88, 46),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11))),
        ),
        textTheme: const TextTheme(
          bodyMedium: TextStyle(fontSize: 13),
          bodySmall: TextStyle(fontSize: 11),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([schoolThemeMode, schoolLightPalette, schoolDarkPalette]),
      builder:(context,_)=>MaterialApp(
      debugShowCheckedModeBanner:false,title:'MavoSchool',
      theme:buildTheme(palette:schoolLightPalette.value),
      darkTheme:buildTheme(brightness:Brightness.dark,palette:schoolDarkPalette.value),
      themeMode:schoolThemeMode.value,
      builder:(context,child){
        final width=MediaQuery.sizeOf(context).width;
        if(width>=600)return child??const SizedBox.shrink();
        final theme=Theme.of(context);
        return Theme(data:theme.copyWith(
          appBarTheme:theme.appBarTheme.copyWith(titleSpacing:8,titleTextStyle:theme.textTheme.titleMedium?.copyWith(fontWeight:FontWeight.w600)),
          iconButtonTheme:IconButtonThemeData(style:IconButton.styleFrom(minimumSize:const Size(44,44),padding:const EdgeInsets.all(8))),
          filledButtonTheme:FilledButtonThemeData(style:theme.filledButtonTheme.style?.copyWith(
            minimumSize:const WidgetStatePropertyAll(Size(64,44)),padding:const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal:12,vertical:10)))),
          dialogTheme:theme.dialogTheme.copyWith(insetPadding:const EdgeInsets.symmetric(horizontal:12,vertical:20)),
        ),child:child??const SizedBox.shrink());
      },home:const PlatformAuthGate(),
    ));
  }
}

class AuthGate extends StatefulWidget {
  const AuthGate({super.key});
  @override
  State<AuthGate> createState()=>_AuthGateState();
}
class _AuthGateState extends State<AuthGate> {
  String? _lastAccess;
  String? _attendanceUid,_attendanceStaff;
  Future<void> _offlineCleanup=Future<void>.value();
  void _attendanceAccess(String? uid,String? staff){
    final previousUid=_attendanceUid;
    final previousStaff=_attendanceStaff;
    _attendanceUid=uid;_attendanceStaff=staff;
    if(previousUid!=null&&(previousUid!=uid||(previousStaff!=null&&previousStaff!=staff))){
      OfflineAttendance.stopPreparation();
      _offlineCleanup=_offlineCleanup.then((_)=>OfflineAttendance.clearReadCache(previousUid))
        .catchError((Object error){debugPrint('Teacher cache cleanup unavailable');});
    }
  }
  int _syncRevision=0;
  String? _syncScope;
  void _syncAccount(String? scope,{String? uid,String? role,Map<String,dynamic>? account,bool serverVerified=true}){
    final revisionKey=scope==null?null:'$scope|verified:$serverVerified';
    if(_syncScope==revisionKey)return;
    _syncScope=revisionKey;
    final revision=++_syncRevision;
    WidgetsBinding.instance.addPostFrameCallback((_){
      if(!mounted||revision!=_syncRevision)return;
      final sync=SchoolSyncSession.instance;
      if(scope!=null&&uid!=null&&role!=null&&account!=null&&FirebaseAuth.instance.currentUser?.uid==uid){
        sync.startForAccount(scope,uid,role,account,serverVerified:serverVerified);
        if(serverVerified&&role=='teacher'&&OfflineAttendance.supported){
          final staffId=account['staffId'];
          if(staffId is String){
            final permissions=accountPermissions(account['permissions']);
            final attendance=schoolPermission(permissions,'teacher_attendance');
            final academics=schoolPermission(permissions,'teacher_academics');
            final classwork=schoolPermission(permissions,'teacher_classwork');
            if(attendance||academics||classwork){
              unawaited(_offlineCleanup.then((_)async{
                if(!mounted||revision!=_syncRevision||FirebaseAuth.instance.currentUser?.uid!=uid)return;
                await OfflineAttendance.resume();
                if(!mounted||revision!=_syncRevision||FirebaseAuth.instance.currentUser?.uid!=uid)return;
                await OfflineAttendance.prepare(staffId,accountUid:uid,
                  attendance:attendance,academics:academics,classwork:classwork);
              }).catchError((Object error){debugPrint('Teacher offline preparation unavailable');}));
            }
          }
        }
      }else{
        sync.endSession();
        SchoolDownloads.instance.end(purge:true);
      }
    });
  }
  @override void dispose(){
    ++_syncRevision;
    SchoolSyncSession.instance.endSession();
    SchoolDownloads.instance.end(purge:false);
    super.dispose();
  }
  Future<void> _openRoleNotices(String role)async{
    if(!mounted)return;
    final nav=Navigator.of(context,rootNavigator:true);
    final access=_lastAccess;
    final sections=<String>{
      if(role!='parent')'myStaffLeave',
      if(role=='examiner')'exams',
      if(role=='inventory_manager'||role=='canteen_seller')'canteen',
      if(role=='inventory_manager')'stationery',
    };
    await nav.push<void>(MaterialPageRoute(builder:(_)=>SchoolAutomationNoticesPage(role:role,availableSections:sections,onOpenSection:(id){
      if(!mounted||_lastAccess!=access||!sections.contains(id))return;
      if(id=='myStaffLeave'){nav.push<void>(MaterialPageRoute(builder:(_)=>const TeacherLeavePage()));return;}
      nav.push<void>(MaterialPageRoute(builder:(_)=>id=='exams'?SchoolCachedModule(title:'Examinations',categories:const ['Examinations','Classwork'],liveBuilder:(_)=>const ExaminationsPage(role:'examiner')):InventoryPage(role:role,department:id)));
    })));
  }
  Widget _withStaffLeave(Widget child,Map<String,dynamic> account){
    final staffId=account['staffId'];
    if(staffId is! String||staffId.isEmpty)return child;
    return Stack(children:[
      Positioned.fill(child:child),
      Positioned(left:12,bottom:76,child:SafeArea(child:Material(
        elevation:2,borderRadius:BorderRadius.circular(12),
        child:IconButton(tooltip:'My leave requests',icon:const Icon(Icons.event_available_outlined),
          onPressed:()=>Navigator.of(context,rootNavigator:true).push<void>(MaterialPageRoute(builder:(_)=>TeacherLeavePage(staffId:staffId)))),
      ))),
    ]);
  }
  Widget _withMessages(Widget child,String role,Map<String,bool> permissions,{bool listen=false}){
    if(role!='owner'&&!schoolPermission(permissions,'messages')){
      // Parent workspace owns its notice receiver. Other active roles must
      // continue to register for school alerts independently of messaging.
      if(role=='parent')return child;
      return Stack(children:[
        Positioned.fill(child:child),
        Positioned(right:12,bottom:76,child:SafeArea(child:Column(mainAxisSize:MainAxisSize.min,children:[
          MessageNotificationBell(messagesEnabled:false,onOpenNotices:()=>_openRoleNotices(role)),
          if(listen)Material(elevation:2,borderRadius:BorderRadius.circular(16),child:SchoolNoticeBell(
            onPressed:()=>_openRoleNotices(role))),
        ]))),
      ]);
    }
    return SchoolMessageShortcut(key:ValueKey('messages|$_lastAccess|$role'),child:child,admin:role=='owner'||role=='principal',listen:listen,onOpenNotices:()=>_openRoleNotices(role));
  }
  Stream<User?>? _auth;
  Stream<DocumentSnapshot<Map<String,dynamic>>>? _profile;
  String? _profileUid;
  void _accessChanged(String access){
    if(_lastAccess!=null && _lastAccess!=access){
      StudentPhotoCache.shared.clear();
      AccountPictureCache.shared.clear();
      ChatReceiptCache.shared.clear();
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
      WidgetsBinding.instance.addPostFrameCallback((_)async{await IncomingCallNotifications.lockScreen(false);if(mounted)Navigator.of(context).popUntil((route)=>route.isFirst);});
    }
    _lastAccess=access;
  }
  @override
  Widget build(BuildContext context) {
    return StreamBuilder<User?>(
      stream: _auth??=FirebaseAuth.instance.authStateChanges(),
      builder: (context, auth) {
        if (auth.connectionState == ConnectionState.waiting) {
          return const _StatusPage(message: 'Checking your session…');
        }
        if (auth.hasError) {_syncAccount(null);return const _StatusPage(message: 'Unable to check your session.');}
        final user = auth.data;
        if (user == null) {_attendanceAccess(null,null);_profileUid=null;_profile=null;_syncAccount(null);_accessChanged('signed-out');return const SignInPage();}
        if(_profileUid!=user.uid){_attendanceAccess(user.uid,null);_syncAccount(null);_profileUid=user.uid;_profile=FirebaseFirestore.instance.collection('users').doc(user.uid).snapshots(includeMetadataChanges:true);}

        return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
          key: ValueKey(user.uid),
          stream: _profile,
          builder: (context, profile) {
            if (profile.connectionState == ConnectionState.waiting && !profile.hasData) {
              return const _StatusPage(message: 'Loading your school profile…');
            }
            if (profile.hasError) {
              _syncAccount(null);
              _accessChanged('unverified');
              return const _AccessPage(message: 'Could not verify your school access. Check your connection and Firestore rules.');
            }
            final record = profile.data?.data();
            final serverVerified=profile.data!=null&&!profile.data!.metadata.isFromCache&&!profile.data!.metadata.hasPendingWrites;
            if(serverVerified){
              final staff=record?['staffId'];
              final perms=accountPermissions(record?['permissions']);
              final attendance=schoolPermission(perms,'teacher_attendance');
              final academics=schoolPermission(perms,'teacher_academics');
              final classwork=schoolPermission(perms,'teacher_classwork');
              final allowed=record?['active']==true&&record?['removed']!=true&&record?['role']=='teacher'&&staff is String&&(attendance||academics||classwork);
              _attendanceAccess(user.uid,allowed?'$staff|$attendance|$academics|$classwork':null);
            }
            if (record == null || record['active'] != true || record['removed']==true) {
              _syncAccount(null);
              _accessChanged('inactive');
              return const _AccessPage(message: 'This school account is inactive or has no approved role.');
            }
            final role = (record['role'] as String?) ?? '';
            final permissions=accountPermissions(record['permissions']);
            final keys=permissions.keys.toList()..sort();
            if(role=='it_admin') {
              _syncAccount(null);
              _accessChanged('${user.uid}|it_admin|production');
              if(!serverVerified)return const _AccessPage(message:'Connect to verify your access.');
              return _withStaffLeave(_withMessages(ITProductionDashboard(key:ValueKey('production-'+user.uid)),role,permissions,listen:true),record);
            }
            _accessChanged('${user.uid}|$role|${keys.map((k)=>'$k:${permissions[k]}').join(',')}|${record['linkedStudentIds']}');
            if (role == 'owner' && user.uid != schoolOwnerUid) {
              _syncAccount(null);
              return const _AccessPage(message: 'This user is not the registered school owner.');
            }
            final verified=serverVerified;
            if(['owner','principal','teacher','parent','examiner','accountant','clerk','canteen_seller','inventory_manager'].contains(role)){
              _syncAccount('${Firebase.app().options.projectId}|$_lastAccess|'+(record['staffId']??'').toString(),uid:user.uid,role:role,account:record,serverVerified:verified);
            }else{_syncAccount(null);}
            final name = record['displayName'] is String && (record['displayName'] as String).trim().isNotEmpty
                ? (record['displayName'] as String).trim() : 'School User';
            if (role == 'owner' || role == 'principal') {
              return _withStaffLeave(_withMessages(OwnerDashboard(key:ValueKey(_lastAccess),displayName:name,role:role,permissions:permissions),role,permissions),record);
            }
            if (role == 'examiner') {
              return _withStaffLeave(_withMessages(SchoolCachedModule(title:'Examinations',categories:const ['Examinations','Classwork'],liveBuilder:(_)=>const ExaminationsPage(role:'examiner')),role,permissions,listen:true),record);
            }
            if (role == 'teacher') {
              final staffId = (record['staffId'] as String?) ?? '';
              if (staffId.isEmpty) {
                return const _AccessPage(
                  message: 'This teacher account is not linked to an active staff profile. Ask the school owner to link it from Users.',
                );
              }
              return _withMessages(TeacherDashboard(key:ValueKey('$_lastAccess|$staffId'),displayName:name,staffId:staffId,permissions:permissions),role,permissions);
            }
            if(role=='parent') return _withMessages(ParentPortalPage(key:ValueKey(_lastAccess),displayName:name,permissions:permissions),role,permissions);
            if (role == 'canteen_seller' || role == 'inventory_manager') {
              return _withStaffLeave(_withMessages(InventorySectionsPage(role:role),role,permissions,listen:true),record);
            }
            if (schoolRoles.containsKey(role)) {
              return _withStaffLeave(_withMessages(_RoleHome(displayName:name,role:role),role,permissions,listen:true),record);
            }
            return const _AccessPage(message: 'This account has an unsupported school role.');
          },
        );
      },
    );
  }
}

class _StatusPage extends StatelessWidget {
  const _StatusPage({required this.message});
  final String message;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
      const CircularProgressIndicator(),
      const SizedBox(height: 18),
      Text(message, style: const TextStyle(fontSize: 12)),
    ])),
  );
}

class _AccessPage extends StatelessWidget {
  const _AccessPage({required this.message});
  final String message;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Access unavailable')),
    body: Center(child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.lock_outline_rounded, size: 42),
          const SizedBox(height: 16),
          Text(message, textAlign: TextAlign.center),
          const SizedBox(height: 16),
          OutlinedButton(onPressed: () => FirebaseAuth.instance.signOut(), child: const Text('Sign out')),
        ]),
      ),
    )),
  );
}

class _RoleHome extends StatelessWidget {
  const _RoleHome({required this.displayName, required this.role});
  final String displayName;
  final String role;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('MavoSchool'),
      actions: [
        const SchoolSettingsButton(),
        IconButton(
          tooltip: 'Sign out',
          icon: const Icon(Icons.logout_rounded),
          onPressed: () => FirebaseAuth.instance.signOut(),
        ),
      ],
    ),
    body: Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 430),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.account_circle_outlined, size: 57,
                color: Theme.of(context).colorScheme.primary),
              const SizedBox(height: 15),
              Text('Welcome, $displayName',
                style: const TextStyle(fontSize: 18,
                  fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              Text('Signed in as ${schoolRoles[role] ?? role}.',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 13)),
              const SizedBox(height: 8),
              const Text(
                'Your school account has been created. Your role-specific modules are being developed and are not yet available.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12)),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: () => FirebaseAuth.instance.signOut(),
                icon: const Icon(Icons.logout_rounded),
                label: const Text('Sign out'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

 // The legacy school gate remains in source for tenant migration, but is
 // deliberately not mounted in the centralized application.
 class PlatformAuthGate extends StatelessWidget {
   const PlatformAuthGate({super.key});
   @override
   Widget build(BuildContext context) => StreamBuilder<User?>(
     stream: FirebaseAuth.instance.authStateChanges(),
     builder: (context, snapshot) {
       if (snapshot.hasError) return const _AccessPage(message: 'Unable to verify your session.');
       if (snapshot.connectionState == ConnectionState.waiting) return const _StatusPage(message: 'Checking your session…');
       final user = snapshot.data;
       if (user == null) return const SignInPage();
       return PlatformHome(key: ValueKey(user.uid), user: user);
     },
   );
 }
