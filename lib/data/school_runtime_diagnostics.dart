import 'dart:async';
import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

/// Device-local diagnostic metadata only. Never record errors, stack traces,
/// identifiers, URLs, credentials, form content or school data.
class SchoolRuntimeDiagnostics {
  SchoolRuntimeDiagnostics();
  static final instance=SchoolRuntimeDiagnostics();
  static const storageKey='school_runtime_diagnostics_v1';
  static const categories=['framework','uncaught','startup'];
  static const maxEvents=40;
  Future<void> _tail=Future.value();
  int _pending=0;

  void record(String category){
    if(!categories.contains(category)||_pending>=maxEvents)return;
    _pending++;
    final timestamp=DateTime.now().toUtc().toIso8601String();
    _tail=_tail.then((_)async{
      try{
        final prefs=await SharedPreferences.getInstance();
        final events=decode(prefs.getString(storageKey));
        events.add({'kind':category,'at':timestamp});
        if(events.length>maxEvents)events.removeRange(0,events.length-maxEvents);
        await prefs.setString(storageKey,jsonEncode(events));
      }catch(_){/* Diagnostics must not cause another error. */}
      finally{_pending--;}
    });
  }

  static List<Map<String,String>> decode(String? raw){
    try{
      final data=jsonDecode(raw??'[]');
      if(data is! List)return [];
      final safe=<Map<String,String>>[];
      for(final item in data){
        if(item is! Map||!categories.contains(item['kind'])||item['at'] is! String)continue;
        final at=DateTime.tryParse(item['at'] as String);
        if(at==null)continue;
        safe.add({'kind':item['kind'] as String,'at':at.toUtc().toIso8601String()});
      }
      return safe.length>maxEvents?safe.sublist(safe.length-maxEvents):safe;
    }catch(_){return [];}
  }

  Future<List<Map<String,String>>> read()async{
    await _tail;
    return decode((await SharedPreferences.getInstance()).getString(storageKey));
  }

  Future<void> clear()async{
    final next=_tail.then((_)async{
      await (await SharedPreferences.getInstance()).remove(storageKey);
    });
    _tail=next.catchError((Object _){});
    await next;
  }
}
