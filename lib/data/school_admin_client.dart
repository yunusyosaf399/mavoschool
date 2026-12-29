import 'dart:async';
import 'dart:convert';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;
/// Transport failures are distinct from server authorization or conflict errors.
class SchoolAdminNetworkError extends StateError {
  SchoolAdminNetworkError(super.message);
}
class SchoolAdminClient {
  // Keep existing clients operational until every trusted path is verified.
  // Never fall back to direct writes after a request has been attempted.
  static const atomicDirectoryWrites=bool.fromEnvironment('ATOMIC_DIRECTORY_WRITES');
  static const _override=String.fromEnvironment('SCHOOL_ADMIN_WORKER_URL');
  static Uri get endpoint {
    if(_override.isNotEmpty){
      final uri=Uri.parse(_override);
      if(uri.scheme=='https'&&uri.userInfo.isEmpty)return uri.replace(path:'/v1',query:null,fragment:null);
    }
    throw StateError('Configure SCHOOL_ADMIN_WORKER_URL in the application build.');
  }
  Future<Map<String,dynamic>> request(String action,[Map<String,dynamic> values=const {}, String? schoolId])async{
    final token=await FirebaseAuth.instance.currentUser?.getIdToken();
    if(token==null||token.isEmpty)throw StateError('Sign in again.');
    final target=schoolId == null ? endpoint : Uri.https('asia-south1-mavoschool-c37c3.cloudfunctions.net','/tenantDirectory');
    final request=http.Request('POST',target)..followRedirects=false
      ..headers.addAll({'Authorization':'Bearer '+token,'Content-Type':'application/json'})
      ..body=jsonEncode({...values,'action':action,if(schoolId!=null)'schoolId':schoolId});
    final http.Response response;
    try {
      response=await http.Response.fromStream(await request.send().timeout(const Duration(seconds:60))).timeout(const Duration(seconds:60));
    } on TimeoutException {
      throw SchoolAdminNetworkError('The school service timed out. Refresh saved records before retrying.');
    } on http.ClientException {
      throw SchoolAdminNetworkError('Cannot connect to the school service. Check your internet connection and retry.');
    }
    Map<String,dynamic> data;
    try{data=Map<String,dynamic>.from(jsonDecode(response.body) as Map);}
    catch(_){throw StateError('Administration Worker returned an invalid response (HTTP '+response.statusCode.toString()+'). Please contact school support.');}
    if(response.statusCode!=200)throw StateError('Administration Worker (HTTP '+response.statusCode.toString()+'): '+(data['error']?.toString()??'Request failed.'));
    return data;
  }
}
