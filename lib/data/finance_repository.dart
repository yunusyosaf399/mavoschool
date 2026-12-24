import 'database_usage.dart';
import 'dart:async';
import 'school_sync_session.dart';
import 'finance_history_query.dart';
import 'history_cursor.dart';
import 'analytics_period.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import 'finance_models.dart';
import 'school_tenant_scope.dart';
import 'recurring_scholarship.dart';
import 'school_admin_client.dart';
import 'finance_scheduler_models.dart';
import 'finance_schedule_zones.dart';
import 'school_repository.dart';
import 'staff_repository.dart';

String financeFeeId(String month, String kind, String studentId) =>
    'FEE-${month.replaceAll('-', '')}-$kind-$studentId';
String financeSalaryId(String month, String staffId) =>
    'SAL-${month.replaceAll('-', '')}-$staffId';
String financeExpenseId(String month, String planId) =>
    'EXP-${month.replaceAll('-', '')}-$planId';

/// Integer minor units, oldest outstanding month first.
List<Map<String,dynamic>> allocateEmployeeSalary(List<FinanceBill> bills,int amount){
  if(amount<=0)throw ArgumentError('Enter a positive salary payment.');
  final sorted=[...bills]..sort((a,b){final c=a.month.compareTo(b.month);return c==0?a.id.compareTo(b.id):c;});
  var remaining=amount;
  final result=<Map<String,dynamic>>[];
  for(final b in sorted){
    if(b.paidMinor<0||b.remainingMinor<0||!RegExp(r'^\d{4}-(0[1-9]|1[0-2])$').hasMatch(b.month))throw StateError('Invalid salary bill.');
    if(remaining<=0||b.remainingMinor<=0)continue;
    final paid=remaining<b.remainingMinor?remaining:b.remainingMinor;
    result.add({'billId':b.id,'amountMinor':paid,'paidMinor':b.paidMinor,'totalMinor':b.amountMinor});
    remaining-=paid;
  }
  if(remaining!=0)throw ArgumentError('Payment exceeds outstanding salary.');
  return result;
}

class FinanceGenerationResult {
  const FinanceGenerationResult({
    this.created = 0,
    this.existing = 0,
    this.missingSetup = 0,
  });
  final int created;
  final int existing;
  final int missingSetup;
}

class FinanceRepository {
  FinanceRepository({FirebaseFirestore? firestore, FirebaseAuth? auth,this.tenant})
      : _givenDb = firestore, _givenAuth = auth;

  final FirebaseFirestore? _givenDb;
  final FirebaseAuth? _givenAuth;
  // Lazy initialization allows UI/widget tests to inject fake repository methods.
  final SchoolTenantScope? tenant;
  late final FirebaseFirestore _legacyDb = _givenDb ?? FirebaseFirestore.instance;
  FirebaseFirestore get _db=>tenant==null?_legacyDb:throw StateError('Legacy finance database unavailable for registered schools.');
  void checkTenant(){if(tenant!=null&&(!SchoolTenantScope.financeEnabled||_auth.currentUser?.uid!=tenant!.uid))throw StateError('School finance access unavailable.');}
  CollectionReference<Map<String,dynamic>> _collection(String name){checkTenant();return tenant?.collection(name)??_db.collection(name);}
  Future<Map<String,dynamic>> _request(String action,Map<String,dynamic> data)async{
    checkTenant();final result=await SchoolAdminClient().request(action,data,tenant!.schoolId);checkTenant();return result;
  }
  static String? rateVersion(dynamic t){if(t is! Timestamp)return null;final second=DateTime.fromMillisecondsSinceEpoch(t.seconds*1000,isUtc:true).toIso8601String().split('.').first;return '$second.${t.nanoseconds.toString().padLeft(9,'0')}Z';}
  String newFeeOperation()=>feeBills.doc().id;
  Future<void> setTenantTuition({required String classId,required int amountMinor,required dynamic expected})async{await _request('financeSetTuition',{'classId':classId,'amountMinor':amountMinor,'expectedUpdatedAt':rateVersion(expected)});}
  Future<String> collectTenantFee({required FinanceBill bill,required String operationId,required int amountMinor,required String method,String reference='',String notes='',String payerName=''})async{
    final r=await _request('financeCollectFee',{'billId':bill.id,'paymentId':operationId,'amountMinor':amountMinor,'expectedPaidMinor':bill.paidMinor,'expectedAmountMinor':bill.amountMinor,'method':method,'reference':reference,'notes':notes,'payerName':payerName});return r['receiptId'] as String;
  }
  Future<int> createTenantOneTimeFees({required String groupId,required String month,required String category,required String description,required int amountMinor,required List<StudentRecord> students})async{
    if(students.isEmpty||students.length>100)throw StateError('Select 1–100 students per one-time fee batch.');
    final r=await _request('financeOneTimeFees',{'groupId':groupId,'month':month,'category':category,'description':description,'amountMinor':amountMinor,'studentIds':students.map((s)=>s.id).toList()});return (r['created'] as int)+(r['existing'] as int);
  }
  late final FirebaseAuth _auth = _givenAuth ?? FirebaseAuth.instance;

  CollectionReference<Map<String, dynamic>> get tuitionRates =>
      _collection('finance_tuition_rates');
  CollectionReference<Map<String, dynamic>> get transportRates =>
      _collection('finance_transport_rates');
  CollectionReference<Map<String, dynamic>> get salaryRates =>
      _collection('finance_salary_rates');
  CollectionReference<Map<String, dynamic>> get recurringPlans =>
      _collection('finance_recurring_plans');

  CollectionReference<Map<String, dynamic>> get feeBills =>
      _collection('finance_fee_bills');
  CollectionReference<Map<String, dynamic>> get salaryBills =>
      _collection('finance_salary_bills');
  CollectionReference<Map<String, dynamic>> get recurringBills =>
      _collection('finance_recurring_bills');
  CollectionReference<Map<String, dynamic>> get ledger =>
      _collection('finance_ledger');

  String get _uid {
    checkTenant();
    final uid = _auth.currentUser?.uid;
    if (uid == null) throw StateError('Sign in before recording finances.');
    return uid;
  }

  Future<List<StudentRecord>> loadStudents() async {
    if(tenant!=null){final docs=await analyticsDocuments(_collection('students').where('active',isEqualTo:true),limit:2000,checkAccount:checkTenant);return docs.where((d)=>d.data()['status']=='admitted').map(StudentRecord.fromSnapshot).toList()..sort((a,b)=>a.fullName.compareTo(b.fullName));}
    final snapshot = await _collection('students')
        .orderBy('fullName')
        .limit(1000)
        .get(const GetOptions(source: Source.server));
    return snapshot.docs.map(StudentRecord.fromSnapshot)
        .where((s) => s.active && !s.isDraft)
        .toList();
  }

  Future<List<SchoolClass>> loadClasses() async {
    if(tenant!=null){final docs=await analyticsDocuments(_collection('classes'),limit:300,checkAccount:checkTenant);return docs.where((d)=>d.data()['active']==true).map(SchoolClass.fromSnapshot).toList()..sort((a,b)=>a.label.compareTo(b.label));}
    final snap = await _collection('classes')
        .get(const GetOptions(source: Source.server));
    final classes = snap.docs.map(SchoolClass.fromSnapshot)
        .where((item) => item.active).toList();
    classes.sort((a, b) => a.label.compareTo(b.label));
    return classes;
  }

  Future<List<StaffMember>> loadTeachers() async {
    if(tenant!=null){if(!SchoolTenantScope.salaryEnabled)return [];final docs=await analyticsDocuments(_collection('staff').where('roleType',isEqualTo:'teacher'),limit:1000,checkAccount:checkTenant);return docs.map(StaffMember.fromSnapshot).where((s)=>s.active).toList();}
    final snap = await _db.collection('staff')
        .where('roleType', isEqualTo: 'teacher')
        .limit(500)
        .get(const GetOptions(source: Source.server));
    return snap.docs.map(StaffMember.fromSnapshot)
        .where((s) => s.active).toList();
  }

  Future<Map<String, Map<String, dynamic>>> _rates(
      CollectionReference<Map<String, dynamic>> source) async {
    if(tenant!=null){final docs=await analyticsDocuments(source,limit:2000,checkAccount:checkTenant);return {for(final d in docs)d.id:d.data()};}
    final snap = await source.limit(1000)
        .get(const GetOptions(source: Source.server));
    return {for (final d in snap.docs) d.id: d.data()};
  }

