import 'package:cloud_firestore/cloud_firestore.dart';

import 'finance_models.dart';
import 'school_tenant_scope.dart';
import 'package:firebase_auth/firebase_auth.dart';

/// First month of the inclusive rolling 12-month invoice period.
String invoicePeriodStart(String throughMonth) => financeMonth(DateTime(
    int.parse(throughMonth.substring(0, 4)),
    int.parse(throughMonth.substring(5, 7)) - 11));

/// A read-only invoice snapshot, never a payment or a new financial obligation.
class InvoiceMonth {
  InvoiceMonth(this.month);
  final String month;
  int tuitionPaid = 0, tuitionDue = 0, transportPaid = 0, transportDue = 0;
  bool hasTuition = false, hasTransport = false;
  int get due => tuitionDue + transportDue;
}

class StudentFeeInvoice {
  StudentFeeInvoice({
    required this.throughMonth,
    required this.months,
    required this.otherFees,
    required this.materialDue,
  });
  final String throughMonth;
  final List<InvoiceMonth> months;
  final Map<String, int> otherFees;
  final int materialDue;
  int get tuitionDue => months.fold(0, (n, m) => n + m.tuitionDue);
  int get transportDue => months.fold(0, (n, m) => n + m.transportDue);
  String get periodStart => invoicePeriodStart(throughMonth);
  int get overdueTuition => months.where((m) => m.month.compareTo(periodStart) < 0)
      .fold(0, (n, m) => n + m.tuitionDue);
  int get overdueTransport => months.where((m) => m.month.compareTo(periodStart) < 0)
      .fold(0, (n, m) => n + m.transportDue);
  int get periodTuitionDue => tuitionDue - overdueTuition;
  int get periodTransportDue => transportDue - overdueTransport;
  int get otherDue => otherFees.values.fold(0, (a, b) => a + b);
  int get totalDue => tuitionDue + transportDue + otherDue + materialDue;

  static String otherCategory(FinanceBill bill) =>
      bill.subcategory.trim().isEmpty ? 'Other' : bill.subcategory;

  factory StudentFeeInvoice.build({
    required DateTime through,
    required Iterable<FinanceBill> bills,
    Set<String> includeOther = const {},
    int materialDue = 0,
    bool includeTransport = true,
  }) {
    final end = financeMonth(through);
    final start = invoicePeriodStart(end);
    final months = <String, InvoiceMonth>{
      for (var i = 11; i >= 0; i--)
        financeMonth(DateTime(through.year, through.month - i)):
          InvoiceMonth(financeMonth(DateTime(through.year, through.month - i))),
    };
    final extras = <String, int>{};
    for (final bill in bills) {
      if (!RegExp(r'^\d{4}-(0[1-9]|1[0-2])$').hasMatch(bill.month)) {
        if (!bill.isPaid) {
          throw StateError('An unpaid fee has an invalid month. Correct it before generating the invoice.');
        }
        continue;
      }
      if (bill.month.compareTo(end) > 0) continue;
      final due = bill.remainingMinor > 0 ? bill.remainingMinor : 0;
      if (bill.category == 'one_time') {
        final category = otherCategory(bill);
        if (includeOther.contains(category) && due > 0) {
          extras.update(category, (v) => v + due, ifAbsent: () => due);
        }
      } else if (bill.category == 'tuition' ||
          (includeTransport && bill.category == 'transport')) {
        // Keep the full displayed year and every older unpaid month, with no
        // arbitrary historical cutoff. Older paid-in-full bills need no row.
        if (bill.month.compareTo(start) < 0 && due == 0) continue;
        final row = months.putIfAbsent(bill.month, () => InvoiceMonth(bill.month));
        if (bill.category == 'tuition') {
          row.hasTuition = true;
          row.tuitionPaid += bill.paidMinor;
          row.tuitionDue += due;
        } else {
          row.hasTransport = true;
          row.transportPaid += bill.paidMinor;
          row.transportDue += due;
        }
      }
    }
    final sorted = months.values.toList()..sort((a, b) => a.month.compareTo(b.month));
    return StudentFeeInvoice(
      throughMonth: end, months: sorted, otherFees: extras,
      materialDue: materialDue > 0 ? materialDue : 0,
    );
  }
}

/// One half-A4 slip. Preserve the 12-month payment history on the left.
/// Only tuition and transport older than the displayed 12 months are carried
/// into the right table, exactly once. The printed months retain all balances.
class InvoicePrintPart {
  const InvoicePrintPart({
    required this.months, required this.extras,
    required this.throughMonth, required this.number, required this.count,
  });
  final List<InvoiceMonth> months;
  final List<MapEntry<String, int>> extras;
  final String throughMonth;
  final int number, count;

  bool isOverdueMonth(InvoiceMonth month) =>
      month.month.compareTo(invoicePeriodStart(throughMonth)) < 0;
  int monthlyTuitionDue(InvoiceMonth month) =>
      isOverdueMonth(month) ? 0 : month.tuitionDue;
  int monthlyTransportDue(InvoiceMonth month) =>
      isOverdueMonth(month) ? 0 : month.transportDue;
  int get monthlyDue => months.fold<int>(0,
      (n, m) => n + monthlyTuitionDue(m) + monthlyTransportDue(m));
  int get additionalDue => extras.fold<int>(0, (n, e) => n + e.value);
}

