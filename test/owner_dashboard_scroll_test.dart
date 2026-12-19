import 'dart:async';
import 'package:flutter/services.dart';
import 'dart:ui' show PointerDeviceKind;
import 'package:suffah_high_school/screens/owner_analytics.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/school_repository.dart';
import 'package:suffah_high_school/screens/owner_dashboard.dart';
import 'package:suffah_high_school/screens/global_search_page.dart';
import 'package:suffah_high_school/screens/school_automation_page.dart';

void main() {
  test('administrator notice routing cannot grant a module outside the role',(){
    expect(schoolNoticeSection('adminFeeCollections',role:'owner'),'financeCollections');
    expect(schoolNoticeSection('adminSalaryLiability',role:'principal'),'financeSalary');
    expect(schoolNoticeSection('adminFeeOutstanding',role:'accountant'),isNull);
    expect(schoolNoticeSection('adminResultsReview',role:'examiner'),'exams');
    expect(schoolNoticeSection('adminChangesPending',role:'examiner'),isNull);
    expect(schoolNoticeSection('adminLeavePending',role:'principal'),'leave');
    expect(schoolNoticeSection('lowStockCanteen',role:'canteen_seller'),'canteen');
    expect(schoolNoticeSection('lowStockStationery',role:'canteen_seller'),isNull);
    expect(schoolNoticeSection('lowStockStationery',role:'inventory_manager'),'stationery');
    expect(schoolNoticeSection('adminAttendance',role:'teacher'),isNull);
    expect(schoolNoticeGroup('adminResultsReview'),'Exams');
    expect(schoolNoticeGroup('adminChangesPending'),'Approvals');
  });

  testWidgets('dashboard Cashbook shortcut opens finance and keeps navigation',(tester)async{
    tester.view.physicalSize=const Size(1280,800);
    tester.view.devicePixelRatio=1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(home:OwnerDashboard(
      displayName:'Owner',summaryLoader:()async=>const SchoolSummary(students:3,classes:11),
      financePreview:const SizedBox(height:100),
      moduleBuilder:(i)=>Scaffold(body:Text('Module '+i.toString())),
    )));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('dashboard_cashbook')),findsOneWidget);
    expect(find.byTooltip('Refresh dashboard analytics'),findsNothing);
    await tester.tap(find.byKey(const Key('dashboard_cashbook')));
    await tester.pumpAndSettle();
    expect(find.text('Module 3'),findsOneWidget);
    expect(find.byKey(const Key('persistent_school_sidebar')),findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(),isNull);
  });

  testWidgets('desktop floating controls collapse, drag and reopen without a toolbar',(tester)async{
    tester.view.physicalSize=const Size(1280,800);
    tester.view.devicePixelRatio=1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(home:OwnerDashboard(
      displayName:'Owner',summaryLoader:()async=>const SchoolSummary(students:3,classes:11),
      financePreview:const SizedBox(height:100),
      moduleBuilder:(i)=>Scaffold(body:Text('Module '+i.toString())),
    )));
    await tester.pumpAndSettle();
    final handle=find.byKey(const Key('desktop_floating_tools_toggle'));
    expect(find.byKey(const Key('school_main_toolbar')),findsNothing);
    expect(handle,findsOneWidget);
    expect(find.byTooltip('Reload dashboard cache'),findsNothing);
    final before=tester.getCenter(handle);
    await tester.drag(handle,const Offset(-180,-120));
    await tester.pumpAndSettle();
    final after=tester.getCenter(handle);
    expect(after.dx,lessThan(before.dx-80));
    expect(after.dy,lessThan(before.dy-60));
    await tester.tap(handle);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Reload dashboard cache'),findsOneWidget);
    expect(find.byTooltip('Appearance and dashboard settings'),findsOneWidget);
    final settings=tester.getCenter(find.byTooltip('Appearance and dashboard settings'));
    final reload=tester.getCenter(find.byTooltip('Reload dashboard cache'));
    expect(settings.dx,closeTo(reload.dx,1));
    expect(settings.dy,lessThan(reload.dy));
    final material=tester.widget<Material>(find.byKey(const Key('desktop_floating_tools')));
    expect(material.type,MaterialType.transparency);

    await tester.tap(find.byTooltip('Freeze quick actions'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Unfreeze quick actions'),findsOneWidget);
    expect(tester.widget<IconButton>(handle).onPressed,isNull);
    final frozen=tester.getCenter(handle);
    await tester.drag(handle,const Offset(-120,-80));
    await tester.pumpAndSettle();
    expect(tester.getCenter(handle),frozen);
    await tester.tap(find.byTooltip('Reload dashboard cache'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Unfreeze quick actions'),findsOneWidget);
    expect(tester.getCenter(handle),frozen);
    await tester.tap(find.byKey(const Key('dashboard_cashbook')));
    await tester.pumpAndSettle();
    expect(find.text('Module 3'),findsOneWidget);
    expect(find.byTooltip('Unfreeze quick actions'),findsOneWidget);
    expect(tester.getCenter(handle),frozen);
    await tester.tap(find.byTooltip('Unfreeze quick actions'));
    await tester.pumpAndSettle();
    expect(tester.widget<IconButton>(handle).onPressed,isNotNull);
    await tester.tap(handle);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Reload dashboard cache'),findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(),isNull);
  });

  testWidgets('owner shortcuts open search, students and finance sequence', (tester) async {
    tester.view.physicalSize=const Size(1280,800);
    tester.view.devicePixelRatio=1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(home:OwnerDashboard(
      displayName:'School Owner',summaryLoader:()async=>const SchoolSummary(students:3,classes:11),
      financePreview:const SizedBox(height:100),moduleBuilder:(index)=>Scaffold(body:Text('Module $index')),
    )));
    await tester.pumpAndSettle();
    Future<void> chord(LogicalKeyboardKey key)async{
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    }
    await chord(LogicalKeyboardKey.keyF);
    await tester.pump(const Duration(seconds:1));await tester.pumpAndSettle();
    expect(find.byType(TextField),findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);await tester.pumpAndSettle();
    await chord(LogicalKeyboardKey.keyS);await tester.pumpAndSettle();
    expect(find.text('Module 0'),findsOneWidget);
    await chord(LogicalKeyboardKey.keyF);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit1);await tester.pumpAndSettle();
    expect(find.text('Module 3'),findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(),isNull);
  });

  testWidgets('Backspace returns one page and preserves text editing and guarded routes',(tester)async{
    tester.view.physicalSize=const Size(1280,800);
    tester.view.devicePixelRatio=1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(home:OwnerDashboard(
      displayName:'Owner',summaryLoader:()async=>const SchoolSummary(students:3,classes:11),
      financePreview:const SizedBox(height:100),
      moduleBuilder:(i)=>Scaffold(body:Builder(builder:(context)=>Column(children:[
        Text('Module $i'),
        TextButton(onPressed:()=>Navigator.of(context).push<void>(MaterialPageRoute(
          builder:(_)=>Scaffold(body:Column(children:[
            const Text('Detail route'),
            const TextField(key:Key('backspace_editor')),
            TextButton(onPressed:()=>FocusManager.instance.primaryFocus?.unfocus(),child:const Text('Finish editing')),
          ])),
        )),child:const Text('Open detail')),
        TextButton(onPressed:()=>Navigator.of(context).push<void>(MaterialPageRoute(
          builder:(_)=>const PopScope(canPop:false,child:Scaffold(body:Text('Guarded route'))),
        )),child:const Text('Open guarded route')),
      ]))),
    )));
    await tester.pumpAndSettle();
    Future<void> back()async{
      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.pumpAndSettle();
    }
    final sidebar=find.byKey(const Key('persistent_school_sidebar'));
    await tester.tap(find.descendant(of:sidebar,matching:find.text('Students')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open detail'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('backspace_editor')),'ABC');
    await back();
    expect(find.text('Detail route'),findsOneWidget);
    await tester.tap(find.text('Finish editing'));
    await tester.pumpAndSettle();
    await back();
    expect(find.text('Module 0'),findsOneWidget);
    expect(sidebar,findsOneWidget);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await back();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(find.text('Module 0'),findsOneWidget);
    await back();
    expect(find.byKey(const Key('owner_dashboard_scroll')),findsOneWidget);
    await back();
    expect(find.byKey(const Key('owner_dashboard_scroll')),findsOneWidget);
    await tester.tap(find.descendant(of:sidebar,matching:find.text('Students')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open guarded route'));
    await tester.pumpAndSettle();
    await back();
    expect(find.text('Guarded route'),findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(),isNull);
  });

  testWidgets('dashboard search opens filtered accessible modules', (tester) async {
    tester.view.physicalSize=const Size(1440,900);
    tester.view.devicePixelRatio=1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(home:OwnerDashboard(
      displayName:'School Owner',
      summaryLoader:()async=>const SchoolSummary(students:3,classes:11),
      financePreview:const SizedBox(height:100),
      moduleBuilder:(index)=>Scaffold(body:Text('Module $index')),
    )));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('dashboard_global_search')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField),'finance');
    await tester.pumpAndSettle();
    final result=find.widgetWithText(ListTile,'Fees & Finance');
    expect(result,findsOneWidget);
    await tester.tap(result);
    await tester.pumpAndSettle();
    expect(find.text('Module 3'),findsOneWidget);
    expect(find.byKey(const Key('persistent_school_sidebar')),findsOneWidget);
    expect(tester.takeException(),isNull);
  });

  testWidgets('collapsed sidebar expands on mouse hover without moving page and can be disabled', (tester) async {
    tester.view.physicalSize=const Size(1280,800);
    tester.view.devicePixelRatio=1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(home:OwnerDashboard(
      displayName:'School Owner',
      summaryLoader:() async=>const SchoolSummary(students:3,classes:11),
      financePreview:const SizedBox(height:100),
    )));
    await tester.pumpAndSettle();
    final sidebar=find.byKey(const Key('persistent_school_sidebar'));
    await tester.tap(find.byTooltip('Collapse navigation'));
    await tester.pumpAndSettle();
    expect(tester.getSize(sidebar).width,72);
    final page=find.byKey(const Key('owner_dashboard_scroll'));
    final pageRect=tester.getRect(page);
    final mouse=await tester.createGesture(kind:PointerDeviceKind.mouse);
    await mouse.addPointer(location:const Offset(600,300));
    await mouse.moveTo(tester.getCenter(sidebar));
    await tester.pumpAndSettle();
    expect(tester.getSize(sidebar).width,235);
    expect(tester.getRect(page),pageRect);
    await mouse.moveTo(const Offset(600,300));
    await tester.pump(const Duration(milliseconds:180));
    await tester.pumpAndSettle();
    expect(tester.getSize(sidebar).width,72);
    await tester.tap(find.byTooltip('Expand quick actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Appearance and dashboard settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sidebar_hover_setting')));
    await tester.pumpAndSettle();
    await mouse.moveTo(tester.getCenter(sidebar));
    await tester.pumpAndSettle();
    expect(tester.getSize(sidebar).width,72);
    await mouse.removePointer();
    await tester.pump(const Duration(milliseconds:200));
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(),isNull);
  });

  testWidgets('desktop sidebar remains mounted on module and detail routes',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(home: OwnerDashboard(
      displayName: 'School Owner',
      summaryLoader: () async => const SchoolSummary(students: 3, classes: 11),
      financePreview: const SizedBox(height: 100),
      moduleBuilder: (index) => Scaffold(
        appBar: AppBar(title: Text('Module $index')),
        body: Builder(builder: (context) => TextButton(
          onPressed: () => Navigator.of(context).push<void>(MaterialPageRoute(
            builder: (_) => const Scaffold(body: Center(child: Text('Detail route'))),
          )),
          child: const Text('Open detail'),
        )),
      ),
    )));
    await tester.pumpAndSettle();
    final sidebar = find.byKey(const Key('persistent_school_sidebar'));
    await tester.tap(find.descendant(of: sidebar, matching: find.text('Students')));
    await tester.pumpAndSettle();
    expect(find.text('Module 0'), findsOneWidget);
    expect(find.byKey(const Key('school_main_toolbar')), findsNothing);
    expect(find.byKey(const Key('desktop_floating_tools_toggle')), findsOneWidget);
    expect(sidebar, findsOneWidget);
    await tester.tap(find.text('Open detail'));
    await tester.pumpAndSettle();
    expect(find.text('Detail route'), findsOneWidget);
    expect(sidebar, findsOneWidget);
    await tester.tap(find.byTooltip('Collapse navigation'));
    await tester.pumpAndSettle();
    expect(find.text('Detail route'), findsOneWidget);
    expect(sidebar, findsOneWidget);
    await tester.tap(find.descendant(of: sidebar, matching: find.byTooltip('Dashboard')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('owner_dashboard_scroll')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop sidebar toggles between expanded and compact navigation',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(home: OwnerDashboard(
      displayName: 'School Owner',
      summaryLoader: () async => const SchoolSummary(students: 3, classes: 11),
      financePreview: const SizedBox(height: 100),
    )));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Collapse navigation'), findsOneWidget);
    await tester.tap(find.byTooltip('Collapse navigation'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Pin expanded navigation'), findsOneWidget);
    await tester.tap(find.byTooltip('Pin expanded navigation'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Collapse navigation'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('school summary uses a skeleton while data is pending', (tester) async {
    final pending = Completer<SchoolSummary>();
    await tester.pumpWidget(MaterialApp(home: OwnerDashboard(
      displayName: 'School Owner',
      summaryLoader: () => pending.future,
      financePreview: const SizedBox(height: 100),
    )));
    await tester.pump();
    expect(find.byType(DashboardSkeleton), findsOneWidget);
    pending.complete(const SchoolSummary(students: 3, classes: 11));
    await tester.pumpAndSettle();
    expect(find.byType(DashboardSkeleton), findsNothing);
    expect(find.text('Student records'), findsOneWidget);
  });

  testWidgets('mobile module hides main toolbar and restores it on return', (tester) async {
    tester.view.physicalSize=const Size(390,760);
    tester.view.devicePixelRatio=1;
    tester.view.padding=const FakeViewPadding(top:28,bottom:20);
    tester.view.viewPadding=const FakeViewPadding(top:28,bottom:20);
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(home:OwnerDashboard(
      displayName:'School Owner',
      summaryLoader:()async=>const SchoolSummary(students:3,classes:11),
      financePreview:const SizedBox(height:100),
      moduleBuilder:(index)=>Scaffold(
        appBar:AppBar(key:const Key('module_toolbar'),title:const Text('Classes & sections')),
        body:Builder(builder:(context)=>TextButton(
          onPressed:()=>Navigator.of(context).push<void>(MaterialPageRoute(
            builder:(_)=>Scaffold(
              appBar:AppBar(key:const Key('detail_toolbar'),title:const Text('Class detail')),
              body:const Text('Detail content'),
            ),
          )),
          child:const Text('Open detail'),
        )),
      ),
    )));
    await tester.pumpAndSettle();
    final main=find.byKey(const Key('school_main_toolbar'));
    expect(main,findsOneWidget);
    expect(find.byKey(const Key('desktop_floating_tools_toggle')),findsNothing);
    await tester.tap(find.byTooltip('Open navigation menu'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of:find.byType(Drawer),matching:find.text('Classes')));
    await tester.pumpAndSettle();
    expect(find.text('Classes & sections'),findsOneWidget);
    expect(main,findsNothing);
    expect(find.byKey(const Key('school_main_toolbar'),skipOffstage:false),findsOneWidget);
    expect(tester.getTopLeft(find.byKey(const Key('module_toolbar'))).dy,28);
    await tester.tap(find.text('Open detail'));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.byKey(const Key('detail_toolbar'))).dy,28);
    expect(main,findsNothing);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.byKey(const Key('module_toolbar'))).dy,28);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(main,findsOneWidget);
    expect(find.byKey(const Key('owner_dashboard_scroll')),findsOneWidget);
    expect(tester.takeException(),isNull);
  });

  testWidgets('school dashboard scrolls past finance metrics to all modules',
      (tester) async {
    tester.view.physicalSize = const Size(390, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(MaterialApp(
      home: OwnerDashboard(
        displayName: 'School Owner',
        role: 'owner',
        summaryLoader: () async => const SchoolSummary(
          students: 3, classes: 11),
        financePreview: const SizedBox(
          height: 340,
          child: Center(child: Text('Finance at a glance')),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    final dashboard = find.byKey(const Key('owner_dashboard_scroll'));
    expect(dashboard, findsOneWidget);
    expect(find.text('School overview'), findsOneWidget);
    expect(find.text('Finance at a glance'), findsOneWidget);
    final scrollable = find.descendant(
      of: dashboard, matching: find.byType(Scrollable)).first;
    final state = tester.state<ScrollableState>(scrollable);
    expect(state.position.pixels, 0);
    await tester.drag(dashboard, const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(state.position.pixels, greaterThan(200));
    expect(find.text('School management'), findsWidgets);

    await tester.drag(dashboard, const Offset(0, -800));
    await tester.pumpAndSettle();
    expect(state.position.pixels, greaterThan(350));
    expect(find.text('Fees & Finance'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
  testWidgets('switch sidebar modules while a nested preview is open', (tester) async {
    tester.view.physicalSize=const Size(1440,900);
    tester.view.devicePixelRatio=1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(home:OwnerDashboard(
      displayName:'Owner',summaryLoader:()async=>const SchoolSummary(students:3,classes:11),
      financePreview:const SizedBox(height:100),
      moduleBuilder:(index)=>Scaffold(body:Builder(builder:(context)=>Column(children:[
        Text('Module '+index.toString()),
        TextButton(onPressed:()=>Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>const _KeyedPreview())),
          child:const Text('Open preview')),
      ]))),
    )));
    await tester.pumpAndSettle();
    final sidebar=find.byKey(const Key('persistent_school_sidebar'));
    Future<void> open(String title)async{
      await tester.tap(find.descendant(of:sidebar,matching:find.text(title)));
      await tester.pumpAndSettle();
    }
    await open('Examinations');
    await tester.tap(find.text('Open preview'));
    await tester.pumpAndSettle();
    expect(find.text('Preview form'),findsOneWidget);
    await open('Fees & Finance');
    expect(find.text('Module 3'),findsOneWidget);
    expect(find.text('Preview form'),findsNothing);
    await open('Examinations');
    expect(find.text('Module 4'),findsOneWidget);
    await tester.tap(find.text('Open preview'));
    await tester.pumpAndSettle();
    expect(find.text('Preview form'),findsOneWidget);
    expect(tester.takeException(),isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(),isNull);
  });

  testWidgets('examination back arrow remains safe after repeated nested preview visits',(tester)async{
    tester.view.physicalSize=const Size(1440,900);
    tester.view.devicePixelRatio=1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(home:OwnerDashboard(
      displayName:'Owner',summaryLoader:()async=>const SchoolSummary(students:3,classes:11),
      financePreview:const SizedBox(height:100),
      moduleBuilder:(index)=>Scaffold(appBar:AppBar(title:Text('Module $index')),body:Builder(builder:(context)=>TextButton(
        onPressed:()=>Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>Scaffold(
          appBar:AppBar(title:const Text('Print preview')),body:const _KeyedPreview()))),
        child:const Text('Open preview'),
      ))),
    )));
    await tester.pumpAndSettle();
    final sidebar=find.byKey(const Key('persistent_school_sidebar'));
    for(var i=0;i<4;i++){
      await tester.tap(find.descendant(of:sidebar,matching:find.text('Examinations')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open preview'));await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Back'));await tester.pumpAndSettle();
      expect(find.text('Module 4'),findsOneWidget);
      await tester.tap(find.byTooltip('Back'));await tester.pumpAndSettle();
      expect(find.byKey(const Key('owner_dashboard_scroll')),findsOneWidget);
      expect(tester.takeException(),isNull);
    }
  });

  testWidgets('backup opens from dashboard settings, not standalone navigation',(tester)async{
    tester.view.physicalSize=const Size(1440,900);
    tester.view.devicePixelRatio=1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(home:OwnerDashboard(
      displayName:'Owner',summaryLoader:()async=>const SchoolSummary(students:3,classes:11),
      financePreview:const SizedBox(height:100),
      moduleBuilder:(index)=>Scaffold(appBar:AppBar(title:Text('Module $index'))),
    )));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Backup & Export'),findsNothing);
    await tester.tap(find.byTooltip('Expand quick actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Appearance and dashboard settings'));
    await tester.pumpAndSettle();
    final backup=find.byKey(const Key('dashboard_backup_settings'));
    await tester.ensureVisible(backup);
    expect(backup,findsOneWidget);
    await tester.tap(backup);
    await tester.pumpAndSettle();
    expect(find.text('Module 12'),findsOneWidget);
    expect(find.byKey(const Key('persistent_school_sidebar')),findsOneWidget);
    expect(tester.takeException(),isNull);
  });
  testWidgets('owner search exposes unique paper creation action and preserves sidebar',(tester)async{
    tester.view.physicalSize=const Size(1440,900);
    tester.view.devicePixelRatio=1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(home:OwnerDashboard(
      displayName:'Owner',summaryLoader:()async=>const SchoolSummary(students:3,classes:11),
      financePreview:const SizedBox(height:100),
      moduleBuilder:(index)=>Scaffold(appBar:AppBar(title:Text('Module $index'))),
    )));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('dashboard_global_search')));
    await tester.pumpAndSettle();
    final targets=tester.widget<GlobalSearchPage>(find.byType(GlobalSearchPage)).targets;
    expect(targets.map((t)=>t.id).toSet().length,targets.length);
    final backup=targets.singleWhere((t)=>t.id=='module.12');
    expect(backup.section,'Settings');
    final paper=targets.singleWhere((t)=>t.id=='action.examPaper');
    expect(paper.kind,'Actions');
    for(final id in ['exams.marks_sheet','exams.exam_attendance','exams.roll_slips']){
      expect(targets.singleWhere((t)=>t.id==id).kind,'Tabs');
    }
    await tester.enterText(find.byType(TextField),'roll number slip');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('exams.roll_slips')),findsOneWidget);
    await tester.enterText(find.byType(TextField),'create exam paper');
    await tester.pumpAndSettle();
    final result=find.byKey(const ValueKey('action.examPaper'));
    expect(result,findsOneWidget);
    await tester.tap(result);await tester.pumpAndSettle();
    expect(find.text('Module 4'),findsOneWidget);
    expect(find.byKey(const Key('persistent_school_sidebar')),findsOneWidget);
    expect(tester.takeException(),isNull);
  });
  testWidgets('principal without exam access cannot search for paper creation',(tester)async{
    tester.view.physicalSize=const Size(1440,900);
    tester.view.devicePixelRatio=1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(home:OwnerDashboard(
      displayName:'Principal',role:'principal',permissions:const {'principal_exams':false},
      summaryLoader:()async=>const SchoolSummary(students:3,classes:11),
      financePreview:const SizedBox(height:100),
      moduleBuilder:(index)=>Scaffold(appBar:AppBar(title:Text('Module $index'))),
    )));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('dashboard_global_search')));
    await tester.pumpAndSettle();
    final targets=tester.widget<GlobalSearchPage>(find.byType(GlobalSearchPage)).targets;
    expect(targets.any((t)=>t.id=='action.examPaper'),isFalse);
    expect(targets.any((t)=>const ['exams.marks_sheet','exams.exam_attendance','exams.roll_slips'].contains(t.id)),isFalse);
    await tester.enterText(find.byType(TextField),'create exam paper');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('action.examPaper')),findsNothing);
    expect(tester.takeException(),isNull);
  });
  testWidgets('module changes defer summary reload until dashboard is visible',(tester)async{
    tester.view.physicalSize=const Size(1440,900);
    tester.view.devicePixelRatio=1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var loads=0;
    await tester.pumpWidget(MaterialApp(home:OwnerDashboard(
      displayName:'Owner',summaryLoader:()async{loads++;return const SchoolSummary(students:3,classes:11);},
      financePreview:const SizedBox(height:100),
      moduleBuilder:(index)=>Scaffold(appBar:AppBar(title:Text('Module $index'))),
    )));
    await tester.pumpAndSettle();
    final sidebar=find.byKey(const Key('persistent_school_sidebar'));
    await tester.tap(find.descendant(of:sidebar,matching:find.text('Students')));
    await tester.pumpAndSettle();
    expect(loads,1);
    await tester.tap(find.descendant(of:sidebar,matching:find.text('Classes')));
    await tester.pumpAndSettle();
    expect(loads,1);
    await tester.tap(find.descendant(of:sidebar,matching:find.byTooltip('Dashboard')));
    await tester.pumpAndSettle();
    expect(loads,2);
    expect(find.byKey(const Key('owner_dashboard_scroll')),findsOneWidget);
    expect(tester.takeException(),isNull);
  });

}

class _KeyedPreview extends StatefulWidget {
  const _KeyedPreview();
  @override State<_KeyedPreview> createState()=>_KeyedPreviewState();
}
class _KeyedPreviewState extends State<_KeyedPreview>{
  final _form=GlobalKey<FormState>();
  @override Widget build(BuildContext context)=>Scaffold(body:Form(key:_form,child:const Text('Preview form')));
}
