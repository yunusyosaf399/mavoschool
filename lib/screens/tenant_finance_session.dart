import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import '../data/tenant_finance_member.dart';

/// Discard private finance screens when the authenticated account changes.
class TenantFinanceSession extends StatefulWidget {
  const TenantFinanceSession({super.key,required this.member,required this.child});
  final TenantFinanceMember member;
  final Widget child;
  @override State<TenantFinanceSession> createState()=>_TenantFinanceSessionState();
}
class _TenantFinanceSessionState extends State<TenantFinanceSession>{
  late final _auth=FirebaseAuth.instance.authStateChanges();
  @override Widget build(BuildContext context)=>StreamBuilder<User?>(
    stream:_auth,builder:(context,snapshot){
      if(snapshot.connectionState==ConnectionState.waiting)return const Scaffold(body:Center(child:CircularProgressIndicator()));
      if(snapshot.data?.uid!=widget.member.accountUid||!widget.member.isCurrent)return const Scaffold(body:Center(child:Text('School account changed.')));
      return widget.child;
    });
}
