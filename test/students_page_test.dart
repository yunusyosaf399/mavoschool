import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/school_repository.dart';
import 'package:suffah_high_school/screens/students_page.dart';
import 'package:suffah_high_school/screens/student_status_dialog.dart';

void main() {
  test('enrollment status preserves admission drafts and does not infer an exit reason',(){
    expect(studentEnrollmentStatus('draft',false,null),'draft');
    expect(studentEnrollmentStatus('admitted',true,null),'active');
    expect(studentEnrollmentStatus('admitted',false,null),'archived');
    expect(studentEnrollmentStatus('admitted',false,'graduated'),'graduated');
    expect(studentStatusChoices('principal','active'),['graduated','withdrawn']);
    expect(studentStatusChoices('principal','dismissed'),isEmpty);
    expect(studentStatusChoices('owner','dismissed'),contains('active'));
    expect(studentStatusChoices('teacher','active'),isEmpty);
  });
  testWidgets('graduate register filters students without losing other records',(tester)async{
    StudentRecord row(String id,bool active,String? status)=>StudentRecord(id:id,admissionNo:id,fullName:id,classId:'c1',guardianName:'',guardianPhone:'',gender:'',rollNo:'',active:active,enrollmentStatus:status);
    await tester.pumpWidget(MaterialApp(home:StudentsPage(initialStatus:'graduated',
      classesStream:Stream.value(const [SchoolClass(id:'c1',name:'Class 1',section:'',active:true)]),
      studentsStream:Stream.value([row('Current student',true,null),row('Graduate record',false,'graduated'),row('Withdrawn record',false,'withdrawn')]))));
    await tester.pumpAndSettle();
    expect(find.text('Graduate record'),findsOneWidget);
    expect(find.text('Current student'),findsNothing);
    expect(find.text('Withdrawn record'),findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('search and filters stay fixed while student records scroll', (tester) async {
    for (final size in [const Size(390, 760), const Size(1280, 800)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      final records = List.generate(40, (i) => StudentRecord(
        id: 'student-$i', admissionNo: 'ST-$i', fullName: 'Student $i',
        classId: 'grade-1-a', guardianName: 'Guardian $i', guardianPhone: '',
        gender: 'Not specified', rollNo: '$i', active: true,
      ));
      await tester.pumpWidget(MaterialApp(home: StudentsPage(
        key: ValueKey(size),
        classesStream: Stream.value(const [
          SchoolClass(id: 'grade-1-a', name: 'Grade 1', section: 'A', active: true),
        ]),
        studentsStream: Stream.value(records),
      )));
      await tester.pumpAndSettle();
      final search = find.byKey(const Key('student_search_input'));
      final filter = find.byKey(const Key('student_class_filter'));
      final active = find.byKey(const Key('student_active_filter'));
      final list = find.byKey(const Key('students_scroll_view'));
      final searchRect = tester.getRect(search);
      final filterRect = tester.getRect(filter);
      final activeRect = tester.getRect(active);
      expect(find.text('Admissions & student records'), findsNothing);
      expect(find.text('Find or add student records. Start by creating a class.'), findsNothing);
      expect(find.text('Student 0 | Guardian 0'), findsOneWidget);
      await tester.drag(list, const Offset(0, -1100));
      await tester.pumpAndSettle();
      final scrollable = find.descendant(of: list, matching: find.byType(Scrollable)).first;
      expect(tester.state<ScrollableState>(scrollable).position.pixels, greaterThan(0));
      expect(tester.getRect(search), searchRect);
      expect(tester.getRect(filter), filterRect);
      expect(tester.getRect(active), activeRect);
      expect(find.text('Add student'), findsOneWidget);
      await tester.enterText(search, 'Student 39');
      await tester.pumpAndSettle();
      expect(find.descendant(of: list, matching: find.text('Student 39 | Guardian 39')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });

  testWidgets('Student actions remain visible before Firestore loads', (tester) async {
    // Broadcast controllers close immediately even if widgets unsubscribe.
    // A single-subscription controller can leave close() waiting forever.
    final classes = StreamController<List<SchoolClass>>.broadcast();
    final students = StreamController<List<StudentRecord>>.broadcast();
    addTearDown(() async {
      await classes.close();
      await students.close();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: StudentsPage(
          classesStream: classes.stream,
          studentsStream: students.stream,
        ),
      ),
    );
    expect(find.text('Add student'), findsOneWidget);
    expect(find.text('Manage classes & sections'), findsOneWidget);
    expect(find.text('Loading class list…'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
    expect(tester.getRect(find.text('Add student')).bottom, lessThan(800));
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Missing class shows actionable setup rather than blank screen', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: StudentsPage(
          classesStream: Stream.value(<SchoolClass>[]),
          studentsStream: Stream.value(<StudentRecord>[]),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Create your first class'), findsOneWidget);
    expect(find.byKey(const Key('students_scroll_view')), findsOneWidget);
    expect(find.text('Add student'), findsOneWidget);
  });

  testWidgets('Empty student list gives a clear admission action', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: StudentsPage(
          classesStream: Stream.value(const [
            SchoolClass(id: 'grade-1-a', name: 'Grade 1', section: 'A', active: true),
          ]),
          studentsStream: Stream.value(<StudentRecord>[]),
        ),
      ),
    );
    // The class snapshot must render before the nested students stream binds.
    await tester.pumpAndSettle();
    expect(find.text('No students yet'), findsOneWidget);
    expect(find.text('Create first admission'), findsOneWidget);
  });
}
