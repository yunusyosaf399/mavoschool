import 'dart:typed_data';
import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'analytics_period.dart';
import 'finance_models.dart';
import 'school_print_assets.dart';
import 'authorization_storage.dart';
import 'school_print_identity.dart';
import 'student_documents_repository.dart';
import 'school_tenant_scope.dart';

String ledgerDay(DateTime? d)=>d==null?'Not recorded':d.toUtc().add(const Duration(hours:5)).toIso8601String().substring(0,10);
String ledgerTime(DateTime? d){
  if(d==null)return 'Not recorded';
  final pk=d.toUtc().add(const Duration(hours:5));
  final h=pk.hour%12==0?12:pk.hour%12;
  return '${ledgerDay(d)} · ${h.toString().padLeft(2,'0')}:${pk.minute.toString().padLeft(2,'0')}:${pk.second.toString().padLeft(2,'0')} ${pk.hour<12?'AM':'PM'} PKT';
}
String ledgerType(String s)=>switch(s){'fee'=>'Fee payment','fee_advance'=>'Fee advance','salary'=>'Salary payment','direct_expense'=>'Direct expense','recurring_expense'=>'Recurring expense','fee_reversal'=>'Fee refund / reversal','fee_advance_reversal'=>'Advance refund / reversal','salary_reversal'=>'Salary reversal','recurring_expense_reversal'=>'Recurring expense reversal','direct_expense_reversal'=>'Direct expense reversal',_=>s.replaceAll('_',' ')};

class CashbookEntry {
  const CashbookEntry(this.entry,{this.billMonth='',this.studentId='',this.staffId='',this.className='',this.expenseCategory='',this.quickPaymentId='',this.salaryPaymentId=''});
  factory CashbookEntry.fromSnapshot(DocumentSnapshot<Map<String,dynamic>> d){
    final m=d.data()??(throw StateError('Transaction is unavailable.'));
    String s(String k)=>(m[k]??'').toString();
    final e=FinanceEntry.fromSnapshot(d);
    if(!['credit','debit'].contains(e.direction)||e.amountMinor<=0)throw StateError('Invalid cash ledger entry: '+d.id);
    return CashbookEntry(e,billMonth:s('billMonth'),studentId:s('studentId'),staffId:s('staffId'),className:s('className'),expenseCategory:s('expenseCategory'),quickPaymentId:s('quickPaymentId'),salaryPaymentId:s('salaryPaymentId'));
  }
  // Scalar projection only, encrypted by the account-scoped storage adapter.
  Map<String,dynamic> toCacheRow()=>{
    'id':entry.id,'direction':entry.direction,'category':entry.category,'amountMinor':entry.amountMinor,
    'postedMonth':entry.postedMonth,'sourceId':entry.sourceId,'sourceType':entry.sourceType,
    'displayName':entry.displayName,'createdBy':entry.createdBy,'subcategory':entry.subcategory,
    'description':entry.description,'method':entry.method,'reference':entry.reference,
    'payerName':entry.payerName,'recipientName':entry.recipientName,
    'createdAt':entry.createdAt?.toUtc().toIso8601String(),
    'billMonth':billMonth,'studentId':studentId,'staffId':staffId,'className':className,
    'expenseCategory':expenseCategory,'quickPaymentId':quickPaymentId,'salaryPaymentId':salaryPaymentId,
  };
  factory CashbookEntry.fromCacheRow(Map<String,dynamic> row){
    String s(String k)=>row[k] as String;
    final direction=s('direction'),amount=row['amountMinor'] as int,id=s('id');
    if(id.isEmpty||id.contains('/')||!['credit','debit'].contains(direction)||amount<=0)throw const FormatException('Invalid cashbook checkpoint');
    final time=row['createdAt'];
    final entry=FinanceEntry(id:id,direction:direction,category:s('category'),amountMinor:amount,
      postedMonth:s('postedMonth'),sourceId:s('sourceId'),sourceType:s('sourceType'),displayName:s('displayName'),
      createdBy:s('createdBy'),subcategory:s('subcategory'),description:s('description'),method:s('method'),
      reference:s('reference'),payerName:s('payerName'),recipientName:s('recipientName'),
      createdAt:time==null?null:DateTime.parse(time as String));
    return CashbookEntry(entry,billMonth:s('billMonth'),studentId:s('studentId'),staffId:s('staffId'),
      className:s('className'),expenseCategory:s('expenseCategory'),quickPaymentId:s('quickPaymentId'),salaryPaymentId:s('salaryPaymentId'));
  }
  final FinanceEntry entry;
  final String billMonth,studentId,staffId,className,expenseCategory,quickPaymentId,salaryPaymentId;
  String get receiptId=>salaryPaymentId.isEmpty?entry.id:salaryPaymentId;
  String get type=>ledgerType(entry.sourceType);
  String get searchText=>[
    entry.id,entry.direction,entry.direction=='credit'?'income received cash in':'expense paid cash out',
    type,entry.category,entry.subcategory,expenseCategory,entry.displayName,entry.description,
    entry.payerName,entry.recipientName,entry.reference,entry.method,entry.sourceId,studentId,staffId,className,quickPaymentId,salaryPaymentId,
    entry.postedMonth,financeMonthLabel(entry.postedMonth),billMonth,financeMonthLabel(billMonth),ledgerTime(entry.createdAt),financeMoney(entry.amountMinor),
  ].join(' ').toLowerCase().replaceAll('_',' ');
}
/// Every whitespace-separated term must match. Exact month words/abbreviations
/// match the posted or billed month, rather than fragments of a person's name.
bool cashbookMatches(CashbookEntry row,String query,{String recorder=''}){
  final e=row.entry,hay=row.searchText+' '+recorder.toLowerCase();
  final tokens=query.toLowerCase().trim().split(RegExp(r'\s+')).where((t)=>t.isNotEmpty);
  final periodTerms=<String>[],other=<String>[];
  for(final token in tokens){
    if(financeSearchMonth(token,defaultYear:2000)!=null||RegExp(r'^\d{4}$').hasMatch(token)){periodTerms.add(token);}else{other.add(token);}
  }
  final periods=[e.postedMonth,row.billMonth];
  bool matchesPeriod(String period,String token){
    if(RegExp(r'^\d{4}$').hasMatch(token))return period.startsWith(token+'-');
    final iso=financeSearchMonth(token,defaultYear:2000)!;
    return RegExp(r'^\d{4}-').hasMatch(token)?period==iso:period.length==7&&period.substring(5)==iso.substring(5);
  }
  if(periodTerms.isNotEmpty&&!periods.any((p)=>periodTerms.every((t)=>matchesPeriod(p,t))))return false;
  return other.every((token)=>token=='credit'||token=='debit'?e.direction==token:hay.contains(token));
}
class CashbookTotals{
  const CashbookTotals(this.credit,this.debit);
  factory CashbookTotals.of(Iterable<CashbookEntry> rows){
    var c=0,d=0;
    for(final r in rows){if(r.entry.direction=='credit'){c+=r.entry.amountMinor;}else if(r.entry.direction=='debit'){d+=r.entry.amountMinor;}else{throw StateError('Unknown transaction direction.');}}
    return CashbookTotals(c,d);
  }
  final int credit,debit;
  int get net=>credit-debit;
}
/// One actual salary payment, possibly allocated across several months.
/// The monthly balances are current at preparation, not a historical snapshot.
class SalaryReceipt {
  SalaryReceipt({required this.payments,required this.bills}){
    if(payments.isEmpty||bills.isEmpty)throw ArgumentError('A salary receipt requires saved payments and bills.');
    final staff=payments.first.staffId;
    if(staff.isEmpty||payments.any((p)=>p.staffId!=staff||p.entry.sourceType!='salary'||p.entry.direction!='debit'||p.entry.amountMinor<=0)||bills.any((b)=>b.staffId!=staff||b.paidMinor<0||b.remainingMinor<0))throw ArgumentError('Invalid salary receipt records.');
    final ids=<String>{};
    for(final p in payments){
      if(!ids.add(p.entry.id)||!bills.any((b)=>b.id==p.entry.sourceId&&b.paidMinor>=p.entry.amountMinor))throw ArgumentError('Invalid or duplicate salary allocation.');
      if(p.receiptId!=receiptId)throw ArgumentError('Salary allocations belong to different receipts.');
    }
    for(final b in bills){
      if(allocated(b.id)>b.paidMinor)throw ArgumentError('Receipt exceeds the recorded bill payment.');
    }
  }
  final List<CashbookEntry> payments;
  final List<FinanceBill> bills;
  String get receiptId=>payments.first.receiptId;
  int get paidNow=>payments.fold(0,(n,p)=>n+p.entry.amountMinor);
  int get totalPaid=>bills.fold(0,(n,b)=>n+b.paidMinor);
  int get remaining=>bills.fold(0,(n,b)=>n+b.remainingMinor);
  int allocated(String billId)=>payments.where((p)=>p.entry.sourceId==billId).fold(0,(n,p)=>n+p.entry.amountMinor);
  List<FinanceBill> get printBills{
    final year=ledgerDay(DateTime.now()).substring(0,4);
    return bills.where((b)=>b.remainingMinor>0||allocated(b.id)>0||b.month.startsWith(year+'-')).toList()..sort((a,b)=>a.month.compareTo(b.month));
  }
}

