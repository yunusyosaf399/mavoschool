import 'package:flutter/material.dart';
import 'school_messages_page.dart';
import 'message_notifications.dart';
import 'school_automation_page.dart';

/// One shortcut per authenticated shell. Root navigation keeps the current
/// module and its draft intact; null heroTag avoids conflicts with module FABs.
class SchoolMessageShortcut extends StatefulWidget {
  const SchoolMessageShortcut({super.key,required this.child,required this.admin,
    this.listen=false,this.pageBuilder,this.onOpenNotices});
  final Future<void> Function()? onOpenNotices;
  final Widget child;
  final bool admin,listen;
  final WidgetBuilder? pageBuilder;
  @override State<SchoolMessageShortcut> createState()=>_SchoolMessageShortcutState();
}
class _SchoolMessageShortcutState extends State<SchoolMessageShortcut>{
  bool _opening=false;
  Future<void> _open([String? thread])async{
    if(!mounted||_opening||ModalRoute.of(context)?.isCurrent==false)return;
    setState(()=>_opening=true);
    try{
      final route=MaterialPageRoute<void>(builder:widget.pageBuilder??(_)=>SchoolMessagesPage(admin:widget.admin,threadUid:widget.admin?thread:null));
      await Navigator.of(context,rootNavigator:true).push<void>(route);
      await route.completed;
    }finally{if(mounted)setState(()=>_opening=false);}
  }
  Future<void> _notices()async{
    final open=widget.onOpenNotices;
    if(open!=null){await open();return;}
    await Navigator.of(context,rootNavigator:true).push<void>(MaterialPageRoute(builder:(_)=>const SchoolAutomationNoticesPage()));
  }
  @override Widget build(BuildContext context)=>Stack(children:[
    Positioned.fill(child:widget.child),
    // Leave the bottom-right primary action (new record, add assignment etc.)
    // unobstructed. SafeArea protects system navigation and display cutouts.
    Positioned(right:12,bottom:76,child:SafeArea(top:false,left:false,child:Column(mainAxisSize:MainAxisSize.min,children:[
      if(widget.listen)Material(elevation:2,borderRadius:BorderRadius.circular(16),
        child:Row(mainAxisSize:MainAxisSize.min,children:[SchoolNoticeBell(onPressed:_notices),MessageNotificationBell(admin:widget.admin,messageIcon:Icons.mark_chat_unread_outlined,onOpenChat:_open,onOpenNotices:_notices)])),
      const SizedBox(height:4),
      FloatingActionButton.small(key:const Key('school_message_shortcut'),heroTag:null,
        tooltip:'Messages',onPressed:_opening?null:()=>_open(),child:const Icon(Icons.chat_bubble_outline)),
    ]))),
  ]);
}
