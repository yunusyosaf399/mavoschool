import 'dart:async';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import '../data/school_tenant_scope.dart';
import '../data/tenant_teacher_attendance.dart';
import '../data/teacher_offline_grant.dart';
import 'teacher_attendance_page.dart';

/// Mounted only while the normal platform verification gate is waiting.
/// A cached Firestore snapshot alone never permits offline entry.
class TeacherOfflineFallback extends StatefulWidget {
  const TeacherOfflineFallback({super.key,required this.user,required this.waiting,this.schoolId});
  final User user;
  final Widget waiting;
  final String? schoolId;
  @override
  State<TeacherOfflineFallback> createState()=>_TeacherOfflineFallbackState();
}
class _TeacherOfflineFallbackState extends State<TeacherOfflineFallback> with WidgetsBindingObserver {
  TeacherOfflineGrant? _grant;
  TenantTeacherAttendance? _member;
  bool _checking=false;
  String? _message;
  Timer? _timer;
  final _navigator=GlobalKey<NavigatorState>();
  @override
  void initState(){
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if(TenantTeacherAttendance.enabled&&SchoolTenantScope.attendanceEnabled)unawaited(_read());
  }
  Future<void> _read()async{
    try{
      final grant=await TeacherOfflineGrant.read(widget.user.uid);
      if(mounted)setState(()=>_grant=widget.schoolId==null||grant?.schoolId==widget.schoolId?grant:null);
    }catch(_){}
  }
  bool _valid(TeacherOfflineGrant grant){
    final user=FirebaseAuth.instance.currentUser,now=DateTime.now();
    return user!=null&&user.uid==grant.uid&&user.emailVerified&&user.email?.toLowerCase()==grant.email&&
      !now.isBefore(grant.verifiedAt)&&now.isBefore(grant.expiresAt);
  }
  Future<void> _open()async{
    final grant=_grant;
    if(_checking||grant==null||!_valid(grant))return;
    setState((){_checking=true;_message=null;});
    final member=TenantTeacherAttendance(schoolId:grant.schoolId,accountUid:grant.uid);
    try{
      await member.loadAssignment();
      if(mounted)setState(()=>_message='Connection restored. Wait for normal school verification.');
    }catch(error){
      if(!mounted)return;
      if(!TenantTeacherAttendance.connectivityFailure(error)){
        setState((){_grant=null;_message='School access could not be verified. Connect and contact your school owner if needed.';});
        return;
      }
      try{
        final cached=await member.cachedAssignment();
        if(!mounted)return;
        if(!_valid(grant)||cached?['staffId']!=grant.staffId||cached?['classId']!=grant.classId){
          setState(()=>_message='Download your assigned register online before opening offline attendance.');
          return;
        }
        setState(()=>_member=member);
        _timer?.cancel();
        _timer=Timer.periodic(const Duration(seconds:30),(_)=>unawaited(_recheck()));
      }catch(_){if(mounted)setState(()=>_message='Downloaded attendance is unavailable.');}
    }finally{if(mounted)setState(()=>_checking=false);}
  }
  void _close(String message,{bool clear=false}){
    _timer?.cancel();
    if(!mounted)return;
    setState((){_member=null;_message=message;if(clear)_grant=null;});
  }
  Future<void> _recheck()async{
    final grant=_grant,member=_member;
    if(grant==null||member==null)return;
    if(!_valid(grant)){_close('Offline access expired. Connect to verify your school account.',clear:true);return;}
    if(_checking)return;
    _checking=true;
    try{
      await member.loadAssignment();
      if(mounted&&identical(member,_member))_close('Connection restored. Returning to school verification.');
    }catch(error){
      if(mounted&&identical(member,_member)&&!TenantTeacherAttendance.connectivityFailure(error)){
        _close('School access changed. Reconnect to verify your account.',clear:true);
      }
    }finally{_checking=false;}
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state){
    if(state==AppLifecycleState.resumed)unawaited(_recheck());
  }
  @override
  void dispose(){
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
  @override
  Widget build(BuildContext context){
    final member=_member,grant=_grant;
    if(member!=null&&grant!=null&&_valid(grant)){
      return Scaffold(
        appBar:AppBar(title:const Text('Offline attendance'),actions:[
          IconButton(tooltip:'Return to school verification',onPressed:()=>_close('Connect to verify school access.'),icon:const Icon(Icons.cloud_sync_outlined)),
          IconButton(tooltip:'Sign out',onPressed:()async{
            try{await TeacherOfflineGrant.invalidate(widget.user.uid);}finally{await FirebaseAuth.instance.signOut();}
          },icon:const Icon(Icons.logout)),
        ]),
        body:Column(children:[
          const Padding(padding:EdgeInsets.all(8),child:Text('Offline access is limited to downloaded attendance. The school verifies every upload.')),
          Expanded(child:NavigatorPopHandler<void>(onPopWithResult:(_)=>_navigator.currentState?.maybePop(),
            child:Navigator(key:_navigator,onGenerateRoute:(_)=>MaterialPageRoute<void>(builder:(_)=>TeacherAttendancePage(staffId:grant.staffId,member:member))))),
        ]),
      );
    }
    if(grant==null&&_message==null)return widget.waiting;
    return Column(children:[
      Expanded(child:widget.waiting),
      SafeArea(top:false,child:Padding(padding:const EdgeInsets.all(12),child:Column(mainAxisSize:MainAxisSize.min,children:[
        if(_message!=null)Text(_message!,textAlign:TextAlign.center),
        if(grant!=null&&_valid(grant))OutlinedButton.icon(
          onPressed:_checking?null:_open,icon:const Icon(Icons.cloud_off_outlined),
          label:Text(_checking?'Checking connection…':'Open downloaded attendance')),
      ]))),
    ]);
  }
}