class FinanceDocumentRepository{
  FinanceDocumentRepository({this.tenant});
  final SchoolTenantScope? tenant;
  FirebaseFirestore get _db=>tenant==null?FirebaseFirestore.instance:throw StateError('Legacy finance documents unavailable.');
  void checkTenant(){if(tenant==null||!SchoolTenantScope.financeEnabled||FirebaseAuth.instance.currentUser?.uid!=tenant!.uid)throw StateError('School finance access unavailable.');}
  Future<List<CashbookEntry>> feeReceipts(String billId)async{
    checkTenant();final rows=await analyticsDocuments(tenant!.collection('finance_ledger').where('sourceId',isEqualTo:billId),limit:1000,checkAccount:checkTenant);
    return rows.where((d)=>d.data()['sourceType']=='fee'&&d.data()['direction']=='credit'&&(d.data()['quickPaymentId']??'')=='').map(CashbookEntry.fromSnapshot).toList()..sort((a,b)=>(b.entry.createdAt?.millisecondsSinceEpoch??0).compareTo(a.entry.createdAt?.millisecondsSinceEpoch??0));
  }
  Future<FinancePrintData> feeReceipt(String receiptId,String billId)async{
    checkTenant();final doc=await tenant!.collection('finance_ledger').doc(receiptId).get(_server);checkTenant();
    if(!doc.exists||doc.metadata.isFromCache||doc.metadata.hasPendingWrites)throw StateError('Receipt unavailable.');
    final reversal=await tenant!.collection('finance_reversal_links').doc(receiptId).get(_server);checkTenant();
    if(reversal.exists||reversal.metadata.isFromCache||reversal.metadata.hasPendingWrites)throw StateError('Receipt reversed or status not verified. Use the approved correction record.');
    final row=CashbookEntry.fromSnapshot(doc),e=row.entry;
    final request=doc.data()?['paymentRequest'];
    if(e.sourceType!='fee'||e.direction!='credit'||e.sourceId!=billId||request is! Map||request['amountMinor']!=e.amountMinor||request['billId']!=billId||request['expectedAmountMinor'] is! int||request['expectedPaidMinor'] is! int)throw StateError('Recorded payment cannot be verified.');
    final total=request['expectedAmountMinor'] as int,paid=request['expectedPaidMinor'] as int;
    if(paid<0||total<paid+e.amountMinor)throw StateError('Invalid receipt balances.');
    return FinancePrintData(title:'Fee payment receipt',subtitle:'Receipt: '+e.id,metrics:[('Student',e.displayName),('Student ID',row.studentId),('Class',row.className),('Fee month',row.billMonth),('Payer',e.payerName),('Payment method',e.method),('Received on',ledgerTime(e.createdAt)),('Reference',e.reference),('Amount received',financeMoney(e.amountMinor)),('Bill total at payment',financeMoney(total)),('Previously paid',financeMoney(paid)),('Remaining after payment',financeMoney(total-paid-e.amountMinor))],note:'Recorded payment only. Balances reflect the original transaction, not subsequent payments or adjustments.');
  }
  final _auth=FirebaseAuth.instance;
  String get _uid=>_auth.currentUser?.uid??(throw StateError('Sign in again.'));
  static const _server=GetOptions(source:Source.server);
  Future<List<CashbookEntry>> ledger({int? year,String? sourceType})async{
    final account=_uid;
    void check(){if(_uid!=account)throw StateError('School account changed.');}
    Query<Map<String,dynamic>> q=_db.collection('finance_ledger');
    // Use a single indexed period OR a source type, never a composite fallback.
    if(year!=null)q=AnalyticsPeriod(AnalyticsScope.year,year,1).constrain(q,'postedMonth');
    else if(sourceType!=null)q=q.where('sourceType',isEqualTo:sourceType);
    final docs=await analyticsDocuments(q,checkAccount:check);
    check();
    final rows=docs.map(CashbookEntry.fromSnapshot).where((r)=>sourceType==null||r.entry.sourceType==sourceType).toList();
    rows.sort((a,b){final c=(b.entry.createdAt?.millisecondsSinceEpoch??0).compareTo(a.entry.createdAt?.millisecondsSinceEpoch??0);return c==0?b.entry.id.compareTo(a.entry.id):c;});
    return rows;
  }
  CollectionReference<Map<String,dynamic>> _salaryCollection(String name){if(tenant!=null){checkTenant();if(!SchoolTenantScope.salaryEnabled)throw StateError('Salary management unavailable.');return tenant!.collection(name);}return _db.collection(name);}
  Future<List<CashbookEntry>> employeeTransactions(String staffId)async{
    final account=_uid;
    final docs=await analyticsDocuments(_salaryCollection('finance_ledger').where('staffId',isEqualTo:staffId),limit:10000,
      checkAccount:(){if(_uid!=account)throw StateError('School account changed.');});
    return docs.map(CashbookEntry.fromSnapshot).where((r)=>(r.entry.sourceType=='salary'&&r.entry.direction=='debit')||(r.entry.sourceType=='salary_reversal'&&r.entry.direction=='credit')).toList()
      ..sort((a,b){final c=(b.entry.createdAt?.millisecondsSinceEpoch??0).compareTo(a.entry.createdAt?.millisecondsSinceEpoch??0);return c==0?b.entry.id.compareTo(a.entry.id):c;});
  }
  Future<SalaryReceipt> employeeReceipt(String receiptId)async{
    final account=_uid;
    void check(){if(tenant!=null)checkTenant();if(_uid!=account)throw StateError('School account changed.');}
    final doc=await _salaryCollection('finance_ledger').doc(receiptId).get(_server).timeout(const Duration(seconds:20));
    check();
    if(!doc.exists||tenant!=null&&(doc.metadata.isFromCache||doc.metadata.hasPendingWrites))throw StateError('Salary receipt unavailable.');
    final first=CashbookEntry.fromSnapshot(doc);
    if(first.entry.sourceType!='salary'||first.staffId.isEmpty)throw StateError('Choose a recorded salary payment.');
    final group=first.salaryPaymentId;
    final payments=group.isEmpty?[first]:(await analyticsDocuments(_salaryCollection('finance_ledger').where('salaryPaymentId',isEqualTo:group),limit:100,checkAccount:check)).map(CashbookEntry.fromSnapshot).toList();
    final reversal=await _salaryCollection('finance_reversal_links').doc(first.entry.id).get(_server).timeout(const Duration(seconds:20));
    check();
    if(tenant!=null&&(reversal.metadata.isFromCache||reversal.metadata.hasPendingWrites))throw StateError('Receipt status could not be verified.');
    if(reversal.exists)throw StateError('This salary receipt was reversed. Print its financial correction receipt instead.');
    if(!payments.any((p)=>p.entry.id==first.entry.id))throw StateError('Salary receipt is incomplete.');
    if(tenant!=null){
      if(group.isEmpty)throw StateError('Unverified salary receipt group.');
      final head=await _salaryCollection('finance_ledger').doc(group).get(_server);check();
      if(!head.exists||head.metadata.isFromCache||head.metadata.hasPendingWrites)throw StateError('Salary receipt header unavailable.');
      final raw=head.data()?['salaryRequest'];if(raw is! String)throw StateError('Salary allocation unavailable.');
      final request=jsonDecode(raw) as Map;final expected=request['expected'];
      if(request['staffId']!=first.staffId||request['paymentId']!=group||expected is! List||expected.length!=payments.length||request['amountMinor']!=payments.fold<int>(0,(n,p)=>n+p.entry.amountMinor))throw StateError('Incomplete salary receipt.');
      for(var i=0;i<expected.length;i++){final row=expected[i] as Map;final entryId=i==0?group:group+'_'+i.toString();if(!payments.any((p)=>p.entry.id==entryId&&p.entry.sourceId==row['billId']&&p.entry.amountMinor==row['amountMinor']&&p.entry.method==request['method']))throw StateError('Salary allocation does not match the saved payment.');}
      final reversals=await Future.wait(payments.map((p)=>_salaryCollection('finance_reversal_links').doc(p.entry.id).get(_server)));check();
      if(reversals.any((d)=>d.exists||d.metadata.isFromCache||d.metadata.hasPendingWrites))throw StateError('Salary receipt is reversed or could not be verified.');
    }
    payments.sort((a,b)=>a.billMonth.compareTo(b.billMonth));
    final bills=(await analyticsDocuments(_salaryCollection('finance_salary_bills').where('staffId',isEqualTo:first.staffId),limit:2000,checkAccount:check)).map(FinanceBill.fromSnapshot).toList();
    check();
    return SalaryReceipt(payments:payments,bills:bills);
  }
  Future<({CashbookEntry payment,FinanceBill bill})> salaryReceipt(String receiptId,{required String expectedBillId})async{
    final account=_uid;
    final doc=await _db.collection('finance_ledger').doc(receiptId).get(_server).timeout(const Duration(seconds:20));
    if(!doc.exists||_uid!=account)throw StateError('Recorded salary receipt is unavailable.');
    final payment=CashbookEntry.fromSnapshot(doc);
    if(payment.entry.sourceId!=expectedBillId)throw StateError('Receipt does not match the salary bill.');
    final reversal=await _db.collection('finance_reversal_links').doc(payment.entry.id).get(_server);
    if(reversal.exists)throw StateError('This salary receipt was reversed. Print its correction receipt instead.');
    final bill=await salaryBill(payment);
    if(_uid!=account)throw StateError('School account changed.');
    return (payment:payment,bill:bill);
  }
  Future<FinanceBill> salaryBill(CashbookEntry row)async{
    final account=_uid,e=row.entry;
    if(e.sourceType!='salary'||e.direction!='debit'||e.sourceId.isEmpty)throw ArgumentError('Choose a salary payment.');
    final doc=await _db.collection('finance_salary_bills').doc(e.sourceId).get(_server).timeout(const Duration(seconds:20));
    if(_uid!=account||!doc.exists)throw StateError('Salary bill is not available.');
    final bill=FinanceBill.fromSnapshot(doc);
    if(bill.staffId!=row.staffId||bill.paidMinor<e.amountMinor)throw StateError('Salary payment and bill do not match.');
    return bill;
  }
  Future<StudentFinanceStatement> student(String id)async{
    final account=_uid;
    void check(){if(_uid!=account)throw StateError('School account changed.');}
    final doc=await _db.collection('students').doc(id).get(_server).timeout(const Duration(seconds:20));
    if(!doc.exists||doc.data()?['status']=='draft')throw StateError('Student record is unavailable.');
    final m=doc.data()!,classId=(m['classId']??'').toString();
    final c=classId.isEmpty?null:(await _db.collection('classes').doc(classId).get(_server).timeout(const Duration(seconds:20))).data();
    final label=c==null?classId:[c['name'],c['section']].whereType<String>().where((s)=>s.isNotEmpty).join(' – ');
    final rows=await analyticsDocuments(_db.collection('finance_fee_bills').where('studentId',isEqualTo:id),checkAccount:check);
    final wallet=await _db.collection('finance_student_advances').doc(id).get(_server).timeout(const Duration(seconds:20));
    final purchases=await analyticsDocuments(_db.collection('inventory_sales').where('customerId',isEqualTo:id),checkAccount:check);
    final purchaseDues=<List<String>>[];
    var inventoryDue=0;
    for(final doc in purchases){
      final m=doc.data();
      if(m['customerType']!='student'||m['customerId']!=id)continue;
      final total=m['totalMinor'],rawPaid=m['paidMinor'];
      // Pre-order legacy sales were paid at checkout; new deferred orders
      // require an explicit paid balance. Fail rather than certify uncertain dues.
      final paid=rawPaid??(m['orderId']==null&&m['paymentMethod'] is String&&m['paymentMethod']!='Unpaid'?total:null);
      if(total is! int||paid is! int||total<0||paid<0||paid>total)throw StateError('Invalid student purchase balance: '+doc.id);
      if(total==paid)continue;
      inventoryDue+=total-paid;
      final date=m['soldAt'];
      purchaseDues.add([date is Timestamp?ledgerDay(date.toDate()):'Not recorded',
        (m['department']??'Inventory').toString()+' / '+(m['itemName']??doc.id).toString(),
        financeMoney(total),financeMoney(paid),financeMoney(total-paid)]);
    }
    check();
    final bills=rows.map(FinanceBill.fromSnapshot).toList()..sort((a,b)=>a.month.compareTo(b.month));
    if(bills.any((b)=>b.amountMinor<0||b.paidMinor<0||b.paidMinor>b.amountMinor))throw StateError('Invalid fee balance; accounts review required.');
    return StudentFinanceStatement(StudentDocumentFolder.fromData(id,m,{classId:label}),bills,(wallet.data()?['balanceMinor'] as num?)?.toInt()??0,inventoryDue,purchaseDues:purchaseDues);
  }
}
class StudentFinanceStatement{
  const StudentFinanceStatement(this.student,this.bills,this.advance,this.materialDue,{this.purchaseDues=const []});
  final StudentDocumentFolder student;
  final List<FinanceBill> bills;
  final int advance,materialDue;
  final List<List<String>> purchaseDues;
  int get billed=>bills.fold(0,(n,b)=>n+b.amountMinor);
  int get paid=>bills.fold(0,(n,b)=>n+b.paidMinor);
  int get feeDue=>billed-paid;
  int get due=>feeDue+materialDue;
}

