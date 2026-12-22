import 'student_photo_cache.dart';
import 'school_tenant_scope.dart';
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:http/http.dart' as http;

/// Student files live in a private R2 bucket. The APK contains only a Worker
/// URL; every request is authorized with the signed-in user's Firebase token.
class AdmissionStorage {
  AdmissionStorage({FirebaseAuth? auth, http.Client? client, this.tenant})
      : _providedAuth = auth,
        _client = client ?? http.Client();

  final SchoolTenantScope? tenant;
  static const tenantWorkerUrl = String.fromEnvironment('TENANT_R2_WORKER_URL');
  bool get configured => tenant == null ? isConfigured : tenantWorkerUrl.trim().isNotEmpty;
  static const String workerUrl = String.fromEnvironment('R2_WORKER_URL');
  static const int maxPhotoBytes = 100 * 1024;
  static const int maxDocumentBytes = 5 * 1024 * 1024;

  final FirebaseAuth? _providedAuth;
  FirebaseAuth get _auth => _providedAuth ?? FirebaseAuth.instance;
  final http.Client _client;

  static bool get isConfigured => workerUrl.trim().isNotEmpty;

  Uri _endpoint(String path, [Map<String, String>? query]) {
    if (!configured) {
      throw StateError(
        'Cloudflare R2 is not configured in this APK. '
        'Set R2_WORKER_URL and install the updated APK.',
      );
    }
    final selectedUrl = tenant == null ? workerUrl : tenantWorkerUrl;
    final base = Uri.tryParse(selectedUrl.trim());
    if (base == null || base.scheme != 'https' || base.host.isEmpty || base.userInfo.isNotEmpty) {
      throw StateError('R2_WORKER_URL must be an HTTPS Cloudflare Worker URL.');
    }
    final cleanBase = selectedUrl.trim().replaceAll(RegExp(r'/+$'), '');
    return Uri.parse(cleanBase + path).replace(queryParameters: tenant == null ? query : {...?query, 'schoolId':tenant!.schoolId});
  }

  Future<Map<String, String>> _headers([String? contentType]) async {
    final user = _auth.currentUser;
    if (tenant != null && user?.uid != tenant!.uid) throw StateError('School session changed.');
    if (user == null) throw StateError('Sign in before accessing student files.');
    final token = await user.getIdToken();
    if(tenant!=null&&_auth.currentUser?.uid!=tenant!.uid)throw StateError('School session changed.');
    if (token == null || token.isEmpty) {
      throw StateError('Could not obtain a school authentication token.');
    }
    return {
      'Authorization': 'Bearer ' + token,
      if (contentType != null) 'Content-Type': contentType,
    };
  }

  void _verify(http.Response response, {int successCode = 200}) {
    if (response.statusCode == successCode) return;
    String message = 'Cloudflare storage error (' +
        response.statusCode.toString() + ').';
    try {
      final parsed = jsonDecode(response.body);
      if (parsed is Map && parsed['error'] is String) {
        message = parsed['error'] as String;
      }
    } catch (_) {
      // Show a generic status message for non-JSON responses.
    }
    throw StateError(message);
  }

  Future<UploadedProfilePhoto?> uploadProfilePhoto(String registrationNo) async {
    final files = await FilePicker.platform.pickFiles(
      type: FileType.image,
      allowMultiple: false,
      withData: true,
    );
    if (files == null || files.files.isEmpty) return null;
    final original = files.files.single.bytes;
    if (original == null || original.isEmpty) {
      throw StateError('Could not read the selected photo.');
    }
    Uint8List? compressed;
    for (final quality in [78, 62, 48, 32, 22]) {
      final output = await FlutterImageCompress.compressWithList(
        original,
        quality: quality,
        minWidth: quality >= 48 ? 480 : 300,
        minHeight: quality >= 48 ? 480 : 300,
        format: CompressFormat.webp,
        keepExif: false,
      );
      if (output.isNotEmpty && output.lengthInBytes <= maxPhotoBytes) {
        compressed = output;
        break;
      }
    }
    if (compressed == null) {
      throw StateError(
        'Photo could not be compressed below 100 KB. Choose a smaller photo.',
      );
    }
    final response = await _client.put(
      _endpoint('/v1/students/' + Uri.encodeComponent(registrationNo) + '/photo'),
      headers: {
        ...await _headers('image/webp'),
        'X-File-Name': 'profile.webp',
      },
      body: compressed,
    ).timeout(const Duration(seconds: 45));
    _verify(response, successCode: 201);
    final data = jsonDecode(response.body) as Map<String, dynamic>;
    StudentPhotoCache.shared.invalidate(tenant==null?registrationNo:'${tenant!.schoolId}/$registrationNo');
    return UploadedProfilePhoto(
      path: data['path'] as String,
      bytes: compressed,
    );
  }

