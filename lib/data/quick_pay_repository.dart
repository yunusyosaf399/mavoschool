import 'package:cloud_firestore/cloud_firestore.dart';
import 'finance_models.dart';
import 'school_admin_client.dart';

class QuickPaySnapshot {
  const QuickPaySnapshot({required this.bills,required this.advanceMinor,required this.receipts});
  final List<FinanceBill> bills;
  final int advanceMinor;
  final List<Map<String,dynamic>> receipts;
}
class QuickPayRepository{
  QuickPayRepository({FirebaseFirestore? firestore,SchoolAdminClient? client}):_providedDb=firestore,_client=client??SchoolAdminClient();
  final FirebaseFirestore? _providedDb;
  final SchoolAdminClient _client;
  FirebaseFirestore get _db=>_providedDb??FirebaseFirestore.instance;
  static const _server=GetOptions(source:Source.server);
  String newPaymentId()=>_db.collection('finance_quick_payments').doc().id;
  Future<QuickPaySnapshot> load(String studentId)async{
    final results=await Future.wait([
      _db.collection('finance_fee_bills').where('studentId',isEqualTo:studentId).limit(1001).get(_server),
      _db.collection('finance_student_advances').doc(studentId).get(_server),
      _db.collection('finance_quick_payments').where('studentId',isEqualTo:studentId).limit(1001).get(_server),
      _db.collection('finance_quick_reversal_links').where('studentId',isEqualTo:studentId).limit(1001).get(_server),
    ]).timeout(const Duration(seconds:30));
    final bills=(results[0] as QuerySnapshot<Map<String,dynamic>>).docs;
    final wallet=(results[1] as DocumentSnapshot<Map<String,dynamic>>).data();
    final receipts=(results[2] as QuerySnapshot<Map<String,dynamic>>).docs;
    final reversed=(results[3] as QuerySnapshot<Map<String,dynamic>>).docs;
    final reversedIds=reversed.map((d)=>d.id).toSet();
    if(bills.length>1000||receipts.length>1000||reversed.length>1000)throw StateError('Student has more than 1000 fee records or receipts. Ask the administrator to archive historical records safely.');
    final all=bills.map(FinanceBill.fromSnapshot).toList()..sort((a,b)=>a.month.compareTo(b.month));
    final history=receipts.map((d)=>{
      'receiptId':d.id,...Map<String,dynamic>.from(d.data()['summary'] as Map),'reversed':reversedIds.contains(d.id),
      'createdAt':(d.data()['createdAt'] as Timestamp?)?.toDate().toIso8601String()??'',
    }).toList()..sort((a,b)=>(b['createdAt'] as String).compareTo(a['createdAt'] as String));
    return QuickPaySnapshot(bills:all,advanceMinor:(wallet?['balanceMinor'] as num?)?.toInt()??0,receipts:history);
  }
  Future<bool> isReversed(String receiptId)async=>(await _db.collection('finance_quick_reversal_links').doc(receiptId).get(_server).timeout(const Duration(seconds:20))).exists;
  Future<Map<String,dynamic>> pay(Map<String,dynamic> request)=>_client.request('quickPay',request);
}
