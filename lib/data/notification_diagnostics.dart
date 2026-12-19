import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// Fixed-size, installation-local trace slots. No message content, access
/// tokens or device tokens are persisted. Account identifiers only scope reads.
class NotificationDiagnostics {
  static const kinds=['message','routine','call','system','notice','registration'];
  static const stages=['requested','worker','received','posted','rejected','error','opened','verified','presented'];
  static const _prefix='school_push_trace_v1_';
  static String newTrace()=>List.generate(12,(_)=>Random.secure().nextInt(256).toRadixString(16).padLeft(2,'0')).join();
  static String? kind(Map<String,dynamic> data){
    switch(data['type']){
      case 'school_diagnostic':
        final mode=data['mode'];return ['message','routine','call','system'].contains(mode)?mode as String:null;
      case 'school_message':return 'message';
      case 'school_automation':return 'notice';
      case 'office_call_v2':return 'call';
    }
    return null;
  }
  static String traceOf(Map<String,dynamic> data){
    final id=data['trace']??data['messageId']??data['noticeId']??data['callId'];
    return id is String&&RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(id)?id:'unknown';
  }
  static Future<void> record(String kind,String stage,String code,{String trace='-',String? account}) async {
    if(!kinds.contains(kind)||!stages.contains(stage))return;
    try{
      final prefs=await SharedPreferences.getInstance();await prefs.reload();
      final uid=prefs.getString('school_incoming_call_account');
      if(uid==null||uid.isEmpty||(account!=null&&uid!=account))return;
      final safeCode=RegExp(r'^[A-Za-z0-9_ .:-]{1,100}$').hasMatch(code)?code:'UNKNOWN';
      final safeTrace=RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(trace)?trace:'-';
      await prefs.setString('$_prefix${kind}_$stage',jsonEncode({'account':uid,'kind':kind,'stage':stage,'code':safeCode,'trace':safeTrace,'at':DateTime.now().toUtc().toIso8601String()}));
    }catch(_){/* Diagnostics must not interrupt delivery. */}
  }
  static Future<void> event(Map<String,dynamic> data,String stage,String code) async {
    final k=kind(data),uid=data['recipientUid'];
    if(k==null||uid is! String)return;
    await record(k,stage,code,trace:traceOf(data),account:uid);
  }
  static Future<List<Map<String,dynamic>>> read(String uid)async{
    final prefs=await SharedPreferences.getInstance();await prefs.reload();
    final rows=<Map<String,dynamic>>[];
    for(final k in kinds){for(final stage in stages){
      final value=prefs.getString('$_prefix${k}_$stage');
      if(value==null)continue;
      try{
        final row=Map<String,dynamic>.from(jsonDecode(value) as Map);
        if(row.remove('account')==uid)rows.add(row);
      }catch(_){}
    }}
    rows.sort((a,b)=>b['at'].toString().compareTo(a['at'].toString()));
    return rows;
  }
  static Future<void> clear()async{
    try{
      final prefs=await SharedPreferences.getInstance();
      for(final k in kinds){for(final s in stages){await prefs.remove('$_prefix${k}_$s');}}
    }catch(_){}
  }
  static Future<Map<String,dynamic>> request(String uid,String deviceToken,String trace,String mode)async{
    final auth=FirebaseAuth.instance;
    if(auth.currentUser?.uid!=uid)throw StateError('Account changed');
    final jwt=await auth.currentUser?.getIdToken();
    if(jwt==null||auth.currentUser?.uid!=uid)throw StateError('Account changed');
    const configured=String.fromEnvironment('NOTIFICATION_WORKER_URL',defaultValue:'https://suffah-message-notifications.blog-younas.workers.dev');
    final base=Uri.parse(configured);
    if(base.scheme!='https'||base.userInfo.isNotEmpty)throw StateError('Invalid notification Worker URL');
    final req=http.Request('POST',base.replace(path:'/v1/notification-diagnostics',query:'',fragment:''))..followRedirects=false
      ..headers.addAll({'Authorization':'Bearer $jwt','Content-Type':'application/json'})
      ..body=jsonEncode({'uid':uid,'deviceToken':deviceToken,'trace':trace,'mode':mode});
    final res=await http.Response.fromStream(await req.send().timeout(const Duration(seconds:25))).timeout(const Duration(seconds:25));
    if(auth.currentUser?.uid!=uid)throw StateError('Account changed');
    try{
      final body=Map<String,dynamic>.from(jsonDecode(res.body) as Map);
      return {'stage':body['stage'],'code':body['code'],'http':res.statusCode,'fcmHttp':body['http']};
    }catch(_){return {'stage':'worker','code':'HTTP_${res.statusCode}','http':res.statusCode};}
  }
}
