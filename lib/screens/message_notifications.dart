import 'dart:async';
import '../data/voice_cache.dart';
import '../data/chat_local_cache.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../data/student_photo_cache.dart';
import 'school_messages_page.dart';
import 'school_automation_page.dart';
import 'office_calls.dart';
import 'call_audio.dart';
import 'incoming_call_notifications.dart';
import '../data/teacher_portal_repository.dart';
import '../data/school_admin_client.dart';
import '../data/notification_diagnostics.dart';

typedef _Alerts=QuerySnapshot<Map<String,dynamic>>;

class MessageNotificationBell extends StatefulWidget {
  const MessageNotificationBell({super.key,this.admin=false,this.onOpenChat,this.onOpenNotices,this.messagesEnabled=true,this.messageIcon=Icons.notifications_outlined,this.axis=Axis.horizontal});
  final Future<void> Function()? onOpenNotices;
  final bool messagesEnabled;
  final IconData messageIcon;
  final Axis axis;
  final Future<void> Function(String? thread)? onOpenChat;
  final bool admin;
  @override
  State<MessageNotificationBell> createState()=>_MessageNotificationBellState();
}
class _MessageNotificationBellState extends State<MessageNotificationBell> with WidgetsBindingObserver{
  String? uid;
  Timer? cacheTimer;
  StreamSubscription<_Alerts>? callSub;
  Timer? callPollTimer;
  List<QueryDocumentSnapshot<Map<String,dynamic>>> ringingCalls=[];
  String callReceiverStatus='Connecting to call receiver…';
  bool callChecking=false;
  bool _callListenerHealthy=false;
  DateTime? _lastCallCheck,_callRetryAfter;
  bool get _callBackoff=>_callRetryAfter?.isAfter(DateTime.now())==true;
  void _callFailure(Object error){
    if(error is FirebaseException&&['resource-exhausted','permission-denied','unauthenticated'].contains(error.code)){
      _callRetryAfter=DateTime.now().add(const Duration(minutes:15));
    }
  }
  bool get desktop=>!kIsWeb&&defaultTargetPlatform==TargetPlatform.windows;
  bool get canReceiveCalls=>mounted&&FirebaseAuth.instance.currentUser?.uid==uid
    &&OfficeCalls.canPresent(WidgetsBinding.instance.lifecycleState,desktop:desktop);
  void receiverStatus(String value){
    if(mounted&&callReceiverStatus!=value)setState(()=>callReceiverStatus=value);
  }
  void showIncoming(){
    if(!canReceiveCalls||OfficeCalls.isOpen)return;
    for(final call in ringingCalls){
      final data=call.data();
      if(OfficeCalls.fresh(data)&&data['callId'] is String&&data['callerUid'] is String){
        WidgetsBinding.instance.addPostFrameCallback((_){
          if(canReceiveCalls&&!OfficeCalls.isOpen)unawaited(OfficeCalls.receive(context,data['callerUid'] as String,data['callId'] as String));
        });
        WidgetsBinding.instance.ensureVisualUpdate();
        break;
      }
    }
  }
  void observeCalls(){
    if(!mounted||uid==null)return;
    _callListenerHealthy=false;
    final previous=callSub;
    if(previous!=null)unawaited(previous.cancel());
    callSub=OfficeCalls.incoming(widget.admin?'office':uid!).snapshots(includeMetadataChanges:true).listen((s){
      if(!mounted)return;
      // Cache events are useful hints; receive() revalidates on the server
      // before presenting a call. Metadata updates confirm connectivity.
      ringingCalls=s.docs;
      if(s.metadata.isFromCache){_callListenerHealthy=false;}
      if(!s.metadata.isFromCache){
        _callListenerHealthy=true;_lastCallCheck=DateTime.now();_callRetryAfter=null;
        receiverStatus('Office call receiver online');
      }
      showIncoming();
    },onError:(Object e){
      _callListenerHealthy=false;_callFailure(e);
      receiverStatus(e is FirebaseException?'Call receiver: ${e.code}':'Call receiver unavailable');
      debugPrint('Office call listener failed: ${e is FirebaseException?e.code:e.runtimeType}');
    });
  }
  Future<void> checkCalls({bool manual=false})async{
    if(!canReceiveCalls||callChecking||(!manual&&OfficeCalls.isOpen))return;
    if(!manual){
      if(_callBackoff)return;
      final last=_lastCallCheck;
      // Calls ring for only 60 seconds. Keep the degraded receiver and
      // Windows fallback comfortably inside that interval.
      final interval=Duration(seconds:!_callListenerHealthy?20:desktop?30:300);
      if(last!=null&&DateTime.now().difference(last)<interval)return;
    }
    _lastCallCheck=DateTime.now();callChecking=true;
    try{
      final s=await OfficeCalls.incoming(widget.admin?'office':uid!).get(const GetOptions(source:Source.server)).timeout(const Duration(seconds:12));
      if(!mounted)return;
      ringingCalls=s.docs;
      _callRetryAfter=null;
      receiverStatus('Office call receiver online');
      showIncoming();
      if(manual&&mounted&&!ringingCalls.any((d)=>OfficeCalls.fresh(d.data())))ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Call receiver is online. No incoming call right now.')));
    }catch(e){
      _callFailure(e);
      receiverStatus(e is FirebaseException?'Call receiver: ${e.code}':'Call receiver cannot reach server');
      if(manual&&mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(callReceiverStatus)));
    }finally{callChecking=false;}
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state){
    if(state==AppLifecycleState.resumed&&mobile){
      _registrationRetry?.cancel();_registrationRetry=null;_registrationAttempts=0;
      if(!_registered||_registrationAt==null||DateTime.now().difference(_registrationAt!)>const Duration(hours:12)){
        _registered=false;unawaited(register());
      }
    }
    if(state==AppLifecycleState.resumed&&widget.messagesEnabled){if(!_callListenerHealthy&&!_callBackoff)observeCalls();showIncoming();unawaited(checkCalls());if(mobile)unawaited(checkPendingCall());}
  }
  Query<Map<String,dynamic>>? alertQuery;
  // One subscription for the badge, delivery receipts and notification sheet.
  // Keep the last result in memory for this signed-in account only.
  final _alertChanges=ValueNotifier<int>(0);
  List<QueryDocumentSnapshot<Map<String,dynamic>>>? _alertDocs;
  DateTime? _lastServerAlerts;
  bool _refreshingAlerts=false, _markingAlerts=false;
  String? _alertError;
  int _alertRevision=0, _readRevision=0;
  bool get _sameAccount=>mounted&&uid!=null&&FirebaseAuth.instance.currentUser?.uid==uid;
  void _notifyAlerts(){if(mounted)_alertChanges.value++;}
  String _alertFailure(Object error){
    if(error is TimeoutException)return 'Notifications are taking too long. Tap Refresh to try again.';
    if(error is FirebaseException){
      if(error.code=='permission-denied'||error.code=='unauthenticated')return 'Notification access denied. Check your account and Firestore rules.';
      if(error.code=='failed-precondition')return 'Notification query needs a Firestore index. Check the deployed indexes.';
      return 'Could not refresh notifications ('+error.code+').';
    }
    return 'Could not refresh notifications. Tap Refresh to retry.';
  }
  void _acceptAlerts(_Alerts snapshot){
    if(!_sameAccount)return;
    _alertRevision++;
    _alertDocs=snapshot.docs;
    _alertError=null;
    if(!snapshot.metadata.isFromCache)_lastServerAlerts=DateTime.now();
    _notifyAlerts();
    if(!snapshot.metadata.isFromCache&&!snapshot.metadata.hasPendingWrites){
      for(final d in snapshot.docs){
        if(acknowledged.add(d.id))unawaited(ackDelivery(d.id,d.data()));
      }
    }
  }
  void _alertFailed(Object error){
    if(!_sameAccount)return;
    if(error is FirebaseException&&(error.code=='permission-denied'||error.code=='unauthenticated')){
      _alertDocs=null;
      _lastServerAlerts=null;
    }
    _alertError=_alertFailure(error);
    _notifyAlerts();
    debugPrint('Notification query: '+_alertError!);
  }
  Future<void> _refreshAlerts({bool force=false})async{
    final q=alertQuery;
    if(q==null||!_sameAccount||_refreshingAlerts)return;
    if(!force&&_lastServerAlerts!=null&&_alertError==null&&
        DateTime.now().difference(_lastServerAlerts!)<const Duration(seconds:15))return;
    _refreshingAlerts=true;
    _alertError=null;
    _notifyAlerts();
    final revision=_alertRevision;
    try{
      final snapshot=await q.get(const GetOptions(source:Source.server))
          .timeout(const Duration(seconds:10));
      if(!_sameAccount)return;
      // Do not overwrite a newer server snapshot delivered during the fetch.
      if(_alertRevision==revision||_lastServerAlerts==null||_alertDocs==null){
        _acceptAlerts(snapshot);
      }
    }catch(e){
      if(_sameAccount)_alertFailed(e);
    }finally{
      if(mounted){_refreshingAlerts=false;_notifyAlerts();}
    }
  }
  Future<void> _refreshReadThrough()async{
    if(!_sameAccount)return;
    final revision=_readRevision;
    try{
      final snapshot=await readRef.get(const GetOptions(source:Source.server))
          .timeout(const Duration(seconds:10));
      if(!_sameAccount||revision!=_readRevision)return;
      final t=snapshot.data()?['readThrough'];
      readThrough=t is Timestamp?t:null;
      ready=true;
      _notifyAlerts();
    }catch(_){/* Keep the last known read marker. */}
  }
  StreamSubscription<DocumentSnapshot<Map<String,dynamic>>>? readSub;
  StreamSubscription<String>? tokenSub;
  StreamSubscription<_Alerts>? deliverySub;
  final Set<String> acknowledged={};
  StreamSubscription<RemoteMessage>? pushSub,foregroundPushSub;
  StreamSubscription<Map<String,dynamic>>? localCallSub;
  Timestamp? readThrough;
  bool ready=false;
  bool fullscreenCapable=false;
  final Set<String> handledReplies={};
  bool opening=false;
  bool get mobile=>!kIsWeb&&defaultTargetPlatform==TargetPlatform.android;
  DocumentReference<Map<String,dynamic>> get readRef=>FirebaseFirestore.instance.collection('message_alert_reads').doc(uid!);
  @override
  void initState(){
    super.initState();WidgetsBinding.instance.addObserver(this);
    try{
      uid=FirebaseAuth.instance.currentUser?.uid;
      if(uid==null)return;
      if(!widget.messagesEnabled){if(mobile)unawaited(register());return;}
      {
        observeCalls();
        // Real-time snapshots and Android FCM remain the primary call path.
        // Fallback checks are spaced out and suspended after quota failures.
        if(desktop||mobile)callPollTimer=Timer.periodic(const Duration(seconds:10),(_)=>unawaited(checkCalls()));
      }
      unawaited(VoiceCache.prune(uid!));
      cacheTimer=Timer.periodic(const Duration(minutes:1),(_){if(mounted&&uid!=null)unawaited(VoiceCache.prune(uid!));});
      Query<Map<String,dynamic>> q=FirebaseFirestore.instance.collection('message_alerts').where('fromSchool',isEqualTo:!widget.admin);
      if(!widget.admin)q=q.where('threadUid',isEqualTo:uid);
      alertQuery=q.orderBy('createdAt',descending:true).limit(100);
      deliverySub=alertQuery!.snapshots(includeMetadataChanges:true).listen(
        _acceptAlerts,onError:(Object e)=>_alertFailed(e));
      readSub=readRef.snapshots().listen((s){
        if(!_sameAccount)return;
        _readRevision++;
        final t=s.data()?['readThrough'];
        readThrough=t is Timestamp?t:null;
        ready=true;
        _notifyAlerts();
      },onError:(Object e){if(mounted){ready=true;_notifyAlerts();}});
    }catch(e){debugPrint('School receiver setup failed: ${e is FirebaseException?e.code:e.runtimeType}');}
    finally{if(mobile&&uid!=null)unawaited(register());}
  }
  Future<void> ackDelivery(String id,Map<String,dynamic> data)async{
    try{
      if(!mounted||uid==null||FirebaseAuth.instance.currentUser?.uid!=uid)return;
      final thread=data['threadUid'];if(thread is! String)return;
      await SchoolMessageRepository().receipt(thread,id);
    }catch(_){acknowledged.remove(id);}
  }
  bool _registering=false;
  bool _registered=false;
  bool _permissionDenied=false;
  DateTime? _registrationAt;
  Timer? _registrationRetry;
  int _registrationAttempts=0;
  void _retryRegistration(){
    if(!_sameAccount||_registered||_permissionDenied||_registrationAttempts>=5||_registrationRetry!=null)return;
    final seconds=15*(1<<_registrationAttempts++);
    _registrationRetry=Timer(Duration(seconds:seconds),(){
      _registrationRetry=null;
      if(_sameAccount&&!_registered&&WidgetsBinding.instance.lifecycleState==AppLifecycleState.resumed)unawaited(register());
    });
  }
  void _registrationSucceeded(){
    _registered=true;_registrationAt=DateTime.now();_registrationAttempts=0;
    _registrationRetry?.cancel();_registrationRetry=null;
  }
  Future<void> register()async{
    if(_registering||_registered||!_sameAccount)return;
    _registering=true;_permissionDenied=false;
    try{
      final messaging=FirebaseMessaging.instance;
      await IncomingCallNotifications.registerAccount(uid!);
      if(!mounted)return;
      await localCallSub?.cancel();
      localCallSub=IncomingCallNotifications.opened.stream.listen(openLocalCall);
      final initialized=await IncomingCallNotifications.initialize();
      if(!initialized){debugPrint('School call notification initialization unavailable');return;}
      fullscreenCapable=true;
      if(!mounted)return;
      final launch=await IncomingCallNotifications.launchPayload();
      if(launch!=null&&mounted)openLocalCall(launch);
      await foregroundPushSub?.cancel();
      foregroundPushSub=FirebaseMessaging.onMessage.listen((m){
        if(!_sameAccount)return;
        if(widget.messagesEnabled&&m.data['type']=='office_call_v2'){
          unawaited(NotificationDiagnostics.event(m.data,'received','FOREGROUND_CALL'));
          openLocalCall(m.data);
        }else if(m.data['type']=='school_diagnostic'||m.data['type']=='school_automation'||(widget.messagesEnabled&&m.data['type']=='school_message')){
          unawaited(IncomingCallNotifications.handlePush(m,background:false));
        }
      });
      final permission=await messaging.requestPermission(alert:true,badge:true,sound:true);
      if(!mounted)return;
      if(permission.authorizationStatus==AuthorizationStatus.denied){
        _permissionDenied=true;await NotificationDiagnostics.record('registration','rejected','PERMISSION_DENIED',account:uid);return;
      }
      final token=await messaging.getToken();
      if(!mounted)return;
      if(token==null){debugPrint('School push: FCM token unavailable');await NotificationDiagnostics.record('registration','error','TOKEN_UNAVAILABLE',account:uid);return;}
      await saveToken(token);
      if(!mounted)return;
      await tokenSub?.cancel();
      tokenSub=messaging.onTokenRefresh.listen((t)=>unawaited(saveToken(t)));
      await pushSub?.cancel();
      pushSub=FirebaseMessaging.onMessageOpenedApp.listen(openPush);
      final initial=await messaging.getInitialMessage();
      if(initial!=null&&mounted)openPush(initial);
    }catch(e){debugPrint('School push registration failed: ${e is FirebaseException?e.code:e.runtimeType}');await NotificationDiagnostics.record('registration','error',e is FirebaseException?e.code:e.runtimeType.toString(),account:uid);}
    finally{_registering=false;_retryRegistration();}
  }
  Future<void> saveToken(String token)async{
    try{
      if(!mounted||uid==null||FirebaseAuth.instance.currentUser?.uid!=uid)return;
      if(!widget.messagesEnabled){
        await SchoolAdminClient().request('registerSchoolNoticeDevice',{'token':token});
        _registrationSucceeded();debugPrint('School push device registered');await NotificationDiagnostics.record('registration','posted','DEVICE_WRITE_OK',account:uid);return;
      }
      final channel=await SchoolCallAudio.channelId();
      if(!mounted||FirebaseAuth.instance.currentUser?.uid!=uid)return;
      await FirebaseFirestore.instance.collection('push_devices').doc(token).set({
        'uid':uid,'updatedAt':FieldValue.serverTimestamp(),'callChannel':channel,'callFullscreen':fullscreenCapable,'notificationVersion':fullscreenCapable?2:1,
      });
      _registrationSucceeded();debugPrint('School push device registered');await NotificationDiagnostics.record('registration','posted','DEVICE_WRITE_OK',account:uid);
    }catch(e){_registered=false;debugPrint('School push device write failed: ${e is FirebaseException?e.code:e.runtimeType}');await NotificationDiagnostics.record('registration','error',e is FirebaseException?e.code:e.runtimeType.toString(),account:uid);_retryRegistration();}
  }
  Future<void> checkPendingCall()async{
    if(!mounted||!mobile)return;
    final payload=await IncomingCallNotifications.launchPayload();
    if(payload!=null&&payload['type']=='office_call_v2'&&mounted)openLocalCall(payload);
  }
  void openLocalCall(Map<String,dynamic> data){
    if(!mounted||FirebaseAuth.instance.currentUser?.uid!=uid||data['recipientUid']!=uid)return;
    if(data['type']=='school_diagnostic'){unawaited(NotificationDiagnostics.event(data,'opened','LOCAL_TAP'));return;}
    if(data['type']=='school_automation'){unawaited(_openAutomation());return;}
    if(!widget.messagesEnabled)return;
    if(data['type']=='school_message'){
      // Do not expose chat screens over the keyguard during a call.
      if(OfficeCalls.isOpen)return;
      final thread=data['threadUid'],id=data['messageId'];
      if(thread is! String||id is! String||(!widget.admin&&thread!=uid))return;
      final input=data['input'];
      if(data['actionId']=='reply'&&input is String&&input.trim().isNotEmpty){
        if(handledReplies.add(id))unawaited(sendNotificationReply(thread,id,input.trim()));
      }else{openChat(widget.admin?thread:null);}
      return;
    }
    final caller=data['callerUid'],call=data['callId'];
    if(caller is String&&call is String)unawaited(OfficeCalls.receive(context,caller,call));
  }
  Future<void> sendNotificationReply(String thread,String id,String text)async{
    try{
      if(!mounted||FirebaseAuth.instance.currentUser?.uid!=uid||text.length>2000)throw StateError('Reply unavailable. Open the conversation.');
      // Re-read the original alert under the same role permissions; an old
      // notification must not send into a removed/reassigned conversation.
      final alert=(await FirebaseFirestore.instance.collection('message_alerts').doc(id).get(const GetOptions(source:Source.server))).data();
      if(!mounted||FirebaseAuth.instance.currentUser?.uid!=uid||alert==null||alert['threadUid']!=thread||alert['fromSchool']!=!widget.admin)throw StateError('Original message is unavailable.');
      final account=uid!;
      // The main activity is exported for ordinary Android launch intents.
      // Never treat an arbitrary delivered intent as proof of a user send.
      final confirmed=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
        title:const Text('Send reply?'),content:Text(text),actions:[
          TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),
          FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Send')),
        ],
      ));
      if(confirmed!=true){handledReplies.remove(id);return;}
      if(!mounted||FirebaseAuth.instance.currentUser?.uid!=account||OfficeCalls.isOpen)throw StateError('Open the conversation to reply.');
      final repo=SchoolMessageRepository();
      final replyId='reply_${id}_$account';
      final existing=(await repo.thread(thread).collection('messages').doc(replyId).get(const GetOptions(source:Source.server))).data();
      if(!mounted||FirebaseAuth.instance.currentUser?.uid!=account)throw StateError('Account changed.');
      if(existing==null){await repo.send(widget.admin?thread:null,text,messageId:replyId);}
      else if(existing['senderUid']!=account||existing['text']!=text){throw StateError('This notification already has a reply.');}
      await IncomingCallNotifications.cancelMessage(id);
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Reply sent.')));
    }catch(_){
      handledReplies.remove(id);
      if(mounted){
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Reply could not be sent. Open the conversation and try again.')));
        unawaited(openChat(widget.admin?thread:null));
      }
    }
  }
  void openPush(RemoteMessage message){
    // The worker supplies no private content; the account dashboard and
    // conversation queries are independently authorized by Firestore.
    if(!mounted||FirebaseAuth.instance.currentUser?.uid!=uid||message.data['recipientUid']!=uid)return;
    unawaited(NotificationDiagnostics.event(message.data,'opened','FCM_TAP'));
    if(message.data['type']=='school_diagnostic')return;
    if(!widget.messagesEnabled&&message.data['type']!='school_automation')return;
    if(message.data['type']=='office_call_v2'){
      final caller=message.data['callerUid'],call=message.data['callId'];
      if(caller is String&&call is String)unawaited(OfficeCalls.receive(context,caller,call));
      return;
    }
    if(message.data['type']=='school_automation'){unawaited(_openAutomation());return;}
    if(message.data['type']!='school_message'||OfficeCalls.isOpen)return;
    openChat(widget.admin?message.data['threadUid']:null);
  }
  Future<void> _openAutomation()async{
    if(!_sameAccount||opening||OfficeCalls.isOpen)return;
    opening=true;
    try{final open=widget.onOpenNotices;if(open!=null){await open();}else{await Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>const SchoolAutomationNoticesPage()));}}
    finally{opening=false;}
  }
  Future<void> openChat(String? thread)async{
    if(!mounted||opening)return;
    opening=true;
    try{final open=widget.onOpenChat;if(open!=null){await open(thread);}else{await Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>SchoolMessagesPage(admin:widget.admin,threadUid:widget.admin?thread:null)));}}
    finally{opening=false;}
  }
  @override
  void dispose(){
    WidgetsBinding.instance.removeObserver(this);callSub?.cancel();callPollTimer?.cancel();
    cacheTimer?.cancel();_registrationRetry?.cancel();
    readSub?.cancel();tokenSub?.cancel();pushSub?.cancel();foregroundPushSub?.cancel();localCallSub?.cancel();deliverySub?.cancel();
    _alertChanges.dispose();
    super.dispose();
  }
  bool unread(Map<String,dynamic> data){
    final t=data['createdAt'];
    return t is Timestamp&&(readThrough==null||t.compareTo(readThrough!)>0);
  }
  Future<void> markAll()async{
    if(!_sameAccount||_markingAlerts)return;
    _markingAlerts=true;
    _notifyAlerts();
    try{
      await readRef.set({'readThrough':FieldValue.serverTimestamp()})
          .timeout(const Duration(seconds:10));
      await _refreshReadThrough();
    }catch(_){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Could not mark notifications as read. Refresh and try again.')));
    }finally{
      if(mounted){_markingAlerts=false;_notifyAlerts();}
    }
  }
  void history(){
    if(!_sameAccount)return;
    // Open the sheet immediately; never wait for a new Firestore listener.
    unawaited(_refreshAlerts());
    if(!ready)unawaited(_refreshReadThrough());
    showModalBottomSheet<void>(context:context,isScrollControlled:true,builder:(ctx)=>SafeArea(child:SizedBox(
      height:MediaQuery.sizeOf(ctx).height*.65,
      child:ValueListenableBuilder<int>(valueListenable:_alertChanges,builder:(context,_,__){
        final docs=_sameAccount?_alertDocs:null;
        return Column(children:[
          ListTile(title:const Text('Message notifications'),trailing:Row(mainAxisSize:MainAxisSize.min,children:[
            IconButton(tooltip:'Refresh notifications',onPressed:_refreshingAlerts?null:()=>unawaited(_refreshAlerts(force:true)),icon:const Icon(Icons.refresh)),
            TextButton(onPressed:_markingAlerts||docs==null||docs.isEmpty?null:markAll,child:const Text('Mark all read')),
          ])),
          if(_refreshingAlerts&&docs!=null)const LinearProgressIndicator(),
          if(_alertError!=null&&docs!=null)Padding(padding:const EdgeInsets.all(10),child:Text(_alertError!)),
          Expanded(child:!_sameAccount
            ? const Center(child:Text('Session changed. Close notifications and sign in again.'))
            : docs==null
              ? Center(child:Padding(padding:const EdgeInsets.all(20),child:Column(mainAxisSize:MainAxisSize.min,children:[
                  if(_refreshingAlerts)...[
                    const CircularProgressIndicator(),const SizedBox(height:12),
                    const Text('Loading notifications…'),
                  ]else...[
                    Text(_alertError??'Notifications have not loaded.',textAlign:TextAlign.center),
                    TextButton(onPressed:()=>unawaited(_refreshAlerts(force:true)),child:const Text('Retry')),
                  ],
                ])))
              : docs.isEmpty
                ? Center(child:Text(_refreshingAlerts?'Checking for new notifications…':
                    _alertError!=null?'No cached notifications available.':
                    _lastServerAlerts==null?'No cached notifications. Refresh to check for new messages.':
                    'No new-message notifications yet.'))
                : ListView.builder(itemCount:docs.length,itemBuilder:(context,i){
                    final d=docs[i].data(),t=d['createdAt'];
                    final fresh=unread(d);
                    final stamp=t is Timestamp?t.toDate().toLocal():null;
                    final l=MaterialLocalizations.of(context);
                    return ListTile(leading:Icon(fresh?Icons.mark_chat_unread:Icons.chat_bubble_outline),
                      title:const Text('New school message'),
                      subtitle:Text(stamp==null?'':l.formatShortDate(stamp)+' · '+l.formatTimeOfDay(TimeOfDay.fromDateTime(stamp))),
                      onTap:(){if(_sameAccount){Navigator.pop(ctx);unawaited(openChat(d['threadUid']?.toString()));}});
                  })),
        ]);
      }),
    )));
  }
  @override
  Widget build(BuildContext context){
    if(!widget.messagesEnabled||alertQuery==null)return const SizedBox.shrink();
    return ValueListenableBuilder<int>(valueListenable:_alertChanges,builder:(context,_,__){
      final count=ready&&_sameAccount?(_alertDocs?.where((d)=>unread(d.data())).length??0):0;
      return Flex(direction:widget.axis,mainAxisSize:MainAxisSize.min,children:[
        if(widget.admin)IconButton(tooltip:callReceiverStatus,onPressed:()=>checkCalls(manual:true),icon:Icon(callReceiverStatus=='Office call receiver online'?Icons.phone_in_talk_outlined:Icons.phone_disabled_outlined)),
        if(!widget.admin)IconButton(tooltip:'Call school office',onPressed:()=>OfficeCalls.dial(context),icon:const Icon(Icons.call_outlined)),
        IconButton(tooltip:'Message notifications',onPressed:history,icon:Badge(
          isLabelVisible:count>0,label:Text(count>=100?'99+':count.toString()),child:Icon(widget.messageIcon))),
      ]);
    });
  }
}

/// Called before explicit sign-out, to avoid delivery to a shared phone.
Future<void> signOutSchool()async{
  StudentPhotoCache.shared.clear();
  ChatReceiptCache.shared.clear();
  PaintingBinding.instance.imageCache.clear();
  PaintingBinding.instance.imageCache.clearLiveImages();
  final account=FirebaseAuth.instance.currentUser?.uid;
  if(account!=null)await VoiceCache.clear(account);
  if(!kIsWeb&&defaultTargetPlatform==TargetPlatform.android){
    await IncomingCallNotifications.clearAccount();
    try{
      final messaging=FirebaseMessaging.instance;
      final token=await messaging.getToken();
      if(token!=null){
        await FirebaseFirestore.instance.collection('push_devices').doc(token).delete().timeout(const Duration(seconds:3));
      }
    }catch(_){}
    try{await FirebaseMessaging.instance.deleteToken().timeout(const Duration(seconds:3));}catch(_){}
  }
  await FirebaseAuth.instance.signOut();
}