  Future<Map<String, dynamic>?> uploadDocument(
    String registrationNo,
    String documentKind,
  ) async {
    const allowedKinds = {
      'birth_certificate', 'transfer_certificate',
      'previous_school_certificate', 'medical_report', 'other',
    };
    if (!allowedKinds.contains(documentKind)) {
      throw ArgumentError('Unsupported document category.');
    }
    final files = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['pdf', 'jpg', 'jpeg', 'png', 'webp'],
      allowMultiple: false,
      withData: true,
    );
    if (files == null || files.files.isEmpty) return null;
    final selected = files.files.single;
    final bytes = selected.bytes;
    if (bytes == null || bytes.isEmpty) {
      throw StateError('Could not read the selected document.');
    }
    if (bytes.length > maxDocumentBytes) {
      throw StateError('Choose a document no larger than 5 MB.');
    }
    const types = {
      'pdf': 'application/pdf',
      'jpg': 'image/jpeg',
      'jpeg': 'image/jpeg',
      'png': 'image/png',
      'webp': 'image/webp',
    };
    final extension = selected.extension?.toLowerCase() ?? '';
    final contentType = types[extension];
    if (contentType == null) throw StateError('Unsupported document format.');
    final response = await _client.put(
      _endpoint('/v1/students/' + Uri.encodeComponent(registrationNo) +
          '/documents/' + Uri.encodeComponent(documentKind)),
      headers: {
        ...await _headers(contentType),
        'X-File-Name': Uri.encodeComponent(selected.name),
      },
      body: bytes,
    ).timeout(const Duration(seconds: 60));
    _verify(response, successCode: 201);
    final data = jsonDecode(response.body) as Map<String, dynamic>;
    return {
      'path': data['path'],
      'name': selected.name.replaceAll(RegExp(r'[\r\n]'), ' ').trim(),
      'bytes': data['bytes'],
      'contentType': data['contentType'],
      'kind': documentKind,
    };
  }

  Future<Uint8List> downloadStudentPhoto(String studentId) async {
    final response = await _client.get(
      _endpoint('/v1/student-photo', {'studentId': studentId}),
      headers: await _headers(),
    ).timeout(const Duration(seconds: 20));
    _verify(response);
    return response.bodyBytes;
  }

  /// Private signed contract; owner authorization is enforced in the Worker.
  Future<bool> uploadSignedContract(String staffId) async {
    final uid=_auth.currentUser?.uid;
    final result=await FilePicker.platform.pickFiles(type:FileType.custom,
      allowedExtensions:['pdf'],allowMultiple:false,withData:true);
    if(result==null)return false;
    final bytes=result.files.single.bytes;
    if(bytes==null||bytes.isEmpty||bytes.length>maxDocumentBytes){
      throw StateError('Choose a signed PDF no larger than 5 MB.');
    }
    if(uid==null||_auth.currentUser?.uid!=uid)throw StateError('School account changed.');
    final response=await _client.put(_endpoint('/v1/staff-contracts/'+Uri.encodeComponent(staffId)),
      headers:await _headers('application/pdf'),body:bytes).timeout(const Duration(seconds:60));
    _verify(response,successCode:201);
    return true;
  }
  Future<bool> saveSignedContract(String staffId) async {
    final uid=_auth.currentUser?.uid;
    final response=await _client.get(_endpoint('/v1/staff-contracts/'+Uri.encodeComponent(staffId)),
      headers:await _headers()).timeout(const Duration(seconds:40));
    _verify(response);
    if(uid==null||_auth.currentUser?.uid!=uid)throw StateError('School account changed.');
    final saved=await FilePicker.platform.saveFile(dialogTitle:'Save signed employment contract',
      fileName:'signed-employment-contract.pdf',bytes:response.bodyBytes);
    return saved!=null;
  }

  Future<bool> uploadSchoolLogo()async{
    if(tenant==null)throw StateError('Registered school required.');
    final chosen=await FilePicker.platform.pickFiles(type:FileType.custom,allowedExtensions:['png'],allowMultiple:false,withData:true);
    if(chosen==null)return false;
    final bytes=chosen.files.single.bytes;
    if(bytes==null||bytes.lengthInBytes<33||bytes.lengthInBytes>1024*1024)throw StateError('Choose a PNG logo no larger than 1 MB.');
    final response=await _client.put(_endpoint('/v1/branding/logo'),headers:await _headers('image/png'),body:bytes).timeout(const Duration(seconds:60));
    _verify(response,successCode:201);
    return true;
  }
  Future<Uint8List> downloadSchoolLogo()async{
    if(tenant==null)throw StateError('Registered school required.');
    final response=await _client.get(_endpoint('/v1/branding/logo'),headers:await _headers()).timeout(const Duration(seconds:25));
    _verify(response);
    return response.bodyBytes;
  }
  Future<Uint8List?> downloadSchoolLogoIfPresent()async{
    if(tenant==null)throw StateError('Registered school required.');
    if(!configured)return null;
    final response=await _client.get(_endpoint('/v1/branding/logo'),headers:await _headers()).timeout(const Duration(seconds:25));
    if(tenant!.uid!=_auth.currentUser?.uid)throw StateError('School session changed.');
    if(response.statusCode==404)return null;
    _verify(response);
    return response.bodyBytes;
  }
  void close() => _client.close();

  Future<Uint8List> downloadFile(String path,{bool parentReadOnly=false}) async {
    if(tenant!=null&&(parentReadOnly||!path.startsWith('schools/${tenant!.schoolId}/')))throw StateError('File is outside the verified school.');
    final response = await _client.get(
      _endpoint(parentReadOnly?'/v1/parent-files':'/v1/files', {'path': path}),
      headers: await _headers(),
    ).timeout(const Duration(seconds: 40));
    _verify(response);
    return response.bodyBytes;
  }

  Future<bool> saveDocumentToDevice(Map<String, dynamic> document,{bool parentReadOnly=false}) async {
    final path = (document['path'] ?? '').toString();
    final name = (document['name'] ?? 'document.pdf')
        .toString().replaceAll(RegExp(r'[/\\\r\n]'), '_');
    final bytes = await downloadFile(path,parentReadOnly:parentReadOnly);
    final savedPath = await FilePicker.platform.saveFile(
      dialogTitle: 'Save student document',
      fileName: name,
      bytes: bytes,
    );
    return savedPath != null;
  }

  /// The Worker refuses deletion of a still-referenced Firestore file.
  Future<void> deleteFile(String path) async {
    if (tenant != null) return; // physical cleanup needs reference-aware server job
    if (!isR2Path(path)) return;
    final response = await _client.delete(
      _endpoint('/v1/files', {'path': path}),
      headers: await _headers(),
    ).timeout(const Duration(seconds: 30));
    _verify(response, successCode: 204);
  }

  static bool isR2Path(String path) =>
      path.startsWith('student-photos/') || path.startsWith('student-documents/') || RegExp(r'^schools/[^/]+/student-(photos|documents)/').hasMatch(path);
}

class UploadedProfilePhoto {
  const UploadedProfilePhoto({required this.path, required this.bytes});
  final String path;
  final Uint8List bytes;
}