class FinancePrintData{
  const FinancePrintData({required this.title,required this.subtitle,this.intro='',this.metrics=const [],this.headers=const [],this.rows=const [],this.note='',this.landscape=false,this.footerLabel='Confidential | School accounts',this.signatureLabel='Accounts officer'});
  final String title,subtitle,intro,note,footerLabel,signatureLabel;
  final List<(String,String)> metrics;
  final List<String> headers;
  final List<List<String>> rows;
  final bool landscape;
}
FinancePrintData cashbookPrint(List<CashbookEntry> rows,String query,{Map<String,String> recorders=const {}}){
  final total=CashbookTotals.of(rows);
  return FinancePrintData(title:'Cashbook & transaction ledger',subtitle:query.trim().isEmpty?'All recorded finance ledger transactions':'Search: '+query,
    metrics:[('Credit / cash in',financeMoney(total.credit)),('Debit / cash out',financeMoney(total.debit)),('Net movement',financeMoney(total.net)),('Transactions','${rows.length}')],
    headers:['Date / posted month','Name / party','Type / category','Reference / method','Description','Credit','Debit'],
    rows:[for(final r in rows)[ledgerTime(r.entry.createdAt)+' / '+r.entry.postedMonth,
      [r.entry.displayName,r.entry.payerName,r.entry.recipientName].where((s)=>s.isNotEmpty).toSet().join(' / '),
      r.type+' / '+r.entry.category+' '+r.entry.subcategory+' '+r.expenseCategory,
      r.entry.id+' / '+r.entry.reference+' / '+r.entry.method,
      r.entry.description+' | Recorded by: '+(recorders[r.entry.createdBy]??'Unknown account')+' | Source: '+r.entry.sourceId+(r.billMonth.isEmpty?'':' | Bill: '+r.billMonth),
      r.entry.direction=='credit'?financeMoney(r.entry.amountMinor):'',
      r.entry.direction=='debit'?financeMoney(r.entry.amountMinor):'']],
    note:'Cash movement from finance_ledger only. Credit means cash in; debit means cash out. Advances received are included once; advance application is not another receipt. Net is movement, not cash-on-hand or bank balance. Separate inventory registers and unpaid obligations are not included.',landscape:true);
}
FinancePrintData annualPrint(List<CashbookEntry> rows,int year){
  final matched=rows.where((r)=>r.entry.postedMonth.startsWith('$year-')).toList();
  final total=CashbookTotals.of(matched);
  final byMonth=<List<String>>[];
  for(var m=1;m<=12;m++){
    final key=financeMonth(DateTime(year,m)),n=CashbookTotals.of(matched.where((r)=>r.entry.postedMonth==key));
    byMonth.add([financeMonthLabel(key),financeMoney(n.credit),financeMoney(n.debit),financeMoney(n.net)]);
  }
  return FinancePrintData(title:'Annual financial statement',subtitle:'Calendar year $year | Cash basis',
    metrics:[('Total cash receipts',financeMoney(total.credit)),('Total cash payments',financeMoney(total.debit)),('Net cash movement',financeMoney(total.net))],
    headers:['Month','Cash received','Cash paid','Net movement'],rows:byMonth,
    note:'Management statement of recorded school finance cash movements, not an audited balance sheet or profit and loss account. Includes fee advance deposits; excludes unpaid bills and separate inventory transactions. Current year is year-to-date.');
}
FinancePrintData studentFinancePrint(StudentFinanceStatement s,{required bool reminder}){
  final f=s.student;
  final bills=reminder?s.bills.where((b)=>b.remainingMinor>0).toList():s.bills;
  return FinancePrintData(title:reminder?'Outstanding fee reminder':'Student financial clearance statement',
    subtitle:f.name+' | '+f.registrationNo+' | '+f.classLabel,
    intro:reminder?'Dear '+(f.guardianName.isEmpty?'Parent / Guardian':f.guardianName)+',\n\nOur school records show the outstanding amounts detailed below. We kindly request that you arrange settlement or contact the school accounts office if you have already made a payment, need clarification or wish to discuss a payment arrangement. Thank you for your continued cooperation in supporting your child’s education.':'This statement summarizes the recorded fee obligations and inventory purchase dues for the student. It is prepared for accounts verification and authorized clearance review.',
    metrics:[('Fees billed',financeMoney(s.billed)),('Fees settled',financeMoney(s.paid)),('Outstanding fees',financeMoney(s.feeDue)),('Inventory purchase dues',financeMoney(s.materialDue)),('Total recorded dues',financeMoney(s.due)),('Unapplied advance',financeMoney(s.advance))],
    headers:['Billing month / date','Fee / purchase description','Billed','Settled','Outstanding'],
    rows:[for(final b in bills)[financeMonthLabel(b.month),b.title.isEmpty?b.category:b.title,financeMoney(b.amountMinor),financeMoney(b.paidMinor),financeMoney(b.remainingMinor)],...s.purchaseDues],
    note:reminder?'Advance is shown separately and is not automatically deducted. Please quote the admission number when contacting the accounts office. No new charge is created by this letter.':
      'Recorded dues: '+(s.due==0?'zero in the queried fee and inventory purchase records.':'outstanding balances remain.')+' Unapplied advance is separate. This statement does not certify no dues or cover obligations outside the queried registers. Accounts officer must verify all obligations before signing.');
}
FinancePrintData concessionPrint(Map<String,dynamic> row){
  final kind=row['noticeKind'],applied=kind=='applied',reversed=kind=='reversed',posted=applied||reversed;
  final category=const {'scholarship':'Scholarship','sibling_discount':'Sibling discount','concession':'Fee concession','waiver':'Fee waiver'}[row['adjustmentType']]??'Fee concession';
  return FinancePrintData(title:reversed?'Fee adjustment reversal letter':'Fee concession approval letter',
    subtitle:'Reference: '+(row['id']??'').toString()+' | '+(row['studentName']??'').toString(),
    intro:applied?'Dear Parent / Guardian,\n\nThe school has approved and applied the following fee reduction to your child’s specified fee bill. The outstanding balance has been reduced accordingly.':
      reversed?'Dear Parent / Guardian,\n\nThe school has reversed the specified fee reduction. The amount has been restored to the fee bill; payments already received remain unchanged.':
      'Dear Parent / Guardian,\n\nThis historical approval notice records the school’s decision. It does not itself reduce the balance. Please confirm application with the accounts office.',
    metrics:[('Admission no.',(row['admissionNo']??'').toString()),('Fee period',(row['month']??'').toString()),('Adjustment type',category),
      (reversed?'Restored amount':'Approved reduction',financeMoney((row['amountMinor'] as num).toInt())),('Decision date',(row['date']??'').toString()),
      if(posted)...[('Outstanding before',financeMoney((row['payableBeforeMinor'] as num).toInt())),('Outstanding after',financeMoney((row['payableAfterMinor'] as num).toInt()))]],
    note:'Scope: '+(row['scope']??'').toString()+'\n'+(row['note']??'').toString()+
      (posted?'\nThis is a non-cash adjustment, not a payment receipt. Balances shown are at the decision date; subsequent payments or changes are not included.':'\nNotice only — no fee adjustment or cash payment has been posted by this letter.'));
}

