import 'package:suffah_high_school/data/school_print_identity.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/finance_models.dart';
import 'package:suffah_high_school/data/student_invoice_repository.dart';
import 'package:suffah_high_school/data/student_documents_repository.dart';
import 'package:suffah_high_school/data/student_print_documents.dart';

FinanceBill bill(String month, int amount, int paid,
    {String category = 'tuition', String subcategory = ''}) =>
  FinanceBill(id: month + category + subcategory, amountMinor: amount,
      paidMinor: paid, month: month, category: category,
      subcategory: subcategory, title: category);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('includes multi-year tuition arrears without charging payments twice', () {
    final invoice = StudentFeeInvoice.build(
      through: DateTime(2026, 11),
      bills: [
        bill('2023-01', 10000, 0),
        bill('2024-08', 20000, 5000),
        bill('2024-09', 20000, 20000),
        bill('2026-10', 30000, 10000),
        bill('2026-11', 30000, 0),
        bill('2026-12', 30000, 0),
      ],
    );
    expect(invoice.months.length, 14);
    expect(invoice.months.first.month, '2023-01');
    expect(invoice.tuitionDue, 75000);
    expect(invoice.overdueTuition, 25000);
    expect(invoice.totalDue, 75000);
    expect(invoice.months.any((m) => m.month == '2024-09'), isFalse);
  });

  test('optional fees are selected, net of payment, and never double-counted', () {
    final bills = [
      bill('2026-11', 20000, 10000),
      bill('2025-05', 5000, 1000, category: 'transport'),
      bill('2026-11', 6000, 2000, category: 'one_time', subcategory: 'Examination Fee'),
      bill('2026-11', 3000, 0, category: 'one_time', subcategory: 'Uniform Fee'),
      bill('2026-11', 1000, 1000, category: 'one_time', subcategory: 'Examination Fee'),
    ];
    final invoice = StudentFeeInvoice.build(through: DateTime(2026, 11),
      bills: bills, includeOther: {'Examination Fee'}, materialDue: 2500);
    expect(invoice.tuitionDue, 10000);
    expect(invoice.transportDue, 4000);
    expect(invoice.otherDue, 4000);
    expect(invoice.totalDue, 20500);
    final tuitionOnly = StudentFeeInvoice.build(through: DateTime(2026, 11),
      bills: bills, includeTransport: false);
    expect(tuitionOnly.totalDue, 10000);
  });

  test('missing generated months remain blank, not fabricated bills', () {
    final invoice = StudentFeeInvoice.build(through: DateTime(2026, 11), bills: []);
    expect(invoice.months.length, 12);
    expect(invoice.months.every((m) => !m.hasTuition), isTrue);
    expect(invoice.totalDue, 0);
  });

  test('invalid unpaid date fails instead of silently losing arrears', () {
    expect(() => StudentFeeInvoice.build(through: DateTime(2026, 11),
      bills: [bill('', 100, 0)]), throwsStateError);
  });

  test('normal invoices keep monthly and extra dues in one half-sheet', () {
    final invoice = StudentFeeInvoice.build(through: DateTime(2026, 11),
      bills: [
        bill('2026-11', 120000, 0, category: 'one_time', subcategory: 'Certificate Fee'),
        bill('2026-11', 230000, 0, category: 'one_time', subcategory: 'Promotions Fee'),
      ],
      includeOther: {'Certificate Fee', 'Promotions Fee'});
    final parts = planInvoicePrintParts(invoice);
    expect(parts.length, 1);
    expect(parts.single.months.length, 12);
    expect(parts.single.extras.map((e) => e.value), [120000, 230000]);
    expect(invoice.totalDue, 350000);
  });

  test('long arrears are carried once while only twelve months are printed', () {
    final invoice = StudentFeeInvoice.build(through: DateTime(2026, 11),
      bills: [
        for (var i = 0; i < 48; i++)
          bill(financeMonth(DateTime(2026, 11 - i)), 20000, 5000),
        bill('2024-01', 5000, 1000, category: 'transport'),
        bill('2026-11', 120000, 0, category: 'one_time', subcategory: 'Certificate Fee'),
      ],
      includeOther: {'Certificate Fee'}, materialDue: 5000);
    final part = planInvoicePrintParts(invoice).single;
    expect(part.months.length, 12);
    expect(part.months.first.month, '2025-12');
    expect(part.months.last.month, '2026-11');
    expect(Map.fromEntries(part.extras)['Overdue tuition'], 36 * 15000);
    expect(Map.fromEntries(part.extras)['Overdue transport'], 4000);
    expect(part.monthlyDue, 12 * 15000);
    expect(part.months.first.tuitionDue, 15000); // source balance unchanged
    final displayedDue = part.monthlyDue + part.additionalDue;
    expect(displayedDue, invoice.totalDue);
  });

  test('many optional dues continue without repeating the monthly balances', () {
    final names = {for (var i = 0; i < 19; i++) 'Fee $i'};
    final invoice = StudentFeeInvoice.build(through: DateTime(2026, 11),
      bills: [
        bill('2023-11', 20000, 0),
        bill('2026-11', 30000, 0),
        for (final name in names)
          bill('2026-11', 1000, 0, category: 'one_time', subcategory: name),
      ], includeOther: names);
    final parts = planInvoicePrintParts(invoice);
    expect(parts.length, 2);
    expect(parts.first.months.length, 12);
    expect(parts.last.months, isEmpty);
    expect(parts.last.monthlyDue, 0);
    expect(parts.expand((p) => p.extras).length, 20);
    expect(parts.expand((p) => p.extras).where((e) => e.key == 'Overdue tuition').length, 1);
    expect(parts.fold<int>(0, (n, p) => n + p.monthlyDue + p.additionalDue), invoice.totalDue);
  });

  test('includes October and November in the 12-month subtotal', () {
    final invoice = StudentFeeInvoice.build(through: DateTime(2026, 11),
      bills: [
        bill('2026-10', 350000, 0),
        bill('2026-11', 350000, 0),
        bill('2026-10', 300000, 0, category: 'transport'),
        bill('2026-11', 300000, 0, category: 'transport'),
        bill('2026-11', 120000, 0, category: 'one_time', subcategory: 'Certificate Fee'),
      ], includeOther: {'Certificate Fee'});
    final part = planInvoicePrintParts(invoice).single;
    final october = part.months.firstWhere((m) => m.month == '2026-10');
    expect(part.isOverdueMonth(october), isFalse);
    expect(part.monthlyTuitionDue(october), 350000);
    expect(part.monthlyTransportDue(october), 300000);
    expect(Map.fromEntries(part.extras), {'Certificate Fee': 120000});
    expect(part.monthlyDue, 1300000);
    expect(part.additionalDue, 120000);
    expect(part.monthlyDue + part.additionalDue, 1420000);
    expect(invoice.totalDue, 1420000);
  });

  test('overdue cutoff excludes the first displayed month and respects payments', () {
    final invoice = StudentFeeInvoice.build(through: DateTime(2026, 11),
      bills: [
        bill('2025-10', 50000, 50000),
        bill('2025-11', 350000, 100000),
        bill('2025-11', 300000, 50000, category: 'transport'),
        bill('2025-12', 350000, 150000),
        bill('2025-12', 300000, 100000, category: 'transport'),
        bill('2026-11', 350000, 0),
        bill('2026-12', 350000, 0),
      ]);
    final part = planInvoicePrintParts(invoice).single;
    expect(invoice.periodStart, '2025-12');
    expect(part.months.length, 12);
    expect(part.months.first.month, '2025-12');
    expect(part.isOverdueMonth(part.months.first), isFalse);
    expect(invoice.overdueTuition, 250000);
    expect(invoice.overdueTransport, 250000);
    expect(invoice.periodTuitionDue, 550000);
    expect(invoice.periodTransportDue, 200000);
    expect(part.monthlyDue, 750000);
    expect(part.additionalDue, 500000);
    expect(part.monthlyDue + part.additionalDue, invoice.totalDue);
    expect(invoice.totalDue, 1250000);
    expect(invoicePeriodStart('2027-01'), '2026-02');
  });

  test('renders compact two-student invoice PDF with separate fee table', () async {
    const students = [
      StudentDocumentFolder(id: 'one', name: 'Student One', registrationNo: '1001',
        guardianName: 'Guardian One', classLabel: 'Class 1 – A', campus: 'Main'),
      StudentDocumentFolder(id: 'two', name: 'Student Two', registrationNo: '1002',
        guardianName: 'محمد', classLabel: 'Class 1 – B', campus: 'Main'),
    ];
    final date = DateTime(2026, 11, 29);
    final invoice = StudentFeeInvoice.build(through: date, bills: [
      for (var i = 0; i < 12; i++)
        bill(financeMonth(DateTime(2026, 11 - i)), 20000, 5000),
      for (final category in ['Certificate Fee', 'Promotions Fee', 'Uniform Fee', 'Fines', 'Other'])
        bill('2026-11', 120000, 0, category: 'one_time', subcategory: category),
    ], includeOther: {'Certificate Fee', 'Promotions Fee', 'Uniform Fee', 'Fines', 'Other'});
    expect(planInvoicePrintParts(invoice).length, 1);
    final bytes = await StudentPrintDocuments.invoices(students,
      {for (final student in students) student.id: invoice}, date);
    expect(bytes.take(4), [37, 80, 68, 70]); // %PDF
    expect(RegExp(r'/Type\s*/Page\b').allMatches(String.fromCharCodes(bytes)).length,1);
    final registered=await StudentPrintDocuments.invoices(students,{for(final student in students)student.id:invoice},date,branding:const RegisteredPrintIdentity(name:'Registered School',address:'School Street'));
    expect(registered.take(4),[37,80,68,70]);
    expect(RegExp(r'/Type\s*/Page\b').allMatches(String.fromCharCodes(registered)).length,1);
  });

  test('student ID and certificate also use bundled Unicode fonts', () async {
    const student = StudentDocumentFolder(
      id: 'unicode', name: 'Student محمد', registrationNo: '1003',
      guardianName: 'محمد', classLabel: 'Grade 2 A',
    );
    final id = await StudentPrintDocuments.idCard(student);
    final certificate = await StudentPrintDocuments.certificate(
      student, DateTime(2026, 11, 29),
    );
    expect(id.take(4), [37, 80, 68, 70]);
    expect(certificate.take(4), [37, 80, 68, 70]);
  });

  test('bulk PDF generates 25 students with historical dues', () async {
    final students = List.generate(25, (i) => StudentDocumentFolder(
      id: 'bulk-$i', name: 'Student $i', registrationNo: 'ST-$i',
      classLabel: 'Grade 4 A',
    ));
    final date = DateTime(2026, 11, 29);
    final invoices = {
      for (final student in students)
        student.id: StudentFeeInvoice.build(through: date, bills: [
          bill('2026-11', 350000, 10000),
          bill('2025-11', 350000, 20000),
        ]),
    };
    final bytes = await StudentPrintDocuments.invoices(students, invoices, date);
    expect(bytes.take(4), [37, 80, 68, 70]);
    final raw = String.fromCharCodes(bytes);
    expect(RegExp(r'/Type\s*/Page\b').allMatches(raw).length, 13);
  });

}
