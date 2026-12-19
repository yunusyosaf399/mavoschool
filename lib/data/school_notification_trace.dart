import 'package:shared_preferences/shared_preferences.dart';

/// Bounded, account-scoped diagnostics. No message content, tokens or credentials.
class SchoolNotificationTrace {
  static const accountKey = 'school_incoming_call_account';
  static const kinds = ['call','message','reminder','diagnostic','local'];
  static const stages = ['received','posted','rejected','error','opened'];
  static String? kind(Map<String,dynamic> data) => switch(data['type']) {
    'office_call_v2' => 'call',
    'school_message' => 'message',
    'school_automation' => 'reminder',
    'school_diagnostic' => 'diagnostic',
    _ => null,
  };
  static String? _id(Map<String,dynamic> data) {
    final value = data['traceId'] ?? data['callId'] ?? data['messageId'] ?? data['noticeId'];
    return value is String && RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(value) ? value : null;
  }
  static Future<void> record(Map<String,dynamic> data,String stage,{String code='',String? source}) async {
    final category = kind(data);
    if(category==null)return;
    await write(data['recipientUid'],category,stage,id:_id(data),code:code,source:source);
  }
  static Future<void> write(dynamic uid,String category,String stage,{String? id,String code='',String? source}) async {
    if(uid is! String || !kinds.contains(category) || !stages.contains(stage))return;
    try {
      final prefs=await SharedPreferences.getInstance();
      await prefs.reload();
      if(prefs.getString(accountKey)!=uid)return;
      final safeCode=code.replaceAll(RegExp(r'[^A-Za-z0-9_ .:-]'),'').split('').take(80).join();
      await prefs.setString('school.diag.$uid.$category.$stage',
        '${DateTime.now().toUtc().toIso8601String()} | ${id??"-"} | ${source??""} | $safeCode');
    }catch(_){/* Diagnostics must not prevent notification delivery. */}
  }
  static Future<Map<String,String>> read(String uid)async{
    final prefs=await SharedPreferences.getInstance();await prefs.reload();
    if(prefs.getString(accountKey)!=uid)return {};
    final result=<String,String>{};
    for(final kind in kinds){for(final stage in stages){
      final value=prefs.getString('school.diag.$uid.$kind.$stage');
      if(value!=null)result['$kind / $stage']=value;
    }}
    return result;
  }
}