typedef _Assets=({ByteData regular,ByteData bold,ByteData arabic,ByteData icon});
abstract final class FinanceReportPdf{
  static const _navy=PdfColor.fromInt(0xff183853);
  static const _teal=PdfColor.fromInt(0xff207976);
  static const _pale=PdfColor.fromInt(0xffedf5f5);
  static Future<Uint8List> build(FinancePrintData data,{RegisteredPrintIdentity? branding,Uint8List? registeredLogo,AppliedAuthorization authorization=const AppliedAuthorization()})async=>compute(_render,(data:data,a:await SchoolPrintAssets.standard(),branding:branding,registeredLogo:registeredLogo,authorization:authorization),debugLabel:'finance-report');
  static pw.Document _doc(_Assets a,String title,{RegisteredPrintIdentity? branding})=>pw.Document(title:title,author:branding?.name??SchoolPrintIdentity.name,
    theme:pw.ThemeData.withFont(base:pw.Font.ttf(a.regular),bold:pw.Font.ttf(a.bold),fontFallback:[pw.Font.ttf(a.arabic)]));
  static pw.MemoryImage _logo(_Assets a)=>pw.MemoryImage(a.icon.buffer.asUint8List(a.icon.offsetInBytes,a.icon.lengthInBytes));
  static pw.Widget _text(String text,{double size=9,bool bold=false,PdfColor color=_navy})=>pw.Text(text,style:pw.TextStyle(fontSize:size,color:color,fontWeight:bold?pw.FontWeight.bold:pw.FontWeight.normal));
  static pw.Widget _header(pw.MemoryImage? logo,String title,{RegisteredPrintIdentity? branding})=>pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[
    pw.Container(height:4,color:_teal),pw.SizedBox(height:7),
    pw.Row(children:[if(logo!=null)...[pw.Image(logo,width:38,height:38,fit:pw.BoxFit.contain),pw.SizedBox(width:8)],pw.Expanded(child:pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[
      _text(branding?.name??SchoolPrintIdentity.name,size:15,bold:true),_text(branding==null?SchoolPrintIdentity.address+' | '+SchoolPrintIdentity.phones:[branding.address,branding.phones].where((s)=>s.isNotEmpty).join(' | '),size:7.5),_text(branding?.email??SchoolPrintIdentity.email,size:7.5),
    ]))]),pw.Divider(color:_teal),_text(title,size:16,bold:true),pw.SizedBox(height:5),
  ]);
  static Future<Uint8List> _render(({FinancePrintData data,_Assets a,RegisteredPrintIdentity? branding,Uint8List? registeredLogo,AppliedAuthorization authorization}) x)async{
    final r=x.data,doc=_doc(x.a,x.data.title,branding:x.branding),logo=x.branding==null?_logo(x.a):x.registeredLogo==null?null:pw.MemoryImage(x.registeredLogo!);
    final sign=x.authorization.signatureBytes==null?null:pw.MemoryImage(x.authorization.signatureBytes!);
    final seal=x.authorization.badgeBytes==null?null:pw.MemoryImage(x.authorization.badgeBytes!);
    final generated=ledgerDay(DateTime.now());
    doc.addPage(pw.MultiPage(pageFormat:r.landscape?PdfPageFormat.a4.landscape:PdfPageFormat.a4,margin:const pw.EdgeInsets.all(27),maxPages:1000,
      header:(_)=>pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[_header(logo,r.title,branding:x.branding),_text(r.subtitle,size:10),_text('Prepared: '+generated+' PKT',size:8)]),
      footer:(c)=>pw.Row(mainAxisAlignment:pw.MainAxisAlignment.spaceBetween,children:[_text(r.footerLabel,size:8),_text('Page ${c.pageNumber} of ${c.pagesCount}',size:8)]),
      build:(_)=>[
        if(r.intro.isNotEmpty)...[pw.SizedBox(height:12),_text(r.intro,size:10)],
        pw.SizedBox(height:9),
        for(var i=0;i<r.metrics.length;i+=2)pw.Row(children:[
          for(final m in r.metrics.skip(i).take(2))pw.Expanded(child:pw.Container(margin:const pw.EdgeInsets.all(3),padding:const pw.EdgeInsets.all(8),color:_pale,
            child:pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[_text(m.$1,size:8),_text(m.$2,size:13,bold:true)]))),
          if(i+1==r.metrics.length)pw.Expanded(child:pw.SizedBox()),
        ]),
        if(r.headers.isNotEmpty&&r.rows.isNotEmpty)...[
          pw.SizedBox(height:10),pw.TableHelper.fromTextArray(headers:r.headers,data:r.rows,
            headerStyle:pw.TextStyle(fontWeight:pw.FontWeight.bold,color:PdfColors.white,fontSize:8),
            headerDecoration:const pw.BoxDecoration(color:_navy),cellStyle:const pw.TextStyle(fontSize:8),
            cellPadding:const pw.EdgeInsets.all(5),oddRowDecoration:const pw.BoxDecoration(color:PdfColors.grey100),
            border:pw.TableBorder.all(color:PdfColors.grey300,width:.4)),
        ],
        if(r.headers.isNotEmpty&&r.rows.isEmpty)_text('No matching records.',size:10),
        pw.SizedBox(height:12),_text(r.note,size:9),
        pw.SizedBox(height:30),pw.Row(mainAxisAlignment:pw.MainAxisAlignment.spaceBetween,crossAxisAlignment:pw.CrossAxisAlignment.end,children:[
          pw.Expanded(child:_text(r.signatureLabel+': __________________')),
          pw.Expanded(child:pw.Column(children:[
            if(sign!=null)...[pw.Image(sign,width:100,height:40,fit:pw.BoxFit.contain),_text(x.authorization.signature?.label??'',size:7)],
            _text('Principal / Owner: __________________'),
          ])),
          if(seal!=null)pw.Expanded(child:pw.Column(children:[pw.Image(seal,width:50,height:50,fit:pw.BoxFit.contain),_text(x.authorization.badge?.label??'',size:7)])),
        ]),
      ]));
    return doc.save();
  }
  static Future<Uint8List> salary(CashbookEntry payment,FinanceBill bill,{bool twoPerPage=true,AppliedAuthorization authorization=const AppliedAuthorization()})=>
    salaryBatch([SalaryReceipt(payments:[payment],bills:[bill])],twoPerPage:twoPerPage,authorization:authorization);

  /// One pair (office left, staff right) per employee. Two pairs can share
  /// a portrait A4 sheet; longer month histories continue on extra pairs.
  static Future<Uint8List> salaryBatch(List<SalaryReceipt> receipts,{bool twoPerPage=true,AppliedAuthorization authorization=const AppliedAuthorization(),RegisteredPrintIdentity? branding,Uint8List? registeredLogo})async{
    if(receipts.isEmpty||receipts.length>100)throw ArgumentError('Select 1–100 salary receipts.');
    if(receipts.map((r)=>r.receiptId).toSet().length!=receipts.length)throw ArgumentError('Duplicate salary receipt.');
    return compute(_salary,(receipts:receipts,a:await SchoolPrintAssets.standard(),twoPerPage:twoPerPage,authorization:authorization,branding:branding,registeredLogo:registeredLogo),debugLabel:'salary-slip');
  }
  static Future<Uint8List> _salary(({List<SalaryReceipt> receipts,_Assets a,bool twoPerPage,AppliedAuthorization authorization,RegisteredPrintIdentity? branding,Uint8List? registeredLogo}) x)async{
    final doc=_doc(x.a,'Salary payment slips'),logo=x.branding==null?_logo(x.a):x.registeredLogo==null?null:pw.MemoryImage(x.registeredLogo!);
    final signature=x.authorization.signatureBytes==null?null:pw.MemoryImage(x.authorization.signatureBytes!);
    final seal=x.authorization.badgeBytes==null?null:pw.MemoryImage(x.authorization.badgeBytes!);
    final parts=<({SalaryReceipt receipt,List<FinanceBill> rows,int part,int count})>[];
    for(final r in x.receipts){
      final rows=r.printBills, count=(rows.length/12).ceil();
      for(var i=0;i<count;i++)parts.add((receipt:r,rows:rows.skip(i*12).take(12).toList(),part:i+1,count:count));
    }
    pw.Widget copy(String title,({SalaryReceipt receipt,List<FinanceBill> rows,int part,int count}) p){
      final r=p.receipt,e=r.payments.first.entry;
      String money(int n)=>financeMoney(n).replaceFirst('Rs ','');
      pw.Widget line(String label,String value)=>pw.Padding(padding:const pw.EdgeInsets.only(bottom:2),child:pw.Text(label+': '+value,style:const pw.TextStyle(fontSize:7.5)));
      return pw.Container(padding:const pw.EdgeInsets.all(7),decoration:pw.BoxDecoration(border:pw.Border.all(color:_navy,width:.7),borderRadius:pw.BorderRadius.circular(3)),child:pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.stretch,mainAxisSize:pw.MainAxisSize.min,children:[
        pw.Row(children:[if(logo!=null)...[pw.Image(logo,width:28,height:28,fit:pw.BoxFit.contain),pw.SizedBox(width:5)],pw.Expanded(child:pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[
          _text(x.branding?.name??SchoolPrintIdentity.name,size:11,bold:true),_text(x.branding?.address??SchoolPrintIdentity.address,size:7),_text(x.branding?.phones??SchoolPrintIdentity.phones,size:6.5),
        ]))]),
        pw.Divider(color:_teal,height:5),
        _text('SALARY PAYMENT SLIP | '+title,size:8.5,bold:true),_text('Confidential · PKR · Part '+p.part.toString()+'/'+p.count.toString(),size:6.5),
        pw.SizedBox(height:3),
        line('Employee',e.displayName+' ('+r.payments.first.staffId+')'),
        line('Receipt',r.receiptId),line('Paid on',ledgerTime(e.createdAt)),
        line('Method',e.method+(e.reference.isEmpty?'':' / '+e.reference)),
        pw.TableHelper.fromTextArray(headers:['Month','Salary','This pay','Paid','Due'],
          data:[for(final b in p.rows)[b.month,money(b.amountMinor),money(r.allocated(b.id)),money(b.paidMinor),money(b.remainingMinor)]],
          headerDecoration:const pw.BoxDecoration(color:_navy),headerStyle:pw.TextStyle(color:PdfColors.white,fontSize:6.7,fontWeight:pw.FontWeight.bold),
          cellStyle:const pw.TextStyle(fontSize:6.7),cellPadding:const pw.EdgeInsets.symmetric(horizontal:2,vertical:2),
          border:pw.TableBorder.all(color:PdfColors.grey300,width:.4)),
        pw.SizedBox(height:4),
        pw.Container(color:_pale,padding:const pw.EdgeInsets.all(4),child:pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[
          _text('Payment received: '+financeMoney(r.paidNow),size:10,bold:true),
          _text('Total paid (all bills): '+financeMoney(r.totalPaid),size:8),
          _text('Total remaining (all bills): '+financeMoney(r.remaining),size:9,bold:true),
        ])),
        _text('Latest recorded balances at '+ledgerDay(DateTime.now())+'. Current year and all older open / allocated months. Totals include all saved bills.',size:6.5),
        pw.SizedBox(height:5),
        pw.Row(children:[
          for(final label in ['Employee sign','Officer sign','School stamp'])pw.Expanded(child:pw.Container(height:40,margin:const pw.EdgeInsets.all(1),padding:const pw.EdgeInsets.all(2),
            decoration:pw.BoxDecoration(border:pw.Border.all(color:PdfColors.grey400,width:.5)),child:pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.center,children:[
              _text(label,size:6.5),
              if(label=='Officer sign'&&signature!=null)...[pw.Image(signature,width:55,height:17,fit:pw.BoxFit.contain),pw.FittedBox(fit:pw.BoxFit.scaleDown,child:_text(x.authorization.signature?.label??'',size:6))],
              if(label=='School stamp'&&seal!=null)pw.Image(seal,width:30,height:24,fit:pw.BoxFit.contain),
            ]))),
        ]),
      ]));
    }
    pw.Widget pair(({SalaryReceipt receipt,List<FinanceBill> rows,int part,int count}) p,double height)=>pw.SizedBox(height:height,child:pw.Row(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[
      for(final title in ['OFFICE COPY','STAFF COPY'])...[
        if(title=='STAFF COPY')pw.SizedBox(width:8),
        pw.Expanded(child:pw.FittedBox(fit:pw.BoxFit.scaleDown,alignment:pw.Alignment.topCenter,child:pw.SizedBox(width:268,child:copy(title,p)))),
      ],
    ]));
    final perPage=x.twoPerPage?2:1;
    for(var i=0;i<parts.length;i+=perPage){
      doc.addPage(pw.Page(pageFormat:PdfPageFormat.a4,margin:const pw.EdgeInsets.all(18),build:(_)=>pw.Column(children:[
        pair(parts[i],x.twoPerPage?390:780),
        if(x.twoPerPage&&i+1<parts.length)...[pw.Divider(color:PdfColors.grey400,height:12),pair(parts[i+1],390)],
      ])));
    }
    return doc.save();
  }
}
