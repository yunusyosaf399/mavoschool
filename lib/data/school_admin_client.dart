import 'dart:async';
import 'dart:convert';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;
class SchoolAdminClient {
  // Keep existing clients operational until every trusted path is verified.
  // Never fall back to direct writes after a request has been attempted.
  static const atomicDirectoryWrites=bool.fromEnvironment('ATOMIC_DIRECTORY_WRITES');
  static const _override=String.fromEnvironment('SCHOOL_ADMIN_WORKER_URL');
  static const _r2=String.fromEnvironment('R2_WORKER_URL');
  static Uri get endpoint {
    if(_override.isNotEmpty){
      final uri=Uri.parse(_override);
      if(uri.scheme=='https'&&uri.userInfo.isEmpty)return uri.replace(path:'/v1',query:null,fragment:null);
    }
    final uri=Uri.tryParse(_r2);
    if(uri!=null&&uri.scheme=='https'&&uri.host.startsWith('suffah-student-files.')&&uri.host.endsWith('.workers.dev')){
      return Uri.https(uri.host.replaceFirst('suffah-student-files.','suffah-school-admin.'),'/v1');
    }
    throw StateError('Configure SCHOOL_ADMIN_WORKER_URL in the application build.');
  }
  Future<Map<String,dynamic>> request(String action,[Map<String,dynamic> values=const {}])async{
    final token=await FirebaseAuth.instance.currentUser?.getIdToken();
    if(token==null||token.isEmpty)throw StateError('Sign in again.');
    final request=http.Request('POST',endpoint)..followRedirects=false
      ..headers.addAll({'Authorization':'Bearer '+token,'Content-Type':'application/json'})
      ..body=jsonEncode({...values,'action':action});
    final http.Response response;
    try {
      response=await http.Response.fromStream(await request.send().timeout(const Duration(seconds:60))).timeout(const Duration(seconds:60));
    } on TimeoutException {
      throw StateError('The school service timed out. Refresh saved records before retrying.');
    } on http.ClientException {
      throw StateError('Cannot connect to the school service. Check your internet connection and retry.');
    }
    Map<String,dynamic> data;
    try{data=Map<String,dynamic>.from(jsonDecode(response.body) as Map);}
    catch(_){throw StateError('Administration Worker returned an invalid response (HTTP '+response.statusCode.toString()+'). Please contact school support.');}
    if(response.statusCode!=200)throw StateError('Administration Worker (HTTP '+response.statusCode.toString()+'): '+(data['error']?.toString()??'Request failed.'));
    return data;
  }
}
