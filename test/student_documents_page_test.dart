import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/student_documents_repository.dart';
import 'package:suffah_high_school/screens/student_documents_page.dart';

void main() {
  const folder = StudentDocumentFolder(
    id: 'test-1', name: 'Example Student', registrationNo: 'ST-TEST-1',
    classLabel: 'Class 4 – A', rollNo: '12',
    attachments: {'birth_certificate': {'name': 'certificate.pdf',
      'kind': 'birth_certificate', 'path': 'student-documents/test-1/example.pdf',
      'contentType': 'application/pdf', 'bytes': 2048}},
  );
  test('directory maps existing document metadata and searches file names', () {
    final record = StudentDocumentFolder.fromData('old', {
      'fullName': 'Legacy', 'classId': 'c1',
      'attachments': {'other_1': {'name': 'result.png', 'kind': 'other'}},
      'photoPath': 'student-photos/old/photo.webp',
    }, {'c1': 'Class 1'});
    expect(record.fileCount, 2);
    expect(record.registrationNo, 'old');
    expect(record.matches('result.png'), isTrue);
    expect(record.matches('class 1'), isTrue);
    expect(record.matches('unrelated'), isFalse);
  });

  testWidgets('student folder expands and search finds documents', (tester) async {
    await tester.pumpWidget(MaterialApp(home: StudentDocumentsPage(
      role: 'owner', folderLoader: () async => [folder],
    )));
    await tester.pumpAndSettle();
    expect(find.text('Example Student'), findsOneWidget);
    await tester.tap(find.text('Example Student'));
    await tester.pumpAndSettle();
    expect(find.text('certificate.pdf'), findsOneWidget);
    expect(find.text('Upload document'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('documents_search')), 'not found');
    await tester.pumpAndSettle();
    expect(find.text('No matching folders.'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('documents_search')), 'certificate.pdf');
    await tester.pumpAndSettle();
    expect(find.text('Example Student'), findsOneWidget);
  });

  testWidgets('documents center retains files and opens blank form and letter options', (tester) async {
    await tester.pumpWidget(MaterialApp(home:StudentDocumentsPage(role:'owner',folderLoader:()async=>[folder])));
    await tester.pumpAndSettle();
    expect(find.text('Documents Center'),findsOneWidget);
    expect(find.text('Student documents and invoices'),findsNothing);
    await tester.tap(find.text('Forms'));await tester.pumpAndSettle();
    await tester.tap(find.text('Admission application form'));await tester.pumpAndSettle();
    expect(find.text('Blank PDF'),findsOneWidget);expect(find.text('Auto-fill PDF'),findsNothing);
    await tester.tap(find.text('Registers'));await tester.pumpAndSettle();
    expect(find.text('Class enrollment register'),findsOneWidget);
    await tester.tap(find.text('Letters'));await tester.pumpAndSettle();
    expect(find.text('Student verification certificate'),findsOneWidget);
    // The additional Studio tab makes this tab strip scrollable on narrow windows.
    await tester.ensureVisible(find.text('Files & invoices'));await tester.pumpAndSettle();
    await tester.tap(find.text('Files & invoices'));await tester.pumpAndSettle();
    expect(find.text('Example Student'),findsOneWidget);
    expect(tester.takeException(),isNull);
  });

  testWidgets('document studio opens from its tab and edits a text element on mobile',(tester)async{
    tester.view.physicalSize=const Size(360,800);
    tester.view.devicePixelRatio=1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(home:StudentDocumentsPage(role:'owner',initialTab:6,folderLoader:()async=>[folder])));
    await tester.pumpAndSettle();
    expect(find.text('Untitled document'),findsOneWidget);
    expect(tester.takeException(),isNull);
    await tester.tap(find.text('Text'));
    await tester.pumpAndSettle();
    expect(find.text('Untitled document •'),findsOneWidget);
    await tester.ensureVisible(find.text('Properties'));
    await tester.tap(find.text('Properties'));
    await tester.pumpAndSettle();
    expect(find.text('Edit text'),findsOneWidget);
    expect(tester.takeException(),isNull);
    await tester.enterText(find.widgetWithText(TextField,'Content'),'My school letter');
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    expect(find.text('Edit text'),findsNothing);
    expect(tester.takeException(),isNull);
  });

  testWidgets('seller cannot load private student folders', (tester) async {
    var called = false;
    await tester.pumpWidget(MaterialApp(home: StudentDocumentsPage(
      role: 'canteen_seller', folderLoader: () async { called = true; return [folder]; },
    )));
    await tester.pumpAndSettle();
    expect(called, isFalse);
    expect(find.text('Only the owner or principal can manage student documents.'), findsOneWidget);
  });
  testWidgets('compact mobile header aligns filters and equal filled print buttons', (tester) async {
    tester.view.physicalSize=const Size(360,800);
    tester.view.devicePixelRatio=1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const second=StudentDocumentFolder(id:'test-2',name:'Another Student',registrationNo:'ST-TEST-2',classLabel:'Grade 10 – Long section name');
    await tester.pumpWidget(MaterialApp(home:StudentDocumentsPage(role:'owner',folderLoader:()async=>[folder,second])));
    await tester.pumpAndSettle();
    final filter=find.byKey(const Key('documents_class_filter'));
    final search=find.byKey(const Key('documents_search'));
    final invoice=find.byKey(const Key('documents_invoice_all'));
    final ids=find.byKey(const Key('documents_id_cards'));
    expect(tester.getCenter(filter).dy,closeTo(tester.getCenter(search).dy,1));
    expect(tester.getRect(filter).right,lessThan(tester.getRect(search).left));
    expect(tester.getCenter(invoice).dy,closeTo(tester.getCenter(ids).dy,1));
    expect(tester.getSize(invoice),tester.getSize(ids));
    expect(tester.widget(invoice),isA<FilledButton>());
    expect(tester.widget(ids),isA<FilledButton>());
    expect(find.text('ID cards'),findsOneWidget);
    expect(find.text('Example Student'),findsOneWidget);
    await tester.tap(filter);await tester.pumpAndSettle();
    await tester.tap(find.text('Class 4 – A').last);await tester.pumpAndSettle();
    expect(find.text('Another Student'),findsNothing);
    expect(find.text('Example Student'),findsOneWidget);
    await tester.enterText(search,'ST-TEST-1');await tester.pumpAndSettle();
    expect(find.text('Example Student'),findsOneWidget);
    await tester.tap(ids);await tester.pumpAndSettle();
    expect(find.text('Student ID cards'),findsOneWidget);
    expect(tester.takeException(),isNull);
  });

}
