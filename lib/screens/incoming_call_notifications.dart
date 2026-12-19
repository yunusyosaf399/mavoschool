import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import '../firebase_options.dart';
import 'package:flutter/foundation.dart' show kIsWeb, defaultTargetPlatform, TargetPlatform, debugPrint;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../data/notification_reply.dart';
import '../data/notification_presentation.dart';
import '../data/notification_diagnostics.dart';

/// Only genuine school call pushes use this path. No microphone is opened by
/// the background isolate. The call page verifies the live session on server.
@pragma('vm:entry-point')
Future<void> schoolCallBackgroundMessage(RemoteMessage message)async{
  await IncomingCallNotifications.handlePush(message,background:true);
}

/// Invoked by the plugin in a background Flutter engine for inline replies.
@pragma('vm:entry-point')
void schoolNotificationReply(NotificationResponse response) async {
  if(response.actionId!='reply')return;
  final data=IncomingCallNotifications.decode(response.payload);
  if(data==null||data['type']!='school_message')return;
  final id=data['messageId'];
  if(id is! String)return;
  try{
    await sendSchoolNotificationReply(data,response.input??'');
    await IncomingCallNotifications.cancelMessage(id);
  }catch(_){
    // Do not display a failed reply for a different account on a shared device.
    final prefs=await SharedPreferences.getInstance();await prefs.reload();
    if(prefs.getString('school_incoming_call_account')!=data['recipientUid'])return;
    if(!await IncomingCallNotifications.initialize())return;
    await IncomingCallNotifications.plugin.show(IncomingCallNotifications.notificationId('message:'+id),
      'Reply not sent','Open the conversation to retry your reply.',
      const NotificationDetails(android:AndroidNotificationDetails('school_messages_v3','School messages',
        importance:Importance.high,priority:Priority.high,category:AndroidNotificationCategory.message,
        visibility:NotificationVisibility.private,onlyAlertOnce:true,autoCancel:true)),
      payload:jsonEncode(data));
  }
}

