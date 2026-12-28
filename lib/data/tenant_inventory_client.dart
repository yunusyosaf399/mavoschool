import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:firebase_auth/firebase_auth.dart';
import 'school_admin_client.dart';

typedef InventoryTransport = Future<Map<String,dynamic>> Function(String action, Map<String,dynamic> values, String schoolId);

/// Explicit session-bound transport. No direct Firestore fallback.
class TenantInventoryClient {
  TenantInventoryClient({required this.schoolId,required this.accountUid,this.role='owner',InventoryTransport? transport,String? Function()? currentUid})
      : _transport=transport??((action,values,school)=>SchoolAdminClient().request(action,values,school)),
        _currentUid=currentUid??(()=>FirebaseAuth.instance.currentUser?.uid) {
    if(!RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(schoolId)||accountUid.isEmpty||!const ['owner','inventory_manager','canteen_seller'].contains(role)) {
      throw ArgumentError('Invalid inventory session');
    }
  }
  final String schoolId,accountUid,role;
  final InventoryTransport _transport;
  final String? Function() _currentUid;
  final _pending=<String,String>{};
  final _changes=StreamController<void>.broadcast();
  Stream<void> get changes=>_changes.stream;
  void _verify(){
    if(_currentUid()!=accountUid)throw StateError('Inventory session changed');
  }
  Future<Map<String,dynamic>> request(String action,[Map<String,dynamic> values=const {}])async{
    _verify();
    final data=await _transport(role=='owner'?action:'inventoryMember',
      {...values,if(role!='owner')...{'memberAction':action,'memberRole':role}},schoolId);
    _verify();
    return data;
  }
  /// Preserve the same request ID on a retry after an uncertain result.
  Future<Map<String,dynamic>> write(String action,Map<String,dynamic> values)async{
    _verify();
    final key=jsonEncode([action,values]);
    final id=_pending.putIfAbsent(key,(){
      final random=Random.secure();
      return List.generate(24,(_)=>random.nextInt(256).toRadixString(16).padLeft(2,'0')).join();
    });
    final result=await request(action,{...values,'requestId':id});
    _pending.remove(key);
    _changes.add(null);
    return result;
  }
  Future<List<Map<String,dynamic>>> rows(String action)async{
    final result=await request(action);
    if(result['limited']==true)throw StateError('Inventory result limit reached. Contact support before proceeding.');
    final rows=result['rows'];
    if(rows is! List)throw StateError('Invalid inventory response');
    return rows.map((r)=>Map<String,dynamic>.from(r as Map)).toList();
  }
}
