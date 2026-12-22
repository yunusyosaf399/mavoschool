import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;
import 'package:file_picker/file_picker.dart';
import 'admission_storage.dart';
import 'school_user_service.dart';
import 'school_tenant_scope.dart';

const maxAuthorizationImageBytes=10*1024*1024;
const maxAuthorizationImageDimension=4096;
const authorizationRoles=['Director','Principal','Accountant','Controller of Examination','Other authorized officer','School seal'];
class AuthorizationImage {
  const AuthorizationImage({required this.kind,required this.slot,required this.name,required this.role,required this.version});
  factory AuthorizationImage.fromJson(Map<String,dynamic> m)=>AuthorizationImage(kind:m['kind'] as String,slot:m['slot'] as int,name:m['name'] as String,role:m['role'] as String,version:m['version'] as String);
  final String kind,name,role,version;
  final int slot;
  String get label=>name+' · '+role;
}
class AppliedAuthorization {
  const AppliedAuthorization({this.signature,this.signatureBytes,this.badge,this.badgeBytes});
  final AuthorizationImage? signature,badge;
  final Uint8List? signatureBytes,badgeBytes;
  bool get isEmpty=>signatureBytes==null&&badgeBytes==null;
}
class AuthorizationStorage {
  AuthorizationStorage({this.tenant});
  final SchoolTenantScope? tenant;
  bool get allowed=>tenant==null?canApply:_auth.currentUser?.uid==tenant!.uid;
  final _auth=FirebaseAuth.instance;
  final _client=http.Client();
  static bool get canApply{
    try{return FirebaseAuth.instance.currentUser?.uid==schoolOwnerUid;}catch(_){return false;}
  }
  void _check(){if(!allowed)throw StateError('Only the school owner may access authorization images.');}
  Uri _url([String suffix='',Map<String,String>? query]){
    _check();
    final base=Uri.tryParse((tenant==null?AdmissionStorage.workerUrl:AdmissionStorage.tenantWorkerUrl).trim());
    if(base==null||base.scheme!='https'||base.host.isEmpty||base.userInfo.isNotEmpty)throw StateError('Configure the HTTPS R2 Worker URL.');
    return Uri.parse(base.toString().replaceAll(RegExp(r'/+$'),'')+'/v1/authorization-images'+suffix).replace(queryParameters:tenant==null?query:{...?query,'schoolId':tenant!.schoolId});
  }
  Future<Map<String,String>> _headers({bool png=false})async{
    _check();
    final token=await _auth.currentUser!.getIdToken();
    _check();
    if(token==null||token.isEmpty)throw StateError('Sign in again.');
    return {'Authorization':'Bearer '+token,if(png)'Content-Type':'image/png'};
  }
  void _verify(http.Response response,int expected){
    _check();
    if(response.statusCode==expected)return;
    String message='Authorization storage error ('+response.statusCode.toString()+').';
    try{final data=jsonDecode(response.body);if(data is Map&&data['error'] is String)message=data['error'] as String;}catch(_){}
    throw StateError(message);
  }
  Future<List<AuthorizationImage>> list()async{
    final response=await _client.get(_url(),headers:await _headers()).timeout(const Duration(seconds:25));
    _verify(response,200);
    final values=(jsonDecode(response.body) as Map)['items'] as List;
    return values.map((v)=>AuthorizationImage.fromJson(Map<String,dynamic>.from(v as Map))).toList();
  }
  Future<Uint8List?> pickPng()async{
    _check();
    final result=await FilePicker.platform.pickFiles(type:FileType.custom,allowedExtensions:['png'],allowMultiple:false,withData:true);
    if(result==null)return null;
    _check();
    final bytes=result.files.single.bytes;
    if(bytes==null||bytes.isEmpty||bytes.length>maxAuthorizationImageBytes)throw StateError('Choose a PNG no larger than 10 MB.');
    const magic=[137,80,78,71,13,10,26,10];
    if(bytes.length<33||!List.generate(8,(i)=>bytes[i]==magic[i]).every((v)=>v)||
      String.fromCharCodes(bytes.sublist(12,16))!='IHDR')throw StateError('Choose a valid PNG image.');
    final header=ByteData.sublistView(bytes);
    final width=header.getUint32(16),height=header.getUint32(20);
    if(width<1||height<1||width>maxAuthorizationImageDimension||height>maxAuthorizationImageDimension)
      throw StateError('Image dimensions must not exceed 4096 pixels.');
    // Normalize large sources to a print-resolution image to avoid oversized
    // PDF documents and excessive memory usage on phones.
    final largest=width>height?width:height;
    final scale=largest>1600?1600/largest:1.0;
    final codec=await ui.instantiateImageCodec(bytes,targetWidth:(width*scale).round().clamp(1,1600).toInt(),
      targetHeight:(height*scale).round().clamp(1,1600).toInt());
    try{
      final frame=await codec.getNextFrame();
      try{
        final png=await frame.image.toByteData(format:ui.ImageByteFormat.png);
        if(png==null||png.lengthInBytes>maxAuthorizationImageBytes)throw StateError('The decoded PNG exceeds 10 MB.');
        return png.buffer.asUint8List(png.offsetInBytes,png.lengthInBytes);
      }finally{frame.image.dispose();}
    }finally{codec.dispose();}
  }
  Future<void> upload(String kind,int slot,String name,String role,Uint8List bytes,{String expectedVersion=''})async{
    if(bytes.isEmpty||bytes.length>maxAuthorizationImageBytes)throw StateError('Choose a PNG no larger than 10 MB.');
    final response=await _client.put(_url('/'+kind+'/'+slot.toString(),{'name':name.trim(),'role':role,if(tenant!=null)'expectedVersion':expectedVersion}),headers:await _headers(png:true),body:bytes).timeout(const Duration(seconds:90));
    _verify(response,201);
  }
  Future<void> remove(AuthorizationImage image)async{
    final response=await _client.delete(_url('/'+image.kind+'/'+image.slot.toString(),tenant==null?null:{'version':image.version}),headers:await _headers()).timeout(const Duration(seconds:25));
    _verify(response,204);
  }
  Future<Uint8List> download(AuthorizationImage image)async{
    final response=await _client.get(_url('/'+image.kind+'/'+image.slot.toString(),{'version':image.version}),headers:await _headers()).timeout(const Duration(seconds:25));
    _verify(response,200);
    return response.bodyBytes;
  }
  void close()=>_client.close();
}