List<InvoicePrintPart> planInvoicePrintParts(StudentFeeInvoice invoice) {
  const maxExtraRows = 16;
  final start = invoice.periodStart;
  final recent = invoice.months.where((m) => m.month.compareTo(start) >= 0 &&
      m.month.compareTo(invoice.throughMonth) <= 0).toList();
  final extras = <MapEntry<String, int>>[
    if (invoice.overdueTuition > 0)
      MapEntry('Overdue tuition', invoice.overdueTuition),
    if (invoice.overdueTransport > 0)
      MapEntry('Overdue transport', invoice.overdueTransport),
    ...invoice.otherFees.entries,
    if (invoice.materialDue > 0)
      MapEntry('Stationery / materials', invoice.materialDue),
  ];
  final count = extras.isEmpty ? 1 : (extras.length + maxExtraRows - 1) ~/ maxExtraRows;
  return [
    for (var i = 0; i < count; i++)
      InvoicePrintPart(
        months: i == 0 ? recent : const <InvoiceMonth>[],
        extras: extras.skip(i * maxExtraRows).take(maxExtraRows).toList(),
        throughMonth: invoice.throughMonth,
        number: i + 1, count: count,
      ),
  ];
}

class StudentInvoiceRepository {
  StudentInvoiceRepository({FirebaseFirestore? firestore,this.tenant})
      : _db = firestore ?? FirebaseFirestore.instance;
  final FirebaseFirestore _db;
  final SchoolTenantScope? tenant;
  void checkSession(){if(tenant!=null&&(!SchoolTenantScope.financeEnabled||FirebaseAuth.instance.currentUser?.uid!=tenant!.uid))throw StateError('School invoice access unavailable.');}

  // Query only requested students, in bounded groups and pages.
  // No date cutoff: retain every historical unpaid balance.
  Stream<QueryDocumentSnapshot<Map<String, dynamic>>> _studentRecords(
    String collection, String field, Set<String> studentIds,
  ) async* {
    checkSession();var reads=0;
    final ids = studentIds.toList()..sort();
    const groupSize = 20;
    const pageSize = 250;
    for (var offset = 0; offset < ids.length; offset += groupSize) {
      final group = ids.skip(offset).take(groupSize).toList();
      final collectionRef = tenant?.collection(collection)??_db.collection(collection);
      final base = (group.length == 1
          ? collectionRef.where(field, isEqualTo: group.first)
          : collectionRef.where(field, whereIn: group))
          .orderBy(FieldPath.documentId).limit(pageSize);
      DocumentSnapshot<Map<String, dynamic>>? last;
      while (true) {
        final query = last == null ? base : base.startAfterDocument(last);
        final snapshot = await query.get(const GetOptions(source: Source.server))
            .timeout(const Duration(seconds: 60));
        checkSession();
        if(tenant!=null&&(snapshot.metadata.isFromCache||snapshot.metadata.hasPendingWrites||(reads+=snapshot.docs.length)>50000))throw StateError('Invoice records could not be verified or exceed the safe read limit. Select fewer students.');
        for (final doc in snapshot.docs) {
          yield doc;
        }
        if (snapshot.docs.length < pageSize) break;
        last = snapshot.docs.last;
      }
    }
  }

  Future<Map<String, List<FinanceBill>>> loadBills(Set<String> studentIds) async {
    final result = <String, List<FinanceBill>>{};
    await for (final doc in _studentRecords('finance_fee_bills', 'studentId', studentIds)) {
      try {
        if(tenant!=null){final d=doc.data(),amount=doc.data()['amountMinor'],paid=doc.data()['paidMinor'];if(d['billId']!=doc.id||!studentIds.contains(d['studentId'])||d['currency']!='PKR'||amount is! int||paid is! int||paid<0||amount<paid||!['tuition','transport','one_time'].contains(d['category'])||d['status']!=(paid==amount?'paid':paid==0?'unpaid':'partial'))throw StateError('Inconsistent fee record');}
        final bill = FinanceBill.fromSnapshot(doc);
        if (studentIds.contains(bill.studentId)) {
          (result[bill.studentId] ??= []).add(bill);
        }
      } catch (error) {
        throw StateError('Invalid fee bill ' + doc.id + '. Check its fields in Finance before generating invoices.');
      }
    }
    return result;
  }

  Future<Map<String, int>> loadMaterialDues(Set<String> studentIds) async {
    if(tenant!=null)throw StateError('Material accounting is not connected yet.');
    final result = <String, int>{};
    await for (final doc in _studentRecords('inventory_sales', 'customerId', studentIds)) {
      final data = doc.data();
      final id = data['customerId'];
      if (id is! String || !studentIds.contains(id) ||
          data['customerType'] != 'student' ||
          data['department'] != 'stationery') continue;
      final paid = data['paidMinor'];
      final total = data['totalMinor'];
      if (paid is! num || total is! num) continue;
      final due = total.toInt() - paid.toInt();
      if (due > 0) result.update(id, (n) => n + due, ifAbsent: () => due);
    }
    return result;
  }
}
