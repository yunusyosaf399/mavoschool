import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../firebase_options.dart';
import 'teacher_portal_repository.dart';

String? notificationReplyText(String input){
  final text=input.trim();
  return text.isEmpty||text.length>2000?null:text;
}
bool notificationReplyAllowed(Map<String,dynamic> account,Map<String,dynamic> alert,
    Map<String,dynamic> message,String uid,String thread){
  final role=account['role'],admin=role=='owner'||role=='principal';
  const participants={'parent','teacher','examiner','accountant','clerk','canteen_seller','inventory_manager','it_admin'};
  if(account['active']!=true||account['removed']==true||
      (!admin&&!participants.contains(role))||
      (account['permissions'] is Map&&(account['permissions'] as Map)['messages']==false&&role!='owner'))return false;
  return (admin||thread==uid)&&alert['threadUid']==thread&&alert['fromSchool']==!admin&&
    alert['senderUid'] is String&&alert['senderUid']!=uid&&
    message['senderUid']==alert['senderUid']&&message['fromSchool']==alert['fromSchool']&&message['deleted']!=true;
}
Future<void> sendSchoolNotificationReply(Map<String,dynamic> data,String input)async{
  final text=notificationReplyText(input),uid=data['recipientUid'],thread=data['threadUid'],id=data['messageId'];
  final valid=RegExp(r'^[A-Za-z0-9_-]{1,128}$');
  if(text==null||uid is! String||thread is! String||id is! String||
    !valid.hasMatch(uid)||!valid.hasMatch(thread)||!valid.hasMatch(id))throw StateError('Invalid notification reply.');
  WidgetsFlutterBinding.ensureInitialized();
  final prefs=await SharedPreferences.getInstance();await prefs.reload();
  if(prefs.getString('school_incoming_call_account')!=uid)throw StateError('Account changed.');
  if(Firebase.apps.isEmpty)await Firebase.initializeApp(options:DefaultFirebaseOptions.currentPlatform);
  final auth=FirebaseAuth.instance,db=FirebaseFirestore.instance;
  final current=auth.currentUser??await auth.authStateChanges().first.timeout(const Duration(seconds:8));
  if(current?.uid!=uid)throw StateError('Sign in again.');
  const server=GetOptions(source:Source.server);
  final snapshots=await Future.wait([
    db.collection('users').doc(uid).get(server),
    db.collection('message_alerts').doc(id).get(server),
    db.collection('portal_threads').doc(thread).collection('messages').doc(id).get(server),
  ]).timeout(const Duration(seconds:15));
  final account=snapshots[0].data(),alert=snapshots[1].data(),message=snapshots[2].data();
  if(account==null||alert==null||message==null||
    !notificationReplyAllowed(account,alert,message,uid,thread))throw StateError('Message is no longer available.');
  final admin=account['role']=='owner'||account['role']=='principal';
  final repo=SchoolMessageRepository(db:db,auth:auth);
  // One idempotent reply per incoming notification, including retry after a
  // lost response. Never replace a different reply.
  final replyId='reply_'+id+'_'+uid;
  final existing=(await repo.thread(thread).collection('messages').doc(replyId).get(server).timeout(const Duration(seconds:10))).data();
  await prefs.reload();
  if(auth.currentUser?.uid!=uid||prefs.getString('school_incoming_call_account')!=uid)throw StateError('Account changed.');
  if(existing!=null){
    if(existing['senderUid']!=uid||existing['text']!=text)throw StateError('Already replied.');
  }else{
    await repo.send(admin?thread:null,text,messageId:replyId).timeout(const Duration(seconds:25));
  }
  try{await repo.receipt(thread,id,read:true).timeout(const Duration(seconds:5));}catch(_){}
}
