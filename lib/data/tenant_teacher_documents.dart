import 'dart:typed_data';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;
import 'admission_storage.dart';
import 'school_admin_client.dart';
import 'school_print_identity.dart';
import 'tenant_teacher_profile.dart';

class TenantTeacherDocuments {
  const TenantTeacherDocuments({required this.schoolId,required this.accountUid,required this.staffId});
  final String schoolId,accountUid,staffId;
  static const enabled=bool.fromEnvironment('TENANT_TEACHER_DOCUMENTS_UI');
  bool get isCurrent=>FirebaseAuth.instance.currentUser?.uid==accountUid&&FirebaseAuth.instance.currentUser?.emailVerified==true;
  void _check(){
    if(!enabled||!TenantTeacherProfile.enabled||!isCurrent||!RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(schoolId))throw StateError('School employment document access unavailable.');
  }
  Future<TeacherDocumentIdentity> load()async{
    _check();
    final data=await SchoolAdminClient().request('teacherDocumentsMember',{'memberAction':'teacherDocumentsRead'},schoolId);
    _check();
    return TeacherDocumentIdentity.fromData(data,staffId:staffId);
  }
  Future<void> verify(TeacherDocumentIdentity original,{required bool contract})async{
    final current=await load();
    if(!original.matches(current,contract:contract))throw StateError('Employment document or identity changed. Refresh and retry.');
  }
  Future<Uint8List> _download(String version,{required bool contract})async{
    _check();
    if(version.isEmpty)throw StateError(contract?'No signed contract has been uploaded. Contact the school office.':'No school logo is registered.');
    final base=Uri.tryParse(AdmissionStorage.tenantWorkerUrl.trim());
    if(base==null||base.scheme!='https'||base.host.isEmpty||base.userInfo.isNotEmpty)throw StateError('Private school storage is not configured.');
    final token=await FirebaseAuth.instance.currentUser?.getIdToken();
    _check();
    if(token==null||token.isEmpty)throw StateError('Sign in again.');
    final request=http.Request('GET',base.replace(path:contract?'/v1/teacher-documents/contract':'/v1/teacher-documents/logo',queryParameters:{'schoolId':schoolId,'version':version},fragment:null))..followRedirects=false..headers['Authorization']='Bearer $token';
    final response=await request.send().timeout(const Duration(seconds:40));
    final max=contract?5242880:1048576;
    if(response.statusCode!=200||response.headers['content-type']!=(contract?'application/pdf':'image/png')||(response.contentLength??0)>max)throw StateError('Employment document unavailable. Refresh and retry.');
    final bytes=BytesBuilder(copy:false);
    await for(final chunk in response.stream.timeout(const Duration(seconds:40))){
      _check();
      if(bytes.length+chunk.length>max)throw StateError('Employment document exceeds the safe size limit.');
      bytes.add(chunk);
    }
    _check();
    final result=bytes.takeBytes();
    if(!validFile(result,contract:contract))throw const FormatException('Invalid employment document format.');
    return result;
  }
  Future<Uint8List> signedContract(TeacherDocumentIdentity d)=>_download(d.contractVersion,contract:true);
  Future<Uint8List?> logo(TeacherDocumentIdentity d)async=>d.logoVersion.isEmpty?null:await _download(d.logoVersion,contract:false);
  static bool validFile(Uint8List bytes,{required bool contract}){
    final magic=contract?const [37,80,68,70,45]:const [137,80,78,71,13,10,26,10];
    return bytes.length>=(contract?5:33)&&bytes.length<=(contract?5242880:1048576)&&List.generate(magic.length,(i)=>bytes[i]==magic[i]).every((v)=>v);
  }
}

class TeacherDocumentIdentity {
  const TeacherDocumentIdentity._({required this.staffId,required this.name,required this.designation,required this.branding,required this.contractVersion,required this.logoVersion});
  final String staffId,name,designation,contractVersion,logoVersion;
  final RegisteredPrintIdentity branding;
  factory TeacherDocumentIdentity.fromData(Map<String,dynamic> data,{required String staffId}){
    String value(String key){
      final v=data[key];
      if(v is! String)throw const FormatException('Invalid employment document identity.');
      return v;
    }
    final name=value('name'),designation=value('designation'),contract=value('contractVersion'),logo=value('logoVersion');
    final uuid=RegExp(r'^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$');
    if(!RegExp(r'^EMP-\d{4}-\d{4}$').hasMatch(staffId)||value('staffId')!=staffId||name.trim().isEmpty||
       (contract.isNotEmpty&&!uuid.hasMatch(contract))||(logo.isNotEmpty&&!uuid.hasMatch(logo)))throw StateError('Employment document identity changed.');
    return TeacherDocumentIdentity._(staffId:staffId,name:name,designation:designation,branding:RegisteredPrintIdentity.fromData(Map<String,dynamic>.from(data['branding'] as Map)),contractVersion:contract,logoVersion:logo);
  }
  bool matches(TeacherDocumentIdentity other,{required bool contract})=>staffId==other.staffId&&name==other.name&&designation==other.designation&&
    (contract?contractVersion==other.contractVersion:logoVersion==other.logoVersion&&branding.name==other.branding.name&&branding.address==other.branding.address&&branding.phones==other.branding.phones&&branding.email==other.branding.email);
}
