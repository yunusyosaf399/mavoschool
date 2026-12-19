import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:path_provider/path_provider.dart';
import 'school_downloads.dart';

/// Worker headers avoid repeating Firestore reads merely to learn retention.
({DateTime expiresAt,String mode})? voiceRetentionHeaders(Map<String,String> headers){
  final expiry=DateTime.tryParse(headers['x-school-voice-expires']??'');
  final mode=headers['x-school-voice-mode'];
  if(expiry==null||!expiry.isAfter(DateTime.now())||!['played','7days','14days'].contains(mode))return null;
  return (expiresAt:expiry,mode:mode!);
}

/// Decode only retained, unexpired, size-bounded audio. Invalid data is a miss.
Uint8List? retainedVoiceBytes(Map<String,dynamic>? data,{DateTime? now}){
  if(data==null||data['expiry'] is! int||data['expiry']<=(now??DateTime.now()).millisecondsSinceEpoch||
      !['7days','14days'].contains(data['mode'])||data['audio'] is! String)return null;
  try{
    final bytes=base64Decode(data['audio'] as String);
    return bytes.isEmpty||bytes.length>3000000?null:bytes;
  }on FormatException{return null;}
}

/// Encrypted persistent audio; temporary decoded files exist only for
/// playback. Server expiry and owner retention policy remain authoritative.
class VoiceCache {
  static final _valid=RegExp(r'^[A-Za-z0-9_-]{1,128}$');
  static String _key(String thread,String id){
    if(!_valid.hasMatch(thread)||!_valid.hasMatch(id))throw ArgumentError('Invalid voice reference');
    return 'voice/$thread/$id';
  }
  static Future<Directory> _root(String uid)async{
    if(!_valid.hasMatch(uid))throw ArgumentError('Invalid account');
    final dir=await getTemporaryDirectory();
    return Directory('${dir.path}/school-voice-cache-v1/$uid');
  }
  static Future<File> playback(String uid,String thread,String id,Uint8List bytes)async{
    _key(thread,id);
    final root=await _root(uid),dir=Directory('${root.path}/$thread');
    await dir.create(recursive:true);
    final file=File('${dir.path}/$id-${DateTime.now().microsecondsSinceEpoch}.m4a');
    await file.writeAsBytes(bytes,flush:true);
    return file;
  }
  static Future<Map<String,dynamic>?> _data(String uid,String thread,String id)=>
    SchoolDownloads.instance.readChatLocal(uid,_key(thread,id));
  static Future<File?> read(String uid,String thread,String id)async{
    final bytes=retainedVoiceBytes(await _data(uid,thread,id));
    if(bytes==null)return null;
    return playback(uid,thread,id,bytes);
  }
  static Future<bool> available(String uid,String thread,String id)=>
    SchoolDownloads.instance.hasChatLocal(uid,_key(thread,id));
  static Future<bool> store(String uid,String thread,String id,Uint8List bytes,DateTime expiry,String mode)async{
    if(!expiry.isAfter(DateTime.now())||bytes.isEmpty||bytes.length>3000000||
        !['7days','14days'].contains(mode))return false;
    // The upload/download endpoint already authorized these bytes. A valid
    // previously verified account lease is still required by local storage.
    return SchoolDownloads.instance.saveChatLocal(uid,_key(thread,id),
      {'audio':base64Encode(bytes),'expiry':expiry.millisecondsSinceEpoch,'mode':mode},expiry,server:false);
  }
  static Future<void> remove(String uid,String thread,String id)async{
    try{
      await SchoolDownloads.instance.removeChatLocal(uid,_key(thread,id));
      final root=await _root(uid),dir=Directory('${root.path}/$thread');
      if(await dir.exists())await for(final e in dir.list()){
        if(e is File&&e.uri.pathSegments.last.startsWith('$id-')){try{await e.delete();}catch(_){}}
      }
    }catch(_){}
  }
  static Future<void> clear(String uid)async{
    try{
      await SchoolDownloads.instance.removeChatLocal(uid,'voice/',prefix:true);
      final root=await _root(uid);if(await root.exists())await root.delete(recursive:true);
    }catch(_){}
  }
  static Future<void> prune(String uid)async{
    try{
      await SchoolDownloads.instance.pruneChatLocal(uid);
      final root=await _root(uid);if(!await root.exists())return;
      await for(final e in root.list(recursive:true,followLinks:false)){
        if(e is File){try{if((await e.lastModified()).isBefore(DateTime.now().subtract(const Duration(hours:1))))await e.delete();}catch(_){}}
      }
    }catch(_){}
  }
}
