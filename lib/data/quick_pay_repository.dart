import 'package:cloud_firestore/cloud_firestore.dart';
import 'finance_models.dart';
import 'school_tenant_scope.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'school_admin_client.dart';

class QuickPaySnapshot {
  const QuickPaySnapshot({required this.bills,required this.advanceMinor,required this.receipts});
  final List<FinanceBill> bills;
  final int advanceMinor;
  final List<Map<String,dynamic>> receipts;
}
class QuickPayRepository{
  QuickPayRepository({FirebaseFirestore? firestore,SchoolAdminClient? client,this.tenant}):_providedDb=firestore,_client=client??SchoolAdminClient();
  final FirebaseFirestore? _providedDb;
  final SchoolTenantScope? tenant;
  void checkSession(){if(tenant!=null&&(!SchoolTenantScope.financeEnabled||!SchoolTenantScope.quickPayEnabled||FirebaseAuth.instance.currentUser?.uid!=tenant!.uid))throw StateError('School Quick Pay access unavailable.');}
  CollectionReference<Map<String,dynamic>> _collection(String name){checkSession();return tenant?.collection(name)??_db.collection(name);}
  final SchoolAdminClient _client;
  FirebaseFirestore get _db=>_providedDb??FirebaseFirestore.instance;
  static const _server=GetOptions(source:Source.server);
  String newPaymentId()=>_collection('finance_quick_payments').doc().id;
  Future<QuickPaySnapshot> load(String studentId)async{
    checkSession();
    final results=await Future.wait([
      _collection('finance_fee_bills').where('studentId',isEqualTo:studentId).limit(1001).get(_server),
      _collection('finance_student_advances').doc(studentId).get(_server),
      _collection('finance_quick_payments').where('studentId',isEqualTo:studentId).limit(1001).get(_server),
      _collection('finance_quick_reversal_links').where('studentId',isEqualTo:studentId).limit(1001).get(_server),
    ]).timeout(const Duration(seconds:30));
    checkSession();
    if(tenant!=null&&results.any((v)=>v is QuerySnapshot&&(v.metadata.isFromCache||v.metadata.hasPendingWrites)||v is DocumentSnapshot&&(v.metadata.isFromCache||v.metadata.hasPendingWrites)))throw StateError('Quick Pay records could not be verified.');
    final bills=(results[0] as QuerySnapshot<Map<String,dynamic>>).docs;
    final wallet=(results[1] as DocumentSnapshot<Map<String,dynamic>>).data();
    final receipts=(results[2] as QuerySnapshot<Map<String,dynamic>>).docs;
    final reversed=(results[3] as QuerySnapshot<Map<String,dynamic>>).docs;
    final reversedIds=reversed.map((d)=>d.id).toSet();
    if(bills.length>1000||receipts.length>1000||reversed.length>1000)throw StateError('Student has more than 1000 fee records or receipts. Ask the administrator to archive historical records safely.');
    if(tenant!=null){if(wallet!=null&&(wallet['studentId']!=studentId||wallet['balanceMinor'] is! int||(wallet['balanceMinor'] as int)<0))throw StateError('Invalid advance balance.');for(final row in bills){final d=row.data(),total=d['amountMinor'],paid=d['paidMinor'];if(d['billId']!=row.id||d['studentId']!=studentId||total is! int||paid is! int||paid<0||total<paid||d['currency']!='PKR')throw StateError('Inconsistent fee record.');}}
    final all=bills.map(FinanceBill.fromSnapshot).toList()..sort((a,b)=>a.month.compareTo(b.month));
    final history=receipts.map((d)=>{
      'receiptId':d.id,...Map<String,dynamic>.from(d.data()['summary'] as Map),'reversed':reversedIds.contains(d.id),
      'createdAt':(d.data()['createdAt'] as Timestamp?)?.toDate().toIso8601String()??'',
    }).toList()..sort((a,b)=>(b['createdAt'] as String).compareTo(a['createdAt'] as String));
    return QuickPaySnapshot(bills:all,advanceMinor:(wallet?['balanceMinor'] as num?)?.toInt()??0,receipts:history);
  }
  Future<bool> isReversed(String receiptId)async=>(await _collection('finance_quick_reversal_links').doc(receiptId).get(_server).timeout(const Duration(seconds:20))).exists;
  Future<Map<String,dynamic>> receipt(String id,String studentId)async{
    checkSession();final doc=await _collection('finance_quick_payments').doc(id).get(_server);final d=doc.data();if(d==null||doc.metadata.isFromCache||doc.metadata.hasPendingWrites||d['studentId']!=studentId)throw StateError('Receipt unavailable.');final reversed=await isReversed(id);checkSession();return {'receiptId':id,...Map<String,dynamic>.from(d['summary'] as Map),'reversed':reversed};
  }
  Future<Map<String,dynamic>> pay(Map<String,dynamic> request)async{checkSession();final r=await _client.request('quickPay',request,tenant?.schoolId);checkSession();return r;}
}
