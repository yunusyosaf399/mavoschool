import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import '../data/tenant_teacher_timetable.dart';

/// Drop private timetable content when the authenticated account changes.
class TenantTimetableSession extends StatefulWidget {
  const TenantTimetableSession({super.key,required this.member,required this.child});
  final TenantTeacherTimetable member;
  final Widget child;
  @override State<TenantTimetableSession> createState()=>_TenantTimetableSessionState();
}
class _TenantTimetableSessionState extends State<TenantTimetableSession>{
  late final _auth=FirebaseAuth.instance.authStateChanges();
  @override Widget build(BuildContext context)=>StreamBuilder<User?>(
    stream:_auth,builder:(context,snapshot){
      if(snapshot.connectionState==ConnectionState.waiting)return const Scaffold(body:Center(child:CircularProgressIndicator()));
      if(snapshot.hasError||snapshot.data?.uid!=widget.member.accountUid||!widget.member.isCurrent)return const Scaffold(body:Center(child:Text('School account changed.')));
      return widget.child;
    });
}