class IncomingCallNotifications{
  static final plugin=FlutterLocalNotificationsPlugin();
  static final opened=StreamController<Map<String,dynamic>>.broadcast();
  static const _accountKey='school_incoming_call_account';
  static const _native=MethodChannel('suffah/call_audio');
  static bool get android=>!kIsWeb&&defaultTargetPlatform==TargetPlatform.android;
  static Future<bool>? _init;
  static Map<String,dynamic>? decode(String? payload){
    if(payload==null)return null;
    try{
      final value=jsonDecode(payload);
      return value is Map<String,dynamic>&&['office_call_v2','school_message','school_automation','school_diagnostic'].contains(value['type'])?value:null;
    }catch(_){return null;}
  }
  static int notificationId(String callId){
    // Stable across isolates, positive and deterministic.
    var hash=17;
    for(final c in callId.codeUnits){hash=(hash*31+c)&0x7fffffff;}
    return hash;
  }
  static Future<bool> initialize() async {
    try {
      final ready = await (_init ??= _initialize());
      if (!ready) _init = null;
      return ready;
    } catch (error) {
      _init = null;
      debugPrint('School notification initialization failed: ${error.runtimeType}');
      rethrow;
    }
  }
  static Future<void> createChannels() async {
    final impl = plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    if (impl == null) return;
    for (final channel in const [
      AndroidNotificationChannel('school_messages_v3', 'School messages', description: 'Incoming messages with private previews and inline replies', importance: Importance.high),
      AndroidNotificationChannel('school_important_v1', 'Important school alerts', description: 'Time-sensitive school notifications', importance: Importance.high),
      AndroidNotificationChannel('school_notices_v2', 'School updates', description: 'Routine school notices', importance: Importance.defaultImportance),
      AndroidNotificationChannel('school_calls', 'School incoming calls', importance: Importance.max),
    ]) {
      await impl.createNotificationChannel(channel);
    }
  }
  static Future<bool> _initialize()async{
    if(!android)return false;
    final ready = await plugin.initialize(const InitializationSettings(android:AndroidInitializationSettings('ic_school_notification')),
      onDidReceiveNotificationResponse:(response){
        final data=decode(response.payload);
        if(data!=null&&data['type']=='school_diagnostic'){unawaited(NotificationDiagnostics.event(data,'opened','LOCAL_TAP'));return;}
        if(data!=null)opened.add({...data,if(response.actionId!=null)'actionId':response.actionId,if(response.input!=null)'input':response.input});
      },onDidReceiveBackgroundNotificationResponse:schoolNotificationReply)??false;
    if (ready) await createChannels();
    return ready;
  }
  static Future<void> registerAccount(String uid)async{
    if(!android)return;
    final p=await SharedPreferences.getInstance();
    await p.setString(_accountKey,uid);
  }
  static Future<void> clearAccount()async{
    if(!android)return;
    try{final p=await SharedPreferences.getInstance();await p.remove(_accountKey);await NotificationDiagnostics.clear();await plugin.cancelAll();}catch(_){}
  }
  static Future<Map<String,dynamic>?> launchPayload()async{
    if(!android)return null;
    try{
      final pending=decode(await _native.invokeMethod<String>('pendingCallPayload'));
      if(pending!=null)return pending;
      final details=await plugin.getNotificationAppLaunchDetails();
      final response=details?.notificationResponse;
      final data=details?.didNotificationLaunchApp==true?decode(response?.payload):null;
      if(data!=null&&response!=null)return {...data,if(response.actionId!=null)'actionId':response.actionId,if(response.input!=null)'input':response.input};
      return null;
    }catch(_){return null;}
  }
  /// Test and real pushes share the same isolate, plugin and channel path.
  static Future<void> handlePush(RemoteMessage message,{required bool background})async{
    final data=message.data;
    await NotificationDiagnostics.event(data,'received',background?'BACKGROUND':'FOREGROUND');
    if(message.notification!=null&&background)return; // Android renders it.
    try{
      if(data['type']=='school_diagnostic')await showDiagnostic(data);
      if(data['type']=='office_call_v2')await show(data);
      if(data['type']=='school_message')await showMessage(data);
      if(data['type']=='school_automation')await showAutomation(data);
    }catch(e){
      await NotificationDiagnostics.event(data,'error',e.runtimeType.toString());
      debugPrint('School push rendering failed: ${e.runtimeType}');
    }
  }
  static Future<bool> _checkRecipient(Map<String,dynamic> data)async{
    if(!android)return false;
    final prefs=await SharedPreferences.getInstance();await prefs.reload();
    final uid=prefs.getString(_accountKey);
    if(uid==null||uid.isEmpty||uid!=data['recipientUid']){
      // Never retain an event identifier or content from another account.
      final kind=NotificationDiagnostics.kind(data);
      if(kind!=null&&uid!=null)await NotificationDiagnostics.record(kind,'rejected','ACCOUNT_MISMATCH',account:uid);
      return false;
    }
    return true;
  }
  static Future<void> showDiagnostic(Map<String,dynamic> data)async{
    if(!await _checkRecipient(data))return;
    final trace=data['trace'],mode=data['mode'];
    if(trace is! String||!RegExp(r'^[a-f0-9]{24}$').hasMatch(trace)||!['system','message','routine','call'].contains(mode)){
      await NotificationDiagnostics.event(data,'rejected','INVALID_TEST');return;
    }
    if(!await initialize()){await NotificationDiagnostics.event(data,'rejected','PLUGIN_NOT_READY');return;}
    final custom=data['channel'];
    final channel=mode=='routine'?'school_notices_v2':
      mode=='call'&&custom is String&&RegExp(r'^school_calls[A-Za-z0-9_]{0,80}$').hasMatch(custom)?custom:
      mode=='call'?'school_calls':'school_messages_v3';
    final name=mode=='routine'?'School updates':mode=='call'?'School incoming calls':'School messages';
    // No full-screen launch or microphone for a synthetic call.
    await plugin.show(notificationId('diagnostic:'+trace),'School notification test',
      'Diagnostic only · ${mode.toString()} · $trace',
      NotificationDetails(android:AndroidNotificationDetails(channel,name,
        importance:mode=='routine'?Importance.defaultImportance:Importance.high,
        priority:mode=='routine'?Priority.defaultPriority:Priority.high,
        visibility:NotificationVisibility.private,autoCancel:true)),
      payload:jsonEncode(data));
    await NotificationDiagnostics.event(data,'posted','PLUGIN_ACCEPTED');
  }
  static Future<void> testLocal(String uid)async{
    if(!await initialize())throw StateError('Notification initialization unavailable');
    await plugin.show(notificationId('local-diagnostic'),'School local test','Android local notification test.',
      const NotificationDetails(android:AndroidNotificationDetails('school_messages_v3','School messages',
        importance:Importance.high,priority:Priority.high,visibility:NotificationVisibility.private)));
    await NotificationDiagnostics.record('system','posted','LOCAL_PLUGIN_ACCEPTED',account:uid);
  }
  static Future<void> showLocalTest(String uid)=>testLocal(uid);
  static Future<void> show(Map<String,dynamic> data)async{
    if(!android||data['type']!='office_call_v2')return;
    final id=data['callId'],caller=data['callerUid'],channel=data['channel'];
    final expiry=DateTime.tryParse(data['expiresAt']?.toString()??'');
    if(id is! String||!RegExp(r'^[A-Za-z0-9_-]{20}$').hasMatch(id)||caller is! String
      ||expiry==null||!expiry.isAfter(DateTime.now())){await NotificationDiagnostics.event(data,'rejected','INVALID_OR_EXPIRED_CALL');return;}
    final prefs=await SharedPreferences.getInstance();await prefs.reload();
    final account=prefs.getString(_accountKey);
    if(account==null||account.isEmpty||account!=data['recipientUid']){await _checkRecipient(data);return;}
    if(!await initialize()){await NotificationDiagnostics.event(data,'rejected','PLUGIN_NOT_READY');return;}
    final channelId=channel is String&&RegExp(r'^school_calls[A-Za-z0-9_]{0,80}$').hasMatch(channel)?channel:'school_calls';
    final remaining=expiry.difference(DateTime.now()).inMilliseconds.clamp(1,60000).toInt();
    final logo=await _schoolLogo();
    if(!await _checkRecipient(data))return;
    try {
      final shown=await const MethodChannel('suffah/native_call_notification').invokeMethod<bool>('show',{'payload':jsonEncode(data),'channel':channelId,'id':notificationId(id),'timeout':remaining});
      if(shown==true){await NotificationDiagnostics.event(data,'posted','NATIVE_CALL_STYLE');return;}
    } catch (_) {
      // Retain the proven Flutter notification for unsupported Android or plugin failures.
    }
    await plugin.show(notificationId(id),'Suffah High School','Incoming voice call',
      NotificationDetails(android:AndroidNotificationDetails(channelId,'School incoming calls',
        importance:Importance.max,priority:Priority.max,category:AndroidNotificationCategory.call,
        icon:'ic_school_call',styleInformation:BigTextStyleInformation('Incoming voice call',contentTitle:'Suffah High School'),
        fullScreenIntent:true,timeoutAfter:remaining,visibility:NotificationVisibility.private,
        ongoing:true,autoCancel:false,largeIcon:logo,
        actions:const [AndroidNotificationAction('answer_call','Answer',showsUserInterface:true,cancelNotification:false),AndroidNotificationAction('decline_call','Decline',showsUserInterface:true,cancelNotification:false)],
        additionalFlags:Int32List.fromList([4]))),
      payload:jsonEncode(data));
    await NotificationDiagnostics.event(data,'posted','PLUGIN_ACCEPTED');
  }
  // A queued push for a previously signed-in family must never reveal
  // private content on a shared device after logout or account replacement.
  static Future<bool> _previewSession(String account)async{
    try{
      if(Firebase.apps.isEmpty)await Firebase.initializeApp(options:DefaultFirebaseOptions.currentPlatform);
      final auth=FirebaseAuth.instance;
      final user=auth.currentUser??await auth.authStateChanges().first.timeout(const Duration(seconds:5));
      if(user?.uid!=account)return false;
      final prefs=await SharedPreferences.getInstance();await prefs.reload();
      return prefs.getString(_accountKey)==account&&auth.currentUser?.uid==account;
    }catch(_){return false;}
  }
  // Use the existing bundled school logo, not an external image. A missing
  // asset must never prevent a notification from being delivered.
  static Future<ByteArrayAndroidBitmap?> _schoolLogo() async {
    try {
      final bytes = await rootBundle.load('assets/icon/app_icon.png');
      return ByteArrayAndroidBitmap(bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes));
    } catch (_) {
      return null;
    }
  }
  static Future<void> showMessage(Map<String,dynamic> data)async{
    if(!android||data['type']!='school_message')return;
    final id=data['messageId'],thread=data['threadUid'];
    if(id is! String||!RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(id)
      ||thread is! String||!RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(thread)){await NotificationDiagnostics.event(data,'rejected','INVALID_MESSAGE_ID');return;}
    final prefs=await SharedPreferences.getInstance();await prefs.reload();
    final account=prefs.getString(_accountKey);
    if(account==null||account.isEmpty||account!=data['recipientUid']){await _checkRecipient(data);return;}
    if(!await initialize()){await NotificationDiagnostics.event(data,'rejected','PLUGIN_NOT_READY');return;}
    final verified=await _previewSession(account);
    if(!verified)await NotificationDiagnostics.event(data,'rejected','PRIVATE_PREVIEW_UNVERIFIED_GENERIC_ONLY');
    final preview=SchoolNotificationPresentation.message(verified?data:const <String,dynamic>{});
    final logo=await _schoolLogo();
    final latest=await SharedPreferences.getInstance();await latest.reload();
    if(latest.getString(_accountKey)!=account)return;
    final sender=Person(name:preview.title,key:thread);
    // Keep details private on the lock screen; no chat text is needed in the
    // action payload. The reply handler checks the current Firebase session.
    final payload={'type':'school_message','recipientUid':account,'threadUid':thread,'messageId':id};
    await plugin.show(notificationId('message:'+id),preview.title,preview.detail,
      NotificationDetails(android:AndroidNotificationDetails('school_messages_v3','School messages',
        channelDescription:'Incoming messages with private previews and inline replies',
        importance:Importance.high,priority:Priority.high,category:AndroidNotificationCategory.message,
        visibility:NotificationVisibility.private,autoCancel:true,
        largeIcon:logo,
        styleInformation:MessagingStyleInformation(
          const Person(name:'You'),
          groupConversation:false,
          messages:[Message(preview.detail,DateTime.now(),sender)]),
        actions:const [AndroidNotificationAction('reply','Reply',showsUserInterface:false,cancelNotification:false,
          inputs:[AndroidNotificationActionInput(label:'Type a reply')])])),
      payload:jsonEncode(payload));
    await NotificationDiagnostics.event(data,'posted','PLUGIN_ACCEPTED');
  }
  static Future<void> showAutomation(Map<String,dynamic> data)async{
    if(!android||data['type']!='school_automation')return;
    final id=data['noticeId'];
    if(id is! String||!RegExp(r'^[a-f0-9]{64}$').hasMatch(id)){await NotificationDiagnostics.event(data,'rejected','INVALID_NOTICE_ID');return;}
    final prefs=await SharedPreferences.getInstance();await prefs.reload();
    final account=prefs.getString(_accountKey);
    if(account==null||account.isEmpty||account!=data['recipientUid']){await _checkRecipient(data);return;}
    if(!await initialize()){await NotificationDiagnostics.event(data,'rejected','PLUGIN_NOT_READY');return;}
    final verified=await _previewSession(account);
    if(!verified)await NotificationDiagnostics.event(data,'rejected','PRIVATE_PREVIEW_UNVERIFIED_GENERIC_ONLY');
    final preview=SchoolNotificationPresentation.notice(verified?data:{'priority':data['priority']});
    final logo=await _schoolLogo();
    final latest=await SharedPreferences.getInstance();await latest.reload();
    if(latest.getString(_accountKey)!=account)return;
    await plugin.show(notificationId('automation:'+id),preview.title,preview.detail,
      NotificationDetails(android:AndroidNotificationDetails(
        preview.important?'school_important_v1':'school_notices_v2',
        preview.important?'Important school alerts':'School updates',
        channelDescription:preview.important?'Time-sensitive school notifications':'Routine school notices',
        importance:preview.important?Importance.high:Importance.defaultImportance,
        priority:preview.important?Priority.high:Priority.defaultPriority,
        visibility:NotificationVisibility.private,autoCancel:true,
        largeIcon:logo,styleInformation:BigTextStyleInformation(preview.detail))),
      payload:jsonEncode({'type':'school_automation','recipientUid':account,'noticeId':id}));
    await NotificationDiagnostics.event(data,'posted','PLUGIN_ACCEPTED');
  }
  static Future<void> cancelMessage(String id)async{
    if(!android)return;
    try{await plugin.cancel(notificationId('message:$id'));}catch(_){}
  }
  static Future<Map<dynamic,dynamic>> status(String uid)async{
    if(!android)return {};
    try{return await _native.invokeMethod<Map<dynamic,dynamic>>('callNotificationStatus',{'uid':uid})??{};}catch(_){return {};}
  }
  static Future<void> cancel(String id)async{
    if(!android)return;
    try{await initialize();await plugin.cancel(notificationId(id));}catch(_){}
  }
  static Future<void> lockScreen(bool enabled)async{
    if(!android)return;
    try{await _native.invokeMethod<void>('callLockScreen',{'enabled':enabled});}catch(_){}
  }
  static Future<void> requestFullScreen(BuildContext context)async{
    if(!android)return;
    try{
      await initialize();
      final impl=plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      await impl?.requestNotificationsPermission();
      final granted=await impl?.requestFullScreenIntentPermission();
      if(context.mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(granted==true?'Full-screen incoming calls enabled.':'Allow full-screen notifications in Android settings if available.')));
    }catch(_){if(context.mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Check Android notification and full-screen alert settings.')));}
  }
}