  Future<Map<String, Map<String, dynamic>>> loadTuitionRates() =>
      _rates(tuitionRates);
  Future<Map<String, Map<String, dynamic>>> loadTransportRates() =>
      _rates(transportRates);
  Future<Map<String, Map<String, dynamic>>> loadSalaryRates() =>
      _rates(salaryRates);

  Future<void> setTuition({
    required SchoolClass schoolClass,
    required int amountMinor,
  }) async {
    if(tenant!=null)throw StateError('Use the verified tuition rate editor.');
    if (amountMinor <= 0) throw ArgumentError('Tuition must be positive.');
    final ref = tuitionRates.doc(schoolClass.id);
    final uid = _uid;
    await _db.runTransaction((tx) async {
      final previous = await tx.get(ref);
      tx.set(ref, {
        'classId': schoolClass.id,
        'className': schoolClass.label,
        'amountMinor': amountMinor,
        'currency': 'PKR',
        'updatedBy': uid,
        'updatedAt': FieldValue.serverTimestamp(),
        if (!previous.exists)
          'createdAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    });
  }

  Future<int> setTransport({
    required List<StudentRecord> students,
    required Map<String, SchoolClass> classes,
    required int amountMinor,
  }) async {
    if (amountMinor < 0) throw ArgumentError('Amount cannot be negative.');
    if (students.isEmpty) throw ArgumentError('Choose students first.');
    if(tenant!=null){var saved=0;for(var i=0;i<students.length;i+=100){final r=await _request('financeSetTransport',{'studentIds':students.skip(i).take(100).map((s)=>s.id).toList(),'amountMinor':amountMinor});saved+=r['saved'] as int;}return saved;}
    final uid = _uid;
    var saved = 0;
    for (var start = 0; start < students.length; start += 300) {
      final batch = _db.batch();
      for (final student in students.skip(start).take(300)) {
        batch.set(transportRates.doc(student.id), {
          'studentId': student.id,
          'studentName': student.fullName,
          'classId': student.classId,
          'className': classes[student.classId]?.label ?? student.classId,
          'amountMinor': amountMinor,
          'active': amountMinor > 0,
          'currency': 'PKR',
          'updatedBy': uid,
          'updatedAt': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));
        saved++;
      }
      await batch.commit();
    }
    return saved;
  }

  /// No ledger entry is created while fees are generated.
  /// Deterministic IDs make repeating the operation safe.
  Future<FinanceGenerationResult> generateFees({
    required String month,
    required bool tuition,
    required bool transport,
  }) async {
    if(tenant!=null){
      if(!tuition&&!transport)throw ArgumentError('Select tuition or transport.');
      final students=await loadStudents(),classes=(await loadClasses()).map((c)=>c.id).toSet();final eligible=students.where((s)=>classes.contains(s.classId)).toList();
      var created=0,existing=0,missing=0;
      for(var i=0;i<eligible.length;i+=50){final r=await _request('financeGenerateFees',{'month':month,'tuition':tuition,'transport':transport,'studentIds':eligible.skip(i).take(50).map((s)=>s.id).toList()});created+=r['created'] as int;existing+=r['existing'] as int;missing+=r['missingSetup'] as int;}
      return FinanceGenerationResult(created:created,existing:existing,missingSetup:missing);
    }
    _requireGenerationMonth(month);
    if (!tuition && !transport) {
      throw ArgumentError('Select tuition, transport, or both.');
    }
    // Start independent setup reads together instead of waiting for four
    // separate network round trips.
    final studentsRequest = loadStudents();
    final classesRequest = loadClasses();
    final tuitionRequest = tuition
        ? loadTuitionRates()
        : Future.value(<String, Map<String, dynamic>>{});
    final transportRequest = transport
        ? loadTransportRates()
        : Future.value(<String, Map<String, dynamic>>{});
    final students = await studentsRequest;
    final classes = {for (final c in await classesRequest) c.id: c};
    final tuitionSetup = await tuitionRequest;
    final transportSetup = await transportRequest;
    final prepared = <({String id, Map<String, dynamic> data})>[];
    var missing = 0;
    final uid = _uid;
    for (final student in students) {
      if (!classes.containsKey(student.classId)) continue;
      for (final kind in ['tuition', 'transport']) {
        if (kind == 'tuition' && !tuition ||
            kind == 'transport' && !transport) continue;
        final source = kind == 'tuition'
            ? tuitionSetup[student.classId]
            : transportSetup[student.id];
        final amount = (source?['amountMinor'] as num?)?.toInt() ?? 0;
        if (amount <= 0 || (kind == 'transport' && source?['active'] == false)) {
          missing++;
          continue;
        }
        final id = financeFeeId(month, kind, student.id);
        prepared.add((id: id, data: {
          'billId': id,
          'month': month,
          'category': kind,
          'subcategory': '',
          'title': kind == 'tuition' ? 'Monthly tuition' : 'Monthly transport',
          'description': '',
          'studentId': student.id,
          'studentName': student.fullName,
          'rollNo': student.rollNo,
          'classId': student.classId,
          'className': classes[student.classId]!.label,
          'amountMinor': amount,
          'paidMinor': 0,
          'status': 'unpaid',
          'currency': 'PKR',
          'sourceRateId': kind == 'tuition' ? student.classId : student.id,
          'generatedBy': uid,
          'createdAt': FieldValue.serverTimestamp(),
          'updatedAt': FieldValue.serverTimestamp(),
        }));
      }
    }
    var created = 0;
    var existing = 0;
    // Read-before-write for every transaction; no paid amounts are overwritten.
    // Keep security-rule document lookups below the multi-write limit.
    for (var start = 0; start < prepared.length; start += 8) {
      final part = prepared.skip(start).take(8).toList();
      final counts = await _db.runTransaction((tx) async {
        final existingDocs = await Future.wait(
          part.map((item) => tx.get(feeBills.doc(item.id))),
        );
        final pending=<({String id,Map<String,dynamic> data})>[];
        for(var i=0;i<part.length;i++){
          if(existingDocs[i].exists)continue;
          final item=part[i],data=Map<String,dynamic>.of(item.data);
          final policy=await tx.get(_db.collection('finance_recurring_scholarships').doc('${data['studentId']}_${data['category']}'));
          final period=recurringScholarshipPeriod(data,policy.data());
          if(period!=null){
            final rate=await tx.get((data['category']=='tuition'?tuitionRates:transportRates).doc(data['sourceRateId'] as String));
            final live=rate.data();
            if(live==null||live['amountMinor'] is! int||data['category']=='transport'&&live['active']==false)throw StateError('Fee rate changed. Refresh and retry.');
            data['amountMinor']=live['amountMinor'];
            data.addAll(recurringScholarshipFields(data,period));
          }
          pending.add((id:item.id,data:data));
        }
        var newCount = 0;
        for (final item in pending) {
          tx.set(feeBills.doc(item.id), item.data);
          newCount++;
        }
        return newCount;
      });
      created += counts;
      existing += part.length - counts;
    }
    return FinanceGenerationResult(
      created: created, existing: existing, missingSetup: missing);
  }

  Future<int> createOneTimeFees({
    required String category,
    required String description,
    required int amountMinor,
    required List<StudentRecord> students,
    required Map<String, SchoolClass> classes,
  }) async {
    if(tenant!=null)throw StateError('Use the verified one-time fee editor.');
    if (!financeOneTimeCategories.contains(category)) {
      throw ArgumentError('Select an approved one-time fee category.');
    }
    if (category == 'Other' && description.trim().isEmpty) {
      throw ArgumentError('A description is required for Other fees.');
    }
    if (students.isEmpty || amountMinor <= 0) {
      throw ArgumentError('Choose students and a positive fee.');
    }
    final groupId = feeBills.doc().id;
    final uid = _uid;
    final month = financeMonth(DateTime.now());
    for (var start = 0; start < students.length; start += 300) {
      final batch = _db.batch();
      for (final student in students.skip(start).take(300)) {
        final ref = feeBills.doc('ONE-$groupId-${student.id}');
        batch.set(ref, {
          'billId': ref.id,
          'batchId': groupId,
          'month': month,
          'category': 'one_time',
          'subcategory': category,
          'title': category,
          'description': description.trim(),
          'studentId': student.id,
          'studentName': student.fullName,
          'rollNo': student.rollNo,
          'classId': student.classId,
          'className': classes[student.classId]?.label ?? student.classId,
          'amountMinor': amountMinor,
          'paidMinor': 0,
          'status': 'unpaid',
          'currency': 'PKR',
          'generatedBy': uid,
          'createdAt': FieldValue.serverTimestamp(),
          'updatedAt': FieldValue.serverTimestamp(),
        });
      }
      await batch.commit();
    }
    return students.length;
  }

  Future<void> setTenantSalary({required StaffMember teacher,required int basicMinor,required int allowanceMinor,required int bonusMinor,required String notes,required dynamic expected})async{
    if(!SchoolTenantScope.salaryEnabled)throw StateError('Salary management unavailable.');
    await _request('financeSetSalary',{'staffId':teacher.id,'basicMinor':basicMinor,'allowanceMinor':allowanceMinor,'bonusMinor':bonusMinor,'notes':notes,'expectedUpdatedAt':rateVersion(expected)});
  }
  Future<void> setSalary({
    required StaffMember teacher,
    required int basicMinor,
    required int allowanceMinor,
    required int bonusMinor,
    required String notes,
  }) async {
    if(tenant!=null)throw StateError('Use the verified salary rate editor.');
    if (!teacher.isTeacher || !teacher.active ||
        basicMinor <= 0 || allowanceMinor < 0 || bonusMinor < 0) {
      throw ArgumentError('Enter a valid active teacher and salary amounts.');
    }
    await salaryRates.doc(teacher.id).set({
      'staffId': teacher.id,
      'staffName': teacher.fullName,
      'basicMinor': basicMinor,
      'allowanceMinor': allowanceMinor,
      'bonusMinor': bonusMinor,
      'amountMinor': basicMinor + allowanceMinor + bonusMinor,
      'notes': notes.trim(),
      'currency': 'PKR',
      'updatedBy': _uid,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  Future<FinanceGenerationResult> generateSalaries(String month) async {
    if(tenant!=null){if(!SchoolTenantScope.salaryEnabled)throw StateError('Salary management unavailable.');final teachers=await loadTeachers();var created=0,existing=0,missing=0;for(var i=0;i<teachers.length;i+=50){final r=await _request('financeGenerateSalaries',{'month':month,'staffIds':teachers.skip(i).take(50).map((s)=>s.id).toList()});created+=r['created'] as int;existing+=r['existing'] as int;missing+=r['missingSetup'] as int;}return FinanceGenerationResult(created:created,existing:existing,missingSetup:missing);}
    _requireGenerationMonth(month);
    final teachersRequest = loadTeachers();
    final ratesRequest = loadSalaryRates();
    final teachers = await teachersRequest;
    final rates = await ratesRequest;
    final uid = _uid;
    final prepared = <({String id, Map<String, dynamic> data})>[];
    var missing = 0;
    for (final teacher in teachers) {
      final rate = rates[teacher.id];
      final amount = (rate?['amountMinor'] as num?)?.toInt() ?? 0;
      if (amount <= 0) { missing++; continue; }
      final id = financeSalaryId(month, teacher.id);
      prepared.add((id: id, data: {
        'billId': id,
        'month': month,
        'category': 'salary',
        'title': 'Monthly salary',
        'staffId': teacher.id,
        'staffName': teacher.fullName,
        'basicMinor': (rate?['basicMinor'] as num?)?.toInt() ?? 0,
        'allowanceMinor': (rate?['allowanceMinor'] as num?)?.toInt() ?? 0,
        'bonusMinor': (rate?['bonusMinor'] as num?)?.toInt() ?? 0,
        'description': (rate?['notes'] as String?) ?? '',
        'amountMinor': amount,
        'paidMinor': 0,
        'status': 'unpaid',
        'currency': 'PKR',
        'generatedBy': uid,
        'createdAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      }));
    }
    var created = 0;
    for (var start = 0; start < prepared.length; start += 30) {
      final chunk = prepared.skip(start).take(30).toList();
      created += await _db.runTransaction((tx) async {
        final existing = await Future.wait(
          chunk.map((item) => tx.get(salaryBills.doc(item.id))),
        );
        var added = 0;
        for (var i = 0; i < chunk.length; i++) {
          if (existing[i].exists) continue;
          tx.set(salaryBills.doc(chunk[i].id), chunk[i].data);
          added++;
        }
        return added;
      });
    }
    return FinanceGenerationResult(
      created: created, existing: prepared.length - created,
      missingSetup: missing);
  }

  Future<String> tenantExpense(String action,Map<String,dynamic> data)async{
    if(tenant==null||!SchoolTenantScope.expensesEnabled)throw StateError('School expense management unavailable.');
    final r=await _request(action,data);return r['id'] as String;
  }
  Future<void> disableTenantExpense(String planId)async{
    final ref=recurringPlans.doc(planId),d=await ref.get(const GetOptions(source:Source.server));checkTenant();
    if(!d.exists||d.metadata.isFromCache||d.metadata.hasPendingWrites)throw StateError('Expense plan unavailable.');
    await _request('expenseDisablePlan',{'planId':planId,'expectedUpdatedAt':rateVersion(d.data()?['updatedAt'])});
  }
  Future<String> payTenantExpense({required FinanceBill bill,required String operationId,required int amountMinor,required String method,String reference='',String notes=''})=>tenantExpense('expensePayBill',{'billId':bill.id,'operationId':operationId,'amountMinor':amountMinor,'expectedPaidMinor':bill.paidMinor,'expectedAmountMinor':bill.amountMinor,'method':method,'reference':reference,'notes':notes});
  Future<String> setRecurringExpense({
    String? existingId,
    required String name,
    required String category,
    required String subcategory,
    required String description,
    required int amountMinor,
    required int scheduleDay,
    bool automaticEnabled = false,
    String scheduleTimeZone=financeDefaultZone,
    int scheduleMinute=financeDefaultMinute,
  }) async {
    if(tenant!=null)throw StateError('Use the verified expense form.');
    if (name.trim().isEmpty || amountMinor <= 0 || scheduleDay < 1 ||
        scheduleDay > 31 || !financeExpenseCategories.containsKey(category) ||
        !financeExpenseCategories[category]!.contains(subcategory)||!financeScheduleZones.contains(scheduleTimeZone)||scheduleMinute<0||scheduleMinute>=1440) {
      throw ArgumentError('Enter valid expense details, day, time and time zone.');
    }
    final ref = existingId == null ? recurringPlans.doc()
        : recurringPlans.doc(existingId);
    await ref.set({
      'planId': ref.id,
      'name': name.trim(),
      'category': category,
      'subcategory': subcategory,
      'description': description.trim(),
      'amountMinor': amountMinor,
      'scheduleDay': scheduleDay,
      'scheduleTimeZone':scheduleTimeZone,
      'scheduleMinute':scheduleMinute,
      'schedulerBackend':'cloudflare_v1',
      'active': true,
      // Desired schedule. A trusted deployed worker must be online to run.
      'automaticEnabled': automaticEnabled,
      'currency': 'PKR',
      'updatedBy': _uid,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
    return ref.id;
  }

  Future<void> disableRecurringExpense(String planId) =>tenant!=null?disableTenantExpense(planId):
      recurringPlans.doc(planId).update({
        'active': false,
        'automaticEnabled': false,
        'updatedBy': _uid,
        'updatedAt': FieldValue.serverTimestamp(),
      });

  Future<FinanceGenerationResult> generateRecurringExpenses(String month) async {
    if(tenant!=null){if(!SchoolTenantScope.expensesEnabled)throw StateError('Expense management unavailable.');final plans=await loadExpensePlans();var created=0,existing=0;for(var i=0;i<plans.length;i+=50){final r=await _request('expenseGenerate',{'month':month,'planIds':plans.skip(i).take(50).map((p)=>p.id).toList()});created+=r['created'] as int;existing+=r['existing'] as int;}return FinanceGenerationResult(created:created,existing:existing);}
    _requireGenerationMonth(month);
    final snapshots = await recurringPlans.where('active', isEqualTo: true)
        .limit(500).get(const GetOptions(source: Source.server));
    final uid = _uid;
    final plans = snapshots.docs;
    var created = 0;
    for (var start = 0; start < plans.length; start += 30) {
      final chunk = plans.skip(start).take(30).toList();
      created += await _db.runTransaction((tx) async {
        final newDocs = <({String id, Map<String, dynamic> data})>[];
        for (final item in chunk) {
          final id = financeExpenseId(month, item.id);
          if ((await tx.get(recurringBills.doc(id))).exists) continue;
          final data = item.data();
          newDocs.add((id: id, data: {
            'billId': id, 'planId': item.id, 'month': month,
            'category': 'expense', 'subcategory': data['subcategory'] ?? '',
            'expenseCategory': data['category'] ?? 'Other',
            'title': data['name'] ?? '',
            'description': data['description'] ?? '',
            'amountMinor': data['amountMinor'] ?? 0,
            'paidMinor': 0, 'status': 'unpaid', 'currency': 'PKR',
            'generatedBy': uid,
            'createdAt': FieldValue.serverTimestamp(),
            'updatedAt': FieldValue.serverTimestamp(),
          }));
        }
        for (final item in newDocs) {
          tx.set(recurringBills.doc(item.id), item.data);
        }
        return newDocs.length;
      });
    }
    return FinanceGenerationResult(
      created: created, existing: plans.length - created);
  }

  void _requireGenerationMonth(String month) {
    if (!financeSalaryMonthAllowed(month, DateTime.now())) {
      throw ArgumentError('Generate for the current or previous month only.');
    }
  }

  Stream<List<FinanceBill>> watchFeeBills() =>
      SchoolSyncSession.instance.watchReadOnly(
        feeBills.orderBy('createdAt', descending: true).limit(1000),
      ).map((docs) => docs.map(FinanceBill.fromSnapshot).toList());

  /// Operational lists always include every outstanding bill regardless of
  /// its month. Paid records are requested only for the chosen period.
  /// The original payment methods below still use server transactions.
  Stream<List<FinanceBill>> watchFeeBillsForHistory({AnalyticsPeriod? paidPeriod}){
    final account=_uid;
    final outstanding=financeOutstandingQuery(feeBills);
    final months=paidPeriod==null?null:financeAnalyticsMonths(paidPeriod);
    final paid=paidPeriod==null?null:financePaidHistoryQuery(feeBills,months);
    // Keep an explicit safety bound for live listeners. A bounded result
    // must not masquerade as a complete list; use the targeted Quick Pay
    // workflow for very large outstanding registers.
    const maxLive=5000;
    final sources=[outstanding,if(paid!=null)paid];
    Stream<List<QueryDocumentSnapshot<Map<String,dynamic>>>> watchBranch(int index)async*{
      final sync=SchoolSyncSession.instance;
      try{
        await for(final rows in sync.watchReadOnly(sources[index].limit(maxLive+1))){
          yield rows;
        }
      }catch(error){
        if(!financeMissingIndex(error))rethrow;
        final fallback=financeIndexFallback(feeBills,paid:index==1,months:months,scoped:false);
        if(fallback==null)rethrow;
        await for(final rows in sync.watchReadOnly(fallback.limit(maxLive+1))){
          if(rows.length>maxLive)throw StateError('Paid history exceeds the safe live limit. Select a smaller period.');
          yield rows.where((doc)=>financeBranchIncludes(doc.data(),paid:true,months:months)).toList();
        }
      }
    }
    final snapshots=<int,List<QueryDocumentSnapshot<Map<String,dynamic>>>>{};
    final subscriptions=<StreamSubscription<List<QueryDocumentSnapshot<Map<String,dynamic>>>>>[];
    late StreamController<List<FinanceBill>> controller;
    void publish(){
      if(controller.isClosed||snapshots.length!=sources.length)return;
      if(_auth.currentUser?.uid!=account){
        controller.addError(StateError('School account changed.'));
        unawaited(controller.close());return;
      }
      final rows=mergeFinanceHistory<QueryDocumentSnapshot<Map<String,dynamic>>>(snapshots[0]!,snapshots[1]??const [],(d)=>d.id,(d)=>d.data());
      final bills=rows.map(FinanceBill.fromSnapshot).toList()
        ..sort((a,b)=>b.month.compareTo(a.month));
      controller.add(bills);
    }
    controller=StreamController(onListen:(){
      for(var i=0;i<sources.length;i++){
        final index=i;
        subscriptions.add(watchBranch(index).listen((rows){
          if(controller.isClosed)return;
          if(rows.length>maxLive){
            snapshots.remove(index);
            controller.addError(StateError('This live fee list exceeds 5,000 bills. Use Quick Pay for targeted collection or choose a smaller paid-history period.'));
            return;
          }
          snapshots[index]=rows;publish();
        },onError:(Object error){
          snapshots.remove(index);
          if(!controller.isClosed)controller.addError(error);
        }));
      }
    },onCancel:()async{
      for(final subscription in subscriptions){await subscription.cancel();}
    });
    return controller.stream;
  }

  /// Independent all-month cursor. Does not read the paid history or use
  /// offline projections as operational balances.
  /// Category selection starts a new server cursor, not a filter of an
  /// unrelated page. A bounded request skips up to three raw empty pages.
  FinanceOutstandingPager categoryFeePager({required String category,
      String subcategory='all',required bool paid,AnalyticsPeriod? period}){
    if(!['tuition','transport','one_time'].contains(category))throw ArgumentError('Invalid fee category');
    final account=_uid;
    final months=period==null?null:financeAnalyticsMonths(period);
    void checkAccount(){if(_auth.currentUser?.uid!=account)throw StateError('School account changed.');}
    return FinanceOutstandingPager(checkAccount:checkAccount,fetch:(after)async{
      var cursor=after,more=true;
      final rows=<String,FinanceBill>{};
      for(var i=0;i<3&&more&&rows.isEmpty;i++){
        final page=await readFinanceCategoryPage(feeBills,category:category,subcategory:subcategory,
          paid:paid,after:cursor,checkAccount:checkAccount);
        for(final doc in page.docs){
          final bill=FinanceBill.fromSnapshot(doc);
          if(bill.category==category&&(subcategory=='all'||bill.subcategory==subcategory)&&
              bill.isPaid==paid&&financeBranchIncludes(doc.data(),paid:paid,months:months)){
            rows[bill.id]=bill;
          }
        }
        cursor=page.cursor;more=page.hasMore;
      }
      return HistoryPage(rows:rows,cursor:cursor,hasMore:more);
    });
  }
  /// Month search is independent of the all-month and category cursors.
  /// Only the selected billing month is read; no composite index is needed.
  FinanceOutstandingPager monthFeePager({required String month,
      required String category,String subcategory='all',required bool paid}){
    if(!RegExp(r'^\d{4}-(0[1-9]|1[0-2])$').hasMatch(month)||
        !['all','tuition','transport','one_time'].contains(category))throw ArgumentError('Invalid fee month or category');
    final account=_uid;
    void checkAccount(){if(_auth.currentUser?.uid!=account)throw StateError('School account changed.');}
    return FinanceOutstandingPager(checkAccount:checkAccount,fetch:(after)async{
      var cursor=after,more=true;
      final rows=<String,FinanceBill>{};
      for(var i=0;i<3&&more&&rows.isEmpty;i++){
        final page=await readFinanceMonthPage(feeBills,month:month,paid:paid,after:cursor,checkAccount:checkAccount);
        for(final doc in page.docs){
          final bill=FinanceBill.fromSnapshot(doc);
          if(bill.month==month&&(category=='all'||bill.category==category)&&
              (subcategory=='all'||bill.subcategory==subcategory)&&bill.isPaid==paid&&
              financeBranchIncludes(doc.data(),paid:paid,months:(from:month,to:month))){
            rows[bill.id]=bill;
          }
        }
        cursor=page.cursor;more=page.hasMore;
      }
      return HistoryPage(rows:rows,cursor:cursor,hasMore:more);
    });
  }
  FinanceOutstandingPager outstandingFeePager(){
    final account=_uid;
    void checkAccount(){if(_auth.currentUser?.uid!=account)throw StateError('School account changed.');}
    return FinanceOutstandingPager(
      checkAccount:checkAccount,
      fetch:(QueryDocumentSnapshot<Map<String,dynamic>>? after)async{
        final page=await readFinanceOutstandingPage(feeBills,after:after,checkAccount:checkAccount);
        final decoded=page.docs.map(FinanceBill.fromSnapshot);
        return HistoryPage(rows:{for(final bill in decoded)if(!bill.isPaid)bill.id:bill},
          cursor:page.cursor,hasMore:page.hasMore);
      });
  }
  /// Count only, not a document scan. The result is a separate point-in-time
  /// observation; its index-entry billing is not represented by the document
  /// read counter. Do not fetch the whole collection if count is unavailable.
  Future<int?> countOutstandingFees()async{
    final account=_uid;
    final result=await financeOutstandingQuery(feeBills).count().get()
      .timeout(const Duration(seconds:20));
    if(_auth.currentUser?.uid!=account)throw StateError('School account changed.');
    DatabaseUsage.instance.record('Outstanding fees',queries:1);
    return result.count;
  }

  /// One cursor per account, collection and selected period. The returned
  /// pager is read-only; operational balances remain on their own query.
  FinancePaidHistoryPager paidHistoryPager({required bool salary,
      required AnalyticsPeriod period}){
    final account=_uid;
    final base=salary?salaryBills:feeBills;
    return FinancePaidHistoryPager._(base,financeAnalyticsMonths(period),(){
      if(_auth.currentUser?.uid!=account)throw StateError('School account changed.');
    });
  }

  /// Payroll balances are server-confirmed and fully paginated instead of
  /// taking the first 600 arbitrary documents. Old unpaid salary remains
  /// visible even if the selected paid-history period is only this month.
  Future<List<FinanceBill>> loadSalaryBillsForHistory({AnalyticsPeriod? paidPeriod})async{
    final account=_uid;
    void checkAccount(){if(_auth.currentUser?.uid!=account)throw StateError('School account changed.');}
    final rows=await readFinanceHistory(salaryBills,includePaid:paidPeriod!=null,
      months:paidPeriod==null?null:financeAnalyticsMonths(paidPeriod),checkAccount:checkAccount);
    return _sortedSalaryBills(rows.map(FinanceBill.fromSnapshot).toList());
  }

  /// Reads the same collection written by generateSalaries(). A direct
  /// server read provides a clear success/error result for salary payments
  /// and never silently substitutes possibly stale cached balances.
  Future<List<FinanceBill>> loadSalaryBills() async {
    final snapshot = await salaryBills.limit(600)
        .get(const GetOptions(source: Source.server))
        .timeout(const Duration(seconds: 20));
    return _sortedSalaryBills(
      snapshot.docs.map(FinanceBill.fromSnapshot).toList(),
    );
  }

  /// Read-only diagnostic: compare a single document GET against the salary
  /// collection LIST query. Firestore rules can authorize them separately.
  /// Never writes, regenerates, or updates existing salary records.
  Future<FinanceBill?> probeSalaryBill(String billId) async {
    final normalized = billId.trim();
    if (normalized.isEmpty || normalized.contains('/')) {
      throw ArgumentError('Enter a valid salary bill ID.');
    }
    final snapshot = await salaryBills.doc(normalized)
        .get(const GetOptions(source: Source.server))
        .timeout(const Duration(seconds: 20));
    return snapshot.exists ? FinanceBill.fromSnapshot(snapshot) : null;
  }

  /// Do not order the query by createdAt: legacy or partially migrated
  /// salary bills can lack that field and Firestore would silently omit them.
  /// Sort the small salary result set locally by month, then teacher.
  Stream<List<FinanceBill>> watchSalaryBills() =>
      SchoolSyncSession.instance.watchReadOnly(salaryBills.limit(600))
      .map((docs) => _sortedSalaryBills(
        docs.map(FinanceBill.fromSnapshot).toList(),
      ));

  static List<FinanceBill> _sortedSalaryBills(List<FinanceBill> bills) {
    bills.sort((a, b) {
      final byMonth = b.month.compareTo(a.month);
      return byMonth != 0
          ? byMonth
          : a.staffName.toLowerCase().compareTo(b.staffName.toLowerCase());
    });
    return bills;
  }

  Future<List<FinanceAutomationPlan>> loadExpensePlans()async{
    final account=_uid;
    final snapshot=await recurringPlans.where('active',isEqualTo:true).limit(501).get(const GetOptions(source:Source.server));
    if(_auth.currentUser?.uid!=account)throw StateError('School account changed.');
    if(tenant!=null&&(snapshot.metadata.isFromCache||snapshot.metadata.hasPendingWrites))throw StateError('Expense plans could not be verified.');
    if(snapshot.docs.length>500)throw StateError('Too many expense plans. Open the monthly scheduler to review.');
    return snapshot.docs.map((doc){
      final d=doc.data();
      return FinanceAutomationPlan(id:doc.id,name:d['name'] as String? ??'',amountMinor:(d['amountMinor'] as num?)?.toInt()??0,
        scheduleDay:financeScheduleDay(d['scheduleDay']),active:d['active']==true,automaticEnabled:d['automaticEnabled']==true,
        scheduleTimeZone:financeScheduleZone(d['scheduleTimeZone']),scheduleMinute:financeScheduleMinute(d['scheduleMinute']),
        cloudflareConfigured:['cloudflare_v1','tenant_firebase_v1'].contains(d['schedulerBackend']));
    }).toList();
  }

  /// One-time obligations share the existing expense bill/payment transaction,
  /// but are not attached to any recurring plan and cannot be auto-generated.
  Future<String> createOneTimeExpense({
    required String name,required String category,required String subcategory,
    required String description,required int amountMinor,
  }) async {
    if(tenant!=null)throw StateError('Use the verified expense form.');
    if(name.trim().isEmpty||amountMinor<=0||!financeExpenseCategories.containsKey(category)||
        !financeExpenseCategories[category]!.contains(subcategory)||
        (subcategory=='Other'&&description.trim().isEmpty)){
      throw ArgumentError('Enter a name, valid category and positive expense amount.');
    }
    final uid=_uid,ref=recurringBills.doc();
    await ref.set({
      'billId':ref.id,'planId':'','expenseKind':'one_time','month':financeMonth(DateTime.now()),
      'category':'expense','expenseCategory':category,'subcategory':subcategory,
      'title':name.trim(),'description':description.trim(),'amountMinor':amountMinor,
      'paidMinor':0,'status':'unpaid','currency':'PKR','generatedBy':uid,
      'createdAt':FieldValue.serverTimestamp(),'updatedAt':FieldValue.serverTimestamp(),
    });
    DatabaseUsage.instance.record('Expenses',writes:1);
    return ref.id;
  }

  /// Legacy direct receipts are paid rows. Recurring and one-time obligation
  /// payments are represented by their bill, not by their individual receipts.
  FinanceOutstandingPager expenseRegisterPager({
    required bool direct,String? month,required String status,
  }){
    final account=_uid;
    void check(){if(_auth.currentUser?.uid!=account)throw StateError('School account changed.');}
    Query<Map<String,dynamic>> base=direct?ledger:recurringBills;
    if(direct)base=base.where('sourceType',isEqualTo:'direct_expense');
    if(month!=null)base=base.where(direct?'postedMonth':'month',isEqualTo:month);
    if(!direct&&month==null&&status!='all'){
      base=status=='paid'?base.where('status',isEqualTo:'paid'):base.where('status',whereIn:['unpaid','partial']);
    }
    var fallback=false;
    return FinanceOutstandingPager(checkAccount:check,fetch:(after)async{
      var cursor=after,more=true;
      final rows=<String,FinanceBill>{};
      for(var i=0;i<3&&more&&rows.isEmpty;i++){
        check();
        final last=cursor;
        Query<Map<String,dynamic>> query=(fallback?ledger.where('postedMonth',isEqualTo:month):base).orderBy(FieldPath.documentId);
        QuerySnapshot<Map<String,dynamic>> snap;
        Future<QuerySnapshot<Map<String,dynamic>>> read(Query<Map<String,dynamic>> q)=> (last==null?q:q.startAfterDocument(last)).limit(50).get(const GetOptions(source:Source.server)).timeout(const Duration(seconds:20));
        try{snap=await read(query);}catch(e){
          if(!direct||month==null||fallback||cursor!=null||!financeMissingIndex(e))rethrow;
          fallback=true;query=ledger.where('postedMonth',isEqualTo:month).orderBy(FieldPath.documentId);
          snap=await read(query);
        }
        check();
        if(snap.metadata.isFromCache||snap.metadata.hasPendingWrites)throw StateError('Expense register is not server verified.');
        DatabaseUsage.instance.record('Expenses',reads:snap.docs.isEmpty?1:snap.docs.length,queries:1);
        for(final doc in snap.docs){
          final data=doc.data();
          if(direct){
            if(data['sourceType']!='direct_expense'||data['direction']!='debit'||data['category']!='expense')continue;
            final entry=FinanceEntry.fromSnapshot(doc);
            if(entry.amountMinor<=0)continue;
            rows['direct:${doc.id}']=FinanceBill(id:doc.id,amountMinor:entry.amountMinor,paidMinor:entry.amountMinor,
              month:entry.postedMonth,category:'expense',title:entry.displayName.isEmpty?entry.subcategory:entry.displayName,
              subcategory:entry.subcategory,description:entry.description,expenseKind:'direct');
          }else{
            final bill=FinanceBill.fromSnapshot(doc);
            if(status=='paid'&&!bill.isPaid||status=='outstanding'&&bill.isPaid)continue;
            rows['bill:${doc.id}']=bill;
          }
        }
        more=snap.docs.length==50;
        if(snap.docs.isNotEmpty)cursor=snap.docs.last;
      }
      return HistoryPage(rows:rows,cursor:cursor,hasMore:more);
    });
  }

  Stream<List<FinanceBill>> watchRecurringBills() => recurringBills
      .orderBy('createdAt', descending: true)
      .limit(500)
      .snapshots()
      .map((s) => s.docs.map(FinanceBill.fromSnapshot).toList());

  Stream<List<FinanceEntry>> watchLedger() => ledger
      .orderBy('createdAt', descending: true)
      .limit(120)
      .snapshots()
      .map((s) => s.docs.map(FinanceEntry.fromSnapshot).toList());

  /// A receipt and the paid balance are committed atomically. No amount may
  /// exceed what is still owed; transaction retry rechecks the fresh balance.
  Future<String> collectFee({
    required String billId,
    required int amountMinor,
    required String method,
    String reference = '',
    String notes = '',
    String payerName = '',
  }) => _payBill(
    collection: feeBills, billId: billId, amountMinor: amountMinor,
    method: method, reference: reference, notes: notes,
    direction: 'credit', sourceType: 'fee',
    payerName: payerName,
  );

  /// All outstanding months for an employee, plus complete historical bills.
  Future<List<FinanceBill>> employeeSalaryBills(String staffId)async{
    final account=_uid;
    final rows=await analyticsDocuments(salaryBills.where('staffId',isEqualTo:staffId),limit:2000,
      checkAccount:(){if(_auth.currentUser?.uid!=account)throw StateError('School account changed.');});
    return _sortedSalaryBills(rows.map(FinanceBill.fromSnapshot).toList());
  }
  String newSalaryPaymentId()=>ledger.doc().id;

  /// The trusted Worker reads the complete employee bill set inside one
  /// transaction, verifies the displayed allocation, and records each debit
  /// exactly once under the same payment reference.
  Future<String> payEmployeeSalary({required String staffId,required String paymentId,required int amountMinor,
    required String method,required List<FinanceBill> reviewedBills,String reference='',String notes=''})async{
    final account=_uid;
    final expected=allocateEmployeeSalary(reviewedBills,amountMinor);
    if(tenant!=null&&!SchoolTenantScope.salaryEnabled)throw StateError('Salary management unavailable.');
    final response=await SchoolAdminClient().request('payEmployeeSalary',{
      'staffId':staffId,'paymentId':paymentId,'amountMinor':amountMinor,'method':method,
      'reference':reference,'notes':notes,'expected':expected,
    },tenant?.schoolId);
    if(_auth.currentUser?.uid!=account)throw StateError('School account changed. Reload the saved payment before retrying.');
    if(response['receiptId']!=paymentId)throw StateError('Unconfirmed receipt. Reload saved payments before retrying.');
    return paymentId;
  }

  Future<String> paySalary({
    required String billId,
    required int amountMinor,
    required String method,
    String reference = '',
    String notes = '',
  }) => _payBill(
    collection: salaryBills, billId: billId, amountMinor: amountMinor,
    method: method, reference: reference, notes: notes,
    direction: 'debit', sourceType: 'salary',
  );

  Future<String> payRecurringExpense({
    required String billId,
    required int amountMinor,
    required String method,
    String reference = '',
    String notes = '',
  }) => _payBill(
    collection: recurringBills, billId: billId, amountMinor: amountMinor,
    method: method, reference: reference, notes: notes,
    direction: 'debit', sourceType: 'recurring_expense',
  );

  Future<String> _payBill({
    required CollectionReference<Map<String, dynamic>> collection,
    required String billId,
    required int amountMinor,
    required String method,
    required String reference,
    required String notes,
    required String direction,
    required String sourceType,
    String payerName = '',
  }) async {
    if (amountMinor <= 0 || !financePaymentMethods.contains(method)) {
      throw ArgumentError('Enter a positive payment and valid method.');
    }
    final uid = _uid;
    final billRef = collection.doc(billId);
    final txRef = ledger.doc();
    await _db.runTransaction((tx) async {
      final snapshot = await tx.get(billRef);
      if (!snapshot.exists) throw StateError('This bill was not found.');
      final data = snapshot.data()!;
      final total = (data['amountMinor'] as num?)?.toInt() ?? 0;
      final paid = (data['paidMinor'] as num?)?.toInt() ?? 0;
      if (amountMinor > total - paid) {
        throw StateError('Payment exceeds remaining balance '
            '(${financeMoney(total - paid)}). Reload and try again.');
      }
      final updatedPaid = paid + amountMinor;
      tx.update(billRef, {
        'paidMinor': updatedPaid,
        'lastPaymentId': txRef.id,
        'status': updatedPaid == total ? 'paid' : 'partial',
        'updatedAt': FieldValue.serverTimestamp(),
        'updatedBy': uid,
      });
      tx.set(txRef, {
        'entryId': txRef.id,
        'direction': direction,
        'category': sourceType == 'fee' ? (data['category'] ?? 'one_time')
            : sourceType == 'salary' ? 'salary' : 'expense',
        'subcategory': data['subcategory'] ?? '',
        'sourceType': sourceType,
        'sourceId': billId,
        'amountMinor': amountMinor,
        'currency': 'PKR',
        'displayName': data['studentName'] ?? data['staffName'] ??
            data['title'] ?? '',
        'payerName': sourceType == 'fee'
            ? (payerName.trim().isEmpty
                ? (data['studentName'] ?? '')
                : payerName.trim())
            : '',
        'recipientName': sourceType == 'salary'
            ? (data['staffName'] ?? '')
            : sourceType == 'recurring_expense'
                ? (data['title'] ?? '') : '',
        'studentId': data['studentId'] ?? '',
        'staffId': data['staffId'] ?? '',
        'classId': data['classId'] ?? '',
        'className': data['className'] ?? '',
        'billMonth': data['month'] ?? '',
        'postedMonth': financeMonth(DateTime.now()),
        'method': method,
        'reference': reference.trim(),
        'description': notes.trim(),
        'createdAt': FieldValue.serverTimestamp(),
        'createdBy': uid,
      });
    });
    DatabaseUsage.instance.record('Finance payments',reads:1,writes:2);
    return txRef.id;
  }

  /// Direct expenses are real cash outflows, not generated payables.
  Future<String> recordExpense({
    required String category,
    required String subcategory,
    required String description,
    required int amountMinor,
    required String method,
    String reference = '',
  }) async {
    if(tenant!=null)throw StateError('Use the verified expense form.');
    if (!financeExpenseCategories.containsKey(category) ||
        !financeExpenseCategories[category]!.contains(subcategory) ||
        amountMinor <= 0 || !financePaymentMethods.contains(method) ||
        (subcategory == 'Other' && description.trim().isEmpty)) {
      throw ArgumentError('Enter a category, subcategory and positive expense.');
    }
    final uid = _uid;
    final ref = ledger.doc();
    await ref.set({
      'entryId': ref.id,
      'direction': 'debit',
      'category': 'expense',
      'subcategory': subcategory,
      'expenseCategory': category,
      'sourceType': 'direct_expense',
      'sourceId': ref.id,
      'amountMinor': amountMinor,
      'currency': 'PKR',
      'displayName': subcategory,
      'payerName': '',
      'recipientName': '',
      'studentId': '',
      'staffId': '',
      'classId': '',
      'className': '',
      'billMonth': '',
      'postedMonth': financeMonth(DateTime.now()),
      'method': method,
      'reference': reference.trim(),
      'description': description.trim(),
      'createdAt': FieldValue.serverTimestamp(),
      'createdBy': uid,
    });
    return ref.id;
  }

  Future<FinanceOverview> loadOverview({DateTime? at}) async {
    final now = at ?? DateTime.now();
    final months = [
      for (var i = 5; i >= 0; i--)
        financeMonth(DateTime(now.year, now.month - i)),
    ];
    final from = months.first;
    final results = await Future.wait([
      ledger.where('postedMonth', isGreaterThanOrEqualTo: from)
          .limit(3000).get(const GetOptions(source: Source.server)),
      feeBills.where('month', isGreaterThanOrEqualTo: from)
          .limit(4000).get(const GetOptions(source: Source.server)),
      salaryBills.where('month', isGreaterThanOrEqualTo: from)
          .limit(1200).get(const GetOptions(source: Source.server)),
      recurringBills.where('month', isGreaterThanOrEqualTo: from)
          .limit(1200).get(const GetOptions(source: Source.server)),
    ]);
    final entries = results[0].docs.map(FinanceEntry.fromSnapshot).toList();
    final credits = <String, int>{};
    final debits = <String, int>{};
    for (final entry in entries) {
      final target = entry.direction == 'credit' ? credits : debits;
      target.update(entry.postedMonth,
          (old) => old + entry.amountMinor, ifAbsent: () => entry.amountMinor);
    }
    int outstanding(int index) => results[index].docs.fold<int>(0, (sum, doc) {
      final bill = FinanceBill.fromSnapshot(doc);
      return sum + (bill.remainingMinor > 0 ? bill.remainingMinor : 0);
    });
    entries.sort((a, b) {
      final left = a.createdAt?.millisecondsSinceEpoch ?? 0;
      final right = b.createdAt?.millisecondsSinceEpoch ?? 0;
      return right.compareTo(left);
    });
    return FinanceOverview(
      months: [
        for (final month in months)
          FinanceMonthSummary(
            month: month,
            creditsMinor: credits[month] ?? 0,
            debitsMinor: debits[month] ?? 0,
          ),
      ],
      unpaidFeesMinor: outstanding(1),
      unpaidSalariesMinor: outstanding(2),
      unpaidExpensesMinor: outstanding(3),
      recentEntries: entries.take(20).toList(),
    );
  }

  Future<FinanceOverview> loadPeriodOverview(AnalyticsPeriod period)async{
    final rows=await Future.wait([
      analyticsDocuments(period.constrain(ledger,'postedMonth')),
      analyticsDocuments(period.constrain(feeBills,'month')),
      analyticsDocuments(period.constrain(salaryBills,'month')),
      analyticsDocuments(period.constrain(recurringBills,'month')),
    ]);
    final entries=rows[0].map(FinanceEntry.fromSnapshot).toList();
    final credits=<String,int>{},debits=<String,int>{};
    for(final entry in entries){
      final target=entry.direction=='credit'?credits:debits;
      target.update(entry.postedMonth,(v)=>v+entry.amountMinor,ifAbsent:()=>entry.amountMinor);
    }
    final months=<String>{...credits.keys,...debits.keys};
    if(period.scope==AnalyticsScope.month)months.add(period.monthKey);
    if(period.scope==AnalyticsScope.year)for(var m=1;m<=12;m++)months.add(financeMonth(DateTime(period.year,m)));
    if(months.isEmpty)months.add(period.monthKey);
    final ordered=months.toList()..sort();
    int outstanding(int index)=>rows[index].fold<int>(0,(n,d){final b=FinanceBill.fromSnapshot(d);return n+(b.remainingMinor>0?b.remainingMinor:0);});
    entries.sort((a,b)=>(b.createdAt?.millisecondsSinceEpoch??0).compareTo(a.createdAt?.millisecondsSinceEpoch??0));
    return FinanceOverview(months:[for(final m in ordered)FinanceMonthSummary(month:m,creditsMinor:credits[m]??0,debitsMinor:debits[m]??0)],unpaidFeesMinor:outstanding(1),unpaidSalariesMinor:outstanding(2),unpaidExpensesMinor:outstanding(3),recentEntries:entries.take(20).toList());
  }

  /// Finance automatic generation configuration and trusted worker status.
  /// On projects without the backend runtime rules, only the heartbeat
  /// read may be denied; keep configuration editable and show 'not deployed'.
  bool get schedulerAvailable=>tenant==null||SchoolTenantScope.financeEnabled&&SchoolTenantScope.financeSchedulerEnabled;
  Future<FinanceAutomationSnapshot> _loadTenantAutomation()async{
    checkTenant();if(!schedulerAvailable)throw StateError('School scheduler is not enabled.');
    const server=GetOptions(source:Source.server);
    final controlRef=_collection('finance_scheduler_runtime').doc('settings');
    final control=await controlRef.get(server);
    final settings=await _collection('finance_generation_settings').limit(4).get(server);
    final plans=await _collection('finance_recurring_plans').where('active',isEqualTo:true).limit(501).get(server);
    final runtime=await _collection('finance_scheduler_runtime').doc('status').get(server);
    final runs=await _collection('finance_scheduler_runs').orderBy('updatedAt',descending:true).limit(30).get(server);
    final check=await controlRef.get(server);checkTenant();
    if([control.metadata,settings.metadata,plans.metadata,runtime.metadata,runs.metadata,check.metadata].any((m)=>m.isFromCache||m.hasPendingWrites)||control.data()?['revision']!=check.data()?['revision']||settings.docs.length>3||plans.docs.length>500)throw StateError('Schedule settings changed or could not be verified. Reload.');
    final byCategory={for(final d in settings.docs)d.id:d.data()};
    final status=runtime.data();
    return FinanceAutomationSnapshot(preferences:{for(final name in financeSchedulerCategories.keys)if(name!='salary'||SchoolTenantScope.salaryEnabled)name:FinanceAutomationPreference(category:name,scheduleDay:financeScheduleDay(byCategory[name]?['scheduleDay']),automaticEnabled:byCategory[name]?['automaticEnabled']==true,scheduleTimeZone:financeScheduleZone(byCategory[name]?['scheduleTimeZone']),scheduleMinute:financeScheduleMinute(byCategory[name]?['scheduleMinute']))},plans:[if(SchoolTenantScope.expensesEnabled)for(final doc in plans.docs)FinanceAutomationPlan(id:doc.id,name:doc.data()['name'] as String? ?? 'Monthly expense',amountMinor:(doc.data()['amountMinor'] as num?)?.toInt()??0,scheduleDay:financeScheduleDay(doc.data()['scheduleDay']),scheduleTimeZone:financeScheduleZone(doc.data()['scheduleTimeZone']),scheduleMinute:financeScheduleMinute(doc.data()['scheduleMinute']),cloudflareConfigured:doc.data()['schedulerBackend']=='tenant_firebase_v1',revision:rateVersion(doc.data()['updatedAt']),active:true,automaticEnabled:doc.data()['automaticEnabled']==true)],lastHeartbeat:(status?['lastHeartbeatAt'] as Timestamp?)?.toDate(),lastCompleted:(status?['lastCompletedAt'] as Timestamp?)?.toDate(),backend:status?['backend'] as String? ??'',revision:control.data()?['revision'] as int? ??0,lastRunSucceeded:status?['lastRunSucceeded'] as bool?,runs:[for(final doc in runs.docs)FinanceSchedulerRun(category:doc.data()['category'] as String,month:doc.data()['month'] as String,status:doc.data()['status'] as String,created:doc.data()['created'] as int,existing:doc.data()['existing'] as int,missingSetup:doc.data()['missingSetup'] as int,checked:doc.data()['checked'] as int)]);
  }
  Future<void> saveTenantAutomation(FinanceAutomationSnapshot original,Map<String,FinanceAutomationPreference> preferences,Map<String,FinanceAutomationPlan> plans)async{
    if(tenant==null||!schedulerAvailable)throw StateError('School scheduler is not enabled.');
    final prior={for(final plan in original.plans)plan.id:plan};
    final changes=<Map<String,dynamic>>[];
    for(final plan in plans.values){final old=prior[plan.id];if(old==null||!plan.active||old.revision==null)throw StateError('Expense plan changed. Reload.');if(old.automaticEnabled==plan.automaticEnabled&&old.scheduleDay==plan.scheduleDay&&old.scheduleMinute==plan.scheduleMinute&&old.scheduleTimeZone==plan.scheduleTimeZone)continue;changes.add({'planId':plan.id,'expectedUpdatedAt':old.revision,'automaticEnabled':plan.automaticEnabled,'scheduleDay':plan.scheduleDay,'scheduleMinute':plan.scheduleMinute,'scheduleTimeZone':plan.scheduleTimeZone});}
    await _request('financeSaveSchedules',{'expectedRevision':original.revision,'categories':[for(final value in preferences.values){'category':value.category,'automaticEnabled':value.automaticEnabled,'scheduleDay':value.scheduleDay,'scheduleMinute':value.scheduleMinute,'scheduleTimeZone':value.scheduleTimeZone}],'plans':changes});
  }
  Future<FinanceAutomationSnapshot> loadFinanceAutomation() async {
    if(tenant!=null)return _loadTenantAutomation();
    final settingsFuture = _db.collection('finance_generation_settings')
        .get(const GetOptions(source: Source.server));
    final plansFuture = recurringPlans.limit(500)
        .get(const GetOptions(source: Source.server));
    final runtimeFuture = _loadFinanceWorkerStatus();

    final settings = await settingsFuture;
    final plans = await plansFuture;
    final runtime = await runtimeFuture;
    final byCategory={for(final doc in settings.docs)doc.id:doc.data()};
    return FinanceAutomationSnapshot(
      preferences: {
        for (final name in financeSchedulerCategories.keys)
          name: FinanceAutomationPreference(
            category: name,
            scheduleDay: financeScheduleDay(byCategory[name]?['scheduleDay']),
            automaticEnabled: byCategory[name]?['automaticEnabled']==true,
            scheduleTimeZone: financeScheduleZone(byCategory[name]?['scheduleTimeZone']),
            scheduleMinute: financeScheduleMinute(byCategory[name]?['scheduleMinute']),
          ),
      },
      plans: [
        for (final doc in plans.docs)
          FinanceAutomationPlan(
            id: doc.id,
            name: (doc.data()['name'] as String?) ?? 'Monthly expense',
            amountMinor: (doc.data()['amountMinor'] as num?)?.toInt() ?? 0,
            scheduleDay: financeScheduleDay(doc.data()['scheduleDay']),
            scheduleTimeZone:financeScheduleZone(doc.data()['scheduleTimeZone']),
            scheduleMinute:financeScheduleMinute(doc.data()['scheduleMinute']),
            cloudflareConfigured:doc.data()['schedulerBackend']=='cloudflare_v1',
            active: doc.data()['active'] == true,
            automaticEnabled: doc.data()['automaticEnabled'] == true,
          ),
      ],
      lastHeartbeat: (runtime?['lastHeartbeatAt'] as Timestamp?)?.toDate(),
      lastCompleted: (runtime?['lastCompletedAt'] as Timestamp?)?.toDate(),
      backend:runtime?['backend'] as String? ?? '',
    );
  }

  Future<Map<String, dynamic>?> _loadFinanceWorkerStatus() async {
    try {
      final doc = await _db.collection('finance_scheduler_runtime')
          .doc('status').get(const GetOptions(source: Source.server));
      return doc.data();
    } on FirebaseException catch (error) {
      if (error.code == 'permission-denied' || error.code == 'not-found') {
        // Rules have not been published or Functions have not run.
        return null;
      }
      rethrow;
    }
  }

  /// Saving a preference is not proof of live background execution.
  Future<void> saveGenerationSchedules(
      Map<String, FinanceAutomationPreference> preferences) async {
    if (preferences.isEmpty) return;
    for (final item in preferences.entries) {
      if (!financeSchedulerCategories.containsKey(item.key) ||
          item.value.category != item.key ||
          item.value.scheduleDay < 1 || item.value.scheduleDay > 31 ||
          !financeScheduleZones.contains(item.value.scheduleTimeZone)||
          item.value.scheduleMinute<0||item.value.scheduleMinute>=1440) {
        throw ArgumentError('Choose a valid finance type, monthly day, time and time zone.');
      }
    }
    final uid = _uid;
    final batch = _db.batch();
    for (final item in preferences.entries) {
      batch.set(_db.collection('finance_generation_settings').doc(item.key), {
        'category': item.key,
        'scheduleDay': item.value.scheduleDay,
        'scheduleTimeZone':item.value.scheduleTimeZone,
        'scheduleMinute':item.value.scheduleMinute,
        'schedulerBackend':'cloudflare_v1',
        'automaticEnabled': item.value.automaticEnabled,
        'updatedBy': uid,
        'updatedAt': FieldValue.serverTimestamp(),
      });
    }
    await batch.commit();
  }

  Future<void> saveRecurringAutomation({
    required String planId,
    required int scheduleDay,
    required bool automaticEnabled,
    String scheduleTimeZone=financeDefaultZone,
    int scheduleMinute=financeDefaultMinute,
  }) async {
    if (planId.isEmpty || planId.contains('/') ||
        scheduleDay < 1 || scheduleDay > 31 || !financeScheduleZones.contains(scheduleTimeZone)||scheduleMinute<0||scheduleMinute>=1440) {
      throw ArgumentError('Choose a valid expense plan, monthly day, time and time zone.');
    }
    await recurringPlans.doc(planId).update({
      'scheduleDay': scheduleDay,
      'scheduleTimeZone':scheduleTimeZone,
      'scheduleMinute':scheduleMinute,
      'schedulerBackend':'cloudflare_v1',
      'automaticEnabled': automaticEnabled,
      'updatedBy': _uid,
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  /// Saved preferences are executed only by the trusted Cloudflare worker.
  Future<Map<String, int>> loadGenerationDays() async {
    final snap = await _db.collection('finance_generation_settings')
        .get(const GetOptions(source: Source.server));
    return {
      for (final doc in snap.docs)
        doc.id: (doc.data()['scheduleDay'] as num?)?.toInt() ?? 1,
    };
  }

  Future<void> saveGenerationDay({
    required String category,
    required int scheduleDay,
  }) => saveGenerationSchedules({
        category: FinanceAutomationPreference(
          category: category,
          scheduleDay: scheduleDay,
          automaticEnabled: false,
        ),
      });

  Future<Map<String, dynamic>?> loadDashboardPreferences() async {
    final doc = await _db.collection('finance_dashboard_preferences')
        .doc(_uid).get(const GetOptions(source: Source.server));
    return doc.data();
  }

  Future<void> saveDashboardPreferences({
    required List<String> visibleCards,
    required bool rotate,
  }) async {
    const allowed = ['credit', 'debit', 'net', 'fees', 'salaries', 'expenses'];
    if (visibleCards.any((key) => !allowed.contains(key))) {
      throw ArgumentError('Invalid dashboard metric.');
    }
    await _db.collection('finance_dashboard_preferences').doc(_uid).set({
      'uid': _uid,
      'visibleCards': visibleCards,
      'rotate': rotate,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }
}


/// Page state belongs to one view and is discarded when its account, period
/// or repository changes. Failed requests do not advance the cursor.
class FinancePaidHistoryPager {
  FinancePaidHistoryPager._(Query<Map<String,dynamic>> base,
      ({String from,String to})? months,void Function() checkAccount){
    var fallback=false;
    _state=HistoryCursor<FinanceBill,QueryDocumentSnapshot<Map<String,dynamic>>>(
      checkAccount:checkAccount,
      fetch:(after)async{
        FinancePaidDocumentPage page;
        try{
          page=await readFinancePaidPage(base,months:months,after:after,
            checkAccount:checkAccount,monthFallback:fallback);
        }catch(error){
          // Never switch query families after a cursor has been established.
          if(after!=null||fallback||months==null||!financeMissingIndex(error))rethrow;
          fallback=true;
          _usingMonthFallback=true;
          page=await readFinancePaidPage(base,months:months,after:null,
            checkAccount:checkAccount,monthFallback:true);
        }
        final decoded=page.docs.where((doc)=>financeBranchIncludes(doc.data(),paid:true,months:months)).map(FinanceBill.fromSnapshot);
        return HistoryPage(rows:{
          for(final bill in decoded)if(bill.isPaid)bill.id:bill,
        },cursor:page.cursor,hasMore:page.hasMore);
      });
  }
  // Also usable by deterministic UI tests without initializing Firebase.
  FinancePaidHistoryPager({required void Function() checkAccount,
    required Future<HistoryPage<FinanceBill,QueryDocumentSnapshot<Map<String,dynamic>>>> Function(QueryDocumentSnapshot<Map<String,dynamic>>? after) fetch})
    :_state=HistoryCursor<FinanceBill,QueryDocumentSnapshot<Map<String,dynamic>>>(fetch:fetch,checkAccount:checkAccount);
  late final HistoryCursor<FinanceBill,QueryDocumentSnapshot<Map<String,dynamic>>> _state;
  bool _usingMonthFallback=false;
  bool get usingMonthFallback=>_usingMonthFallback;
  bool get hasMore=>_state.hasMore;
  List<FinanceBill> get records=>_state.records;
  Future<void> next()=>_state.next();
}


class FinanceOutstandingPager {
  FinanceOutstandingPager({required void Function() checkAccount,
    required Future<HistoryPage<FinanceBill,QueryDocumentSnapshot<Map<String,dynamic>>>> Function(QueryDocumentSnapshot<Map<String,dynamic>>? after) fetch})
    :_state=HistoryCursor<FinanceBill,QueryDocumentSnapshot<Map<String,dynamic>>>(fetch:fetch,checkAccount:checkAccount);
  final HistoryCursor<FinanceBill,QueryDocumentSnapshot<Map<String,dynamic>>> _state;
  bool get hasMore=>_state.hasMore;
  List<FinanceBill> get records=>_state.records;
  Future<void> next()=>_state.next();
}
