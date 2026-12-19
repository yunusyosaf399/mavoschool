import 'package:flutter/material.dart';
import 'school_leave_page.dart';
import 'teacher_leave_page.dart';

class LeaveManagementPage extends StatelessWidget{
  const LeaveManagementPage({super.key,this.initialTab=0});
  final int initialTab;
  @override Widget build(BuildContext context)=>DefaultTabController(length:2,initialIndex:initialTab.clamp(0,1).toInt(),child:Scaffold(
    appBar:AppBar(title:const Text('Leave requests'),bottom:const TabBar(tabs:[Tab(text:'Students'),Tab(text:'Staff')])),
    body:const TabBarView(children:[SchoolLeavePage(reviewer:true,embedded:true),TeacherLeavePage(reviewer:true,embedded:true)]),
  ));
}
