import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/analytics_period.dart';
import 'package:suffah_high_school/screens/role_portal_pages.dart';
import 'package:suffah_high_school/screens/school_message_shortcut.dart';
import 'package:suffah_high_school/screens/school_automation_page.dart';

void main(){
  test('parent notification categories map only to appropriate sections',(){
    expect(schoolNoticeGroup('feePayment'),'Fees');
    expect(schoolNoticeSection('examRescheduled'),'exams');
    expect(schoolNoticeSection('homeworkDue'),'homework');
    expect(schoolNoticeSection('assignmentAssigned'),'assignments');
    expect(schoolNoticeSection('attendanceLate'),'attendance');
    expect(schoolNoticeSection('leaveDecision'),'leave');
    expect(parentModulesFor({'parent_attendance':false}).any((m)=>m.$1=='leave'),isFalse);
    expect(schoolNoticeSection('salaryPaid'),isNull);
  });
  test('parent overview filters and excludes unreleased marks',(){
    const p=AnalyticsPeriod(AnalyticsScope.month,2026,12);
    final rows=<Map<String,dynamic>>[
      {'examDate':'2026-12-01','resultStatus':'released','score':18,'maxMarks':20},
      {'examDate':'2026-12-02','resultStatus':'released','score':30,'maxMarks':40},
      {'examDate':'2026-12-03','resultStatus':'draft','score':0,'maxMarks':20},
      {'examDate':'2026-11-03','resultStatus':'released','score':0,'maxMarks':20},
    ];
    expect(parentOverviewMetrics('exams',rows,p),{'released':2,'average':80});
    expect(parentOverviewMetrics('attendance',[],p)['rate'],isNull);
    expect(parentModulesFor({'parent_fees':false}).any((m)=>m.$1=='fees'),isFalse);
  });
  testWidgets('parent workspace selects children and keeps persistent sidebar',(tester)async{
    tester.view.physicalSize=const Size(1440,900);
    tester.view.devicePixelRatio=1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(home:ParentPortalPage(
      displayName:'Parent',permissions:const {'parent_fees':false,'messages':false},testMode:true,
      childrenLoader:()async=>{'rows':[{'id':'a','name':'Child A','className':'Grade 1'},{'id':'b','name':'Child B','className':'Grade 2'}]},
      sectionLoader:(id,section)async=>{'rows':<Map<String,dynamic>>[]},
      moduleBuilder:(id,section)=>Scaffold(appBar:AppBar(title:Text(id+' '+section)),body:const Text('Child section')),
    )));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('parent_sidebar')),findsOneWidget);
    expect(find.text('Fees and dues'),findsNothing);
    await tester.tap(find.descendant(of:find.byKey(const Key('parent_sidebar')),matching:find.text('School notifications')));await tester.pumpAndSettle();
    expect(find.text('a notices'),findsOneWidget);
    await tester.tap(find.descendant(of:find.byKey(const Key('parent_sidebar')),matching:find.text('Leave requests')));await tester.pumpAndSettle();
    expect(find.text('a leave'),findsOneWidget);
    await tester.tap(find.descendant(of:find.byKey(const Key('parent_sidebar')),matching:find.text('Dashboard')));await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Collapse menu'));await tester.pumpAndSettle();
    expect(tester.getSize(find.byKey(const Key('parent_sidebar'))).width,72);
    await tester.tap(find.byTooltip('Expand menu'));await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<int>).first);await tester.pumpAndSettle();
    await tester.tap(find.text('Child B · Grade 2').last);await tester.pumpAndSettle();
    expect(find.text('Child B'),findsOneWidget);
    await tester.tap(find.descendant(of:find.byKey(const Key('parent_sidebar')),matching:find.text('Profile')));await tester.pumpAndSettle();
    expect(find.text('b profile'),findsOneWidget);
    expect(find.byKey(const Key('parent_sidebar')),findsOneWidget);
    expect(tester.takeException(),isNull);
  });
  testWidgets('floating message shortcut opens once and preserves existing page',(tester)async{
    await tester.pumpWidget(MaterialApp(home:SchoolMessageShortcut(admin:false,
      pageBuilder:(_)=>Scaffold(appBar:AppBar(title:const Text('Chat test'))),
      child:const Scaffold(body:TextField(key:Key('draft'))),
    )));
    await tester.enterText(find.byKey(const Key('draft')),'Unfinished work');
    await tester.tap(find.byKey(const Key('school_message_shortcut')));await tester.pumpAndSettle();
    expect(find.text('Chat test'),findsOneWidget);
    await tester.pageBack();await tester.pumpAndSettle();
    expect(find.text('Unfinished work'),findsOneWidget);
    expect(tester.takeException(),isNull);
  });
}
