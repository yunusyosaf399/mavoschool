import 'dart:async';
import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../data/notification_diagnostics.dart';
import 'incoming_call_notifications.dart';

class NotificationDiagnosticsPage extends StatefulWidget {
  const NotificationDiagnosticsPage({super.key});
  @override State<NotificationDiagnosticsPage> createState()=>_NotificationDiagnosticsPageState();
}
class _NotificationDiagnosticsPageState extends State<NotificationDiagnosticsPage> with WidgetsBindingObserver {
  final _checks=<String,String>{};
  List<Map<String,dynamic>> _events=[];
  String? _uid;
  bool _busy=false;
  bool get _same=>mounted&&_uid!=null&&FirebaseAuth.instance.currentUser?.uid==_uid;
  @override void initState(){
    super.initState();WidgetsBinding.instance.addObserver(this);
    _uid=FirebaseAuth.instance.currentUser?.uid;
    unawaited(_refresh());
  }
  @override void dispose(){WidgetsBinding.instance.removeObserver(this);super.dispose();}
  @override void didChangeAppLifecycleState(AppLifecycleState state){
    if(state==AppLifecycleState.resumed)unawaited(_refresh());
  }
  Future<void> _refresh()async{
    if(!_same)return;
    try{final rows=await NotificationDiagnostics.read(_uid!);if(_same)setState(()=>_events=rows);}catch(_){}
  }
  void _set(String label,String result){if(_same)setState(()=>_checks[label]=result);}
  String _error(Object e)=>e is FirebaseException?e.code:e is TimeoutException?'TIMEOUT':e.runtimeType.toString();
  Future<T?> _step<T>(String label,Future<T> Function() work,String Function(T) result)async{
    try{final value=await work().timeout(const Duration(seconds:15));_set(label,result(value));return value;}
    catch(e){_set(label,'Error: ${_error(e)}');return null;}
  }
  Future<void> _run(String mode)async{
    if(!_same||_busy)return;
    setState(()=>_busy=true);
    try{
      if(!IncomingCallNotifications.android){_set('Platform','Android device required');return;}
      final uid=_uid!;
      final trace=NotificationDiagnostics.newTrace();
      if(mode=='local'){
        await IncomingCallNotifications.testLocal(uid);
        _set('Local test','Notification API accepted the test. Check the tray.');
        return;
      }
      final initialized=await _step('Local notification plugin',IncomingCallNotifications.initialize,(v)=>v?'Ready':'Not ready');
      final status=await _step('Android notification settings',()=>IncomingCallNotifications.status(uid),(v)=>v.isEmpty?'Unavailable':'Read successfully');
      if(status!=null&&status.isNotEmpty){
        _set('Android version','API ${status['sdk']}');
        _set('Notification permission',status['notifications']==true?'Allowed':'Blocked');
        _set('Full-screen calls',status['fullScreen']==true?'Allowed':'Blocked');
        _set('Incoming call channel',status['channelHigh']==true?'High importance':'Low or blocked');
        _set('Battery optimization',status['batteryExempt']==true?'Exempt':'Active (not proof of failure)');
        final channels=status['channels'];
        if(channels is Map){for(final entry in channels.entries){
          final key=entry.key.toString();
          final importance=entry.value;
          final label=key=='school_messages_v3'?'School messages':key=='school_important_v1'?'Important school alerts':key=='school_notices_v2'?'School updates':'Registered call channel';
          _set(label,importance==-1?'Missing':importance==0?'Blocked':'Importance $importance');
        }}
      }
      await _step('Stored receiver account',()async{
        final p=await SharedPreferences.getInstance();await p.reload();
        return p.getString('school_incoming_call_account')==uid;
      },(v)=>v?'Matches signed-in account':'Missing or mismatched');
      await _step('Firebase Firestore connection',()=>FirebaseFirestore.instance.collection('users').doc(uid).get(const GetOptions(source:Source.server)),(v)=>v.exists?'Connected':'Profile missing');
      final token=await _step('FCM token',()=>FirebaseMessaging.instance.getToken(),(v)=>v==null?'Unavailable':'Generated (hidden)');
      if(token==null||!_same)return;
      await _step('Device registration',()=>FirebaseFirestore.instance.collection('push_devices').doc(token).get(const GetOptions(source:Source.server)),(v)=>!v.exists?'Missing':v.data()?['uid']==uid?'Registered to current account':'Account mismatch');
      if(!_same)return;
      if(initialized!=true&&mode!='check')_set('Local notification plugin','Not ready — testing network path anyway');
      final kind=mode=='check'?'registration':mode;
      await NotificationDiagnostics.record(kind,'requested',mode=='check'?'VALIDATE_ONLY':'TEST_PUSH',trace:trace,account:uid);
      if(mode!='check')_set('Sleep test','Lock the phone now if testing background delivery. The Worker waits about 8 seconds before sending.');
      final result=await NotificationDiagnostics.request(uid,token,trace,mode);
      if(!_same)return;
      final stage=result['stage']?.toString()??'unknown',code=result['code']?.toString()??'UNKNOWN';
      _set('Cloudflare Worker','HTTP ${result['http']} · $stage');
      _set('Firebase response','$code${result['fcmHttp']==null?'':' (HTTP ${result['fcmHttp']})'}');
      _set('Trace ID',trace);
      await NotificationDiagnostics.record(kind,'worker','$stage: $code',trace:trace,account:uid);
    }catch(e){_set('Last operation','Error: ${_error(e)}');}
    finally{if(mounted)setState(()=>_busy=false);await _refresh();}
  }
  Future<void> _copy()async{
    if(!_same)return;await _refresh();if(!_same)return;
    await Clipboard.setData(ClipboardData(text:const JsonEncoder.withIndent('  ').convert({
      'generatedAt':DateTime.now().toUtc().toIso8601String(),
      'checks':_checks,'deviceEvents':_events,
      'note':'FCM acceptance and plugin posting do not prove a visible notification. No tokens or message bodies included.'
    })));
    if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Diagnostic report copied.')));
  }
  @override Widget build(BuildContext context)=>Scaffold(
    appBar:AppBar(title:const Text('Notification diagnostics'),actions:[IconButton(tooltip:'Refresh device trace',onPressed:_busy?null:_refresh,icon:const Icon(Icons.refresh))]),
    body:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:720),child:ListView(padding:const EdgeInsets.all(16),children:[
      const Text('Find where notification delivery stops. Tests target this signed-in Android device only. No chat, leave, fee or exam records are created.'),
      const SizedBox(height:12),
      if(!IncomingCallNotifications.android)const Card(child:ListTile(leading:Icon(Icons.info_outline),title:Text('Open on the affected Android phone'),subtitle:Text('Windows cannot receive these Android test pushes.'))),
      if(IncomingCallNotifications.android)...[
        FilledButton.icon(onPressed:_busy?null:()=>_run('check'),icon:const Icon(Icons.fact_check_outlined),label:const Text('Run complete diagnostics')),
        const SizedBox(height:8),
        Wrap(spacing:8,runSpacing:8,children:[
          for(final item in const [('local','Test local alert'),('system','Test Android system push'),('message','Test message data push'),('routine','Test routine reminder'),('call','Test call channel')])
            OutlinedButton(onPressed:_busy?null:()=>_run(item.$1),child:Text(item.$2)),
        ]),
        const SizedBox(height:8),
        const Text('Remote test pushes wait about 8 seconds after the Worker receives the request. When Sleep test appears, lock the screen. Unlock later and refresh the trace. Wait 30 seconds between tests. The call test checks the ringing channel only; use a real call to test full-screen presentation. Normal-priority reminders can be delayed during sleep.'),
        if(_busy)const Padding(padding:EdgeInsets.symmetric(vertical:10),child:LinearProgressIndicator()),
      ],
      const SizedBox(height:16),Text('Connection checks',style:Theme.of(context).textTheme.titleLarge),
      if(_checks.isEmpty)const ListTile(title:Text('No checks run yet')),
      for(final entry in _checks.entries)Card(child:ListTile(title:Text(entry.key),subtitle:SelectableText(entry.value))),
      const SizedBox(height:16),Text('Device delivery trace',style:Theme.of(context).textTheme.titleLarge),
      const Text('Compare matching trace IDs. Received means the handler ran; posted means the notification API accepted it, not necessarily that Android displayed it.'),
      if(_events.isEmpty)const ListTile(title:Text('No device trace events yet')),
      for(final event in _events)Card(child:ListTile(
        title:Text('${event['kind']} · ${event['stage']}'),
        subtitle:SelectableText('${event['code']}\n${event['at']}\nTrace: ${event['trace']}'))),
      const SizedBox(height:12),
      OutlinedButton.icon(onPressed:_busy||!_same?null:_copy,icon:const Icon(Icons.copy),label:const Text('Copy diagnostic report')),
    ]))));
}
