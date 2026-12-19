import 'dart:typed_data';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'student_photo_cache.dart';
import 'database_usage.dart';

/// One bounded, account-scoped RAM cache for all account avatars. A cache miss
/// is server-authorized; no per-avatar snapshot listeners or plaintext files.
class AccountPictureCache extends ChangeNotifier{
  AccountPictureCache({StudentPhotoCache? storage,Future<Uint8List?> Function(String,String)? loader}):
    _storage=storage??StudentPhotoCache(maxEntries:150,maxBytes:12*1024*1024),_loader=loader??_readServer;
  static final shared=AccountPictureCache();
  final StudentPhotoCache _storage;
  final Future<Uint8List?> Function(String,String) _loader;
  final _versions=<String,int>{};
  int _serial=0,_epoch=0;
  int revision(String target)=>_versions[target]??_epoch;
  void clear(){_storage.clear();_versions.clear();_epoch=++_serial;notifyListeners();}
  void invalidate(String target){_storage.invalidate(target);_versions[target]=++_serial;notifyListeners();}
  Future<Uint8List?> get(String account,String target)=>_storage.get(account:account,id:target,load:()=>_loader(account,target));
  static Future<Uint8List?> _readServer(String account,String target)async{
    if(FirebaseAuth.instance.currentUser?.uid!=account)return null;
    final doc=await FirebaseFirestore.instance.collection('account_pictures').doc(target)
      .get(const GetOptions(source:Source.server)).timeout(const Duration(seconds:10));
    DatabaseUsage.instance.record('Account pictures',reads:1,queries:1);
    if(FirebaseAuth.instance.currentUser?.uid!=account||doc.metadata.isFromCache||doc.metadata.hasPendingWrites)return null;
    final value=doc.data()?['image'];
    return value is Blob&&value.bytes.length<=102400?value.bytes:null;
  }
}
