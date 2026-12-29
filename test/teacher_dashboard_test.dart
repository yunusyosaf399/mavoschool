import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/staff_repository.dart';
import 'package:suffah_high_school/screens/teacher_dashboard.dart';
import 'package:suffah_high_school/screens/global_search_page.dart';
import 'package:suffah_high_school/screens/school_automation_page.dart';

void main(){
  test('tenant teacher navigation requires explicit grants and a scoped module implementation',(){
    const available={'attendance','leave','exams','tests','policy','assignment','homework','activity','salary','analytics'};
    expect(tenantTeacherModulesFor({},available).map((m)=>m.id),['leave']);
    final ids=tenantTeacherModulesFor({
      'teacher_attendance':true,'teacher_academics':true,'teacher_classwork':false,
      'teacher_payroll':true,'teacher_analytics':false,'messages':true,'teacher_profile':true,
    },available).map((m)=>m.id).toSet();
    expect(ids,{'attendance','leave','exams','tests','policy','salary'});
    expect(tenantTeacherModulesFor({'teacher_analytics':true},{'analytics'}),isEmpty);
    expect(tenantTeacherModulesFor({'teacher_analytics':true,'teacher_academics':true},{'analytics'}).map((m)=>m.id),['analytics']);
  });

  testWidgets('tenant shell retains school identity and does not expose legacy search or modules',(tester)async{
    tester.view.physicalSize=const Size(1440,900);
    tester.view.devicePixelRatio=1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(home:TeacherDashboard(
      displayName:'Teacher',staffId:'EMP-2026-0001',testMode:true,
      tenantSchoolName:'Example Academy',tenantModuleIds:const {'attendance','leave','exams','salary'},
      permissions:const {'teacher_attendance':true,'teacher_academics':false,'teacher_payroll':false},
      assignmentStream:Stream.value(const <TeacherAssignment>[]),
      moduleBuilder:(id)=>Scaffold(appBar:AppBar(title:Text('Scoped $id')),body:const Text('Scoped module')),
    )));
    await tester.pumpAndSettle();
    final sidebar=find.byKey(const Key('teacher_sidebar'));
    expect(find.text('Example Academy'),findsOneWidget);
    expect(find.text('Example Academy · Teacher'),findsOneWidget);
    expect(find.text('My salary'),findsNothing);
    expect(find.text('Examinations & marks'),findsNothing);
    expect(find.text('My class attendance'),findsWidgets);
    await tester.tap(find.descendant(of:sidebar,matching:find.text('My class attendance')));
    await tester.pumpAndSettle();
    expect(find.text('Scoped attendance'),findsOneWidget);
    await tester.tap(find.byTooltip('Global search (Ctrl+F)'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField),'attendance');
    await tester.pumpAndSettle();
    final targets=tester.widget<GlobalSearchPage>(find.byType(GlobalSearchPage)).targets;
    expect(targets.map((t)=>t.id).toSet(),{'teacher.dashboard','teacher.attendance','teacher.leave'});
    expect(tester.takeException(),isNull);
  });

  test('teacher navigation and search share the permission-filtered catalog',(){
    final limited=teacherModulesFor({'teacher_academics':false,'teacher_payroll':false,'teacher_classwork':false});
    final ids=limited.map((m)=>m.id).toSet();
    expect(ids,contains('profile'));
    expect(ids,contains('notices'));
    expect(schoolNoticeSection('marksReminder',role:'teacher'),'exams');
    expect(schoolNoticeSection('attendanceReminder',role:'teacher'),'attendance');
    expect(schoolNoticeSection('teacherAssignmentDue',role:'teacher'),'assignment');
    expect(schoolNoticeSection('teacherHomeworkReview',role:'teacher'),'homework');
    expect(schoolNoticeSection('teacherTimetable',role:'teacher'),'timetable');
    expect(schoolNoticeSection('salaryPartial',role:'teacher'),'salary');
    expect(schoolNoticeGroup('marksReminder'),'Exams');
    expect(schoolNoticeGroup('teacherHomeworkDue'),'Classwork');
    expect(ids,contains('attendance'));
    for(final forbidden in ['exams','paper','tests','policy','analytics','salary','assignment','homework','activity']){
      expect(ids,isNot(contains(forbidden)));
    }
    expect(teacherModulesFor({'teacher_analytics':false}).map((m)=>m.id),isNot(contains('analytics')));
    expect(teacherModulesFor({}).map((m)=>m.id),contains('paper'));
  });

  testWidgets('teacher shell retains sidebar, opens search targets and preserves permissions',(tester)async{
    tester.view.physicalSize=const Size(1440,900);
    tester.view.devicePixelRatio=1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var directoryLoads=0;
    await tester.pumpWidget(MaterialApp(home:TeacherDashboard(
      displayName:'Teacher',staffId:'staff1',testMode:true,
      permissions:const {'teacher_payroll':false,'messages':false},
      assignmentStream:Stream.value(const [
        TeacherAssignment(id:'a',staffId:'staff1',classId:'class1',className:'Grade 1 A',subject:'English',active:true),
      ]),
      analyticsLoader:(section,period)async=>{'released':3,'submitted':1,'average':82.5,'rows':[
        {'name':'Grade 1 A · English','average':82.5},
      ]},
      searchRecordsLoader:()async{directoryLoads++;return [];},
      moduleBuilder:(id)=>Scaffold(appBar:AppBar(title:Text('Module '+id)),body:const Text('Module body')),
    )));
    await tester.pumpAndSettle();
    expect(find.text('Assigned classes'),findsOneWidget);
    expect(find.text('82.5%'),findsWidgets);
    expect(find.text('My salary'),findsNothing);
    final sidebar=find.byKey(const Key('teacher_sidebar'));
    expect(sidebar,findsOneWidget);
    await tester.tap(find.descendant(of:sidebar,matching:find.text('School notifications')));await tester.pumpAndSettle();
    expect(find.text('Module notices'),findsOneWidget);
    await tester.tap(find.byTooltip('Back'));await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Collapse menu'));await tester.pumpAndSettle();
    expect(tester.getSize(sidebar).width,72);
    await tester.tap(find.byTooltip('Expand menu'));await tester.pumpAndSettle();
    expect(tester.getSize(sidebar).width,235);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(find.text('Global search'),findsOneWidget);
    expect(directoryLoads,0);
    expect(tester.widget<GlobalSearchPage>(find.byType(GlobalSearchPage)).targets.singleWhere((t)=>t.id=='teacher.paper').kind,'Actions');
    await tester.enterText(find.byType(TextField),'create exam paper');
    await tester.pumpAndSettle();
    expect(directoryLoads,1);
    expect(find.byKey(const ValueKey('teacher.paper')),findsOneWidget);
    await tester.enterText(find.byType(TextField),'question paper');
    await tester.pumpAndSettle();
    expect(directoryLoads,1);
    expect(find.byKey(const ValueKey('teacher.paper')),findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Module paper'),findsOneWidget);
    expect(sidebar,findsOneWidget);
    await tester.tap(find.byTooltip('Back'));await tester.pumpAndSettle();
    expect(find.byKey(const Key('teacher_dashboard_scroll')),findsOneWidget);
    expect(tester.takeException(),isNull);
  });
}
