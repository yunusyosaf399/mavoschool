import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/school_downloads.dart';
import 'package:suffah_high_school/screens/school_cached_module.dart';

DownloadedSchoolCategory category(List<Map<String,dynamic>> rows,{bool truncated=false})=>
  DownloadedSchoolCategory(rows:rows,savedAt:DateTime(2026,12,5,10),truncated:truncated);

void main(){
  testWidgets('student local register searches and filters without edit actions',(tester)async{
    final records=category([
      {'id':'S1','fullName':'Example One','classId':'C1','rollNo':'10'},
      {'id':'S2','fullName':'Example Two','classId':'C2','rollNo':'20'},
    ]);
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:CachedSchoolRecordsView(
      categories:{'Students':records},initialCategory:'Students'))));
    expect(find.text('Downloaded records · Read only'),findsOneWidget);
    expect(find.text('Example One'),findsOneWidget);
    expect(find.text('Example Two'),findsOneWidget);
    expect(find.byType(PopupMenuButton),findsNothing);
    expect(find.byType(FilledButton),findsNothing);
    await tester.enterText(find.byKey(const Key('module_cached_search')),'20');
    await tester.pump();
    expect(find.text('Example One'),findsNothing);
    expect(find.text('Example Two'),findsOneWidget);
    await tester.enterText(find.byKey(const Key('module_cached_search')),'');
    await tester.pump();
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('C1').last);
    await tester.pumpAndSettle();
    expect(find.text('Example One'),findsOneWidget);
    expect(find.text('Example Two'),findsNothing);
  });
  testWidgets('finance copies show paid and billed values with no payment action',(tester)async{
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:CachedSchoolRecordsView(
      categories:{'Fee bills':category([
        {'id':'F1','studentName':'Example pupil','month':'2026-12','amountMinor':500000,'paidMinor':200000},
      ],truncated:true)}))));
    expect(find.text('Example pupil'),findsOneWidget);
    expect(find.textContaining('Rs 5,000.00'),findsOneWidget);
    expect(find.textContaining('Rs 2,000.00'),findsOneWidget);
    expect(find.text('Limited download; this is not the full register.'),findsOneWidget);
    expect(find.byType(FilledButton),findsNothing);
    expect(find.text('Quick Pay'),findsNothing);
  });
  testWidgets('revoked or expired category does not retain prior rows',(tester)async{
    Widget page(Map<String,DownloadedSchoolCategory> data)=>MaterialApp(home:Scaffold(body:
      CachedSchoolRecordsView(categories:data,initialCategory:'Staff')));
    await tester.pumpWidget(page({'Staff':category([{'id':'T1','fullName':'Example teacher'}])}));
    expect(find.text('Example teacher'),findsOneWidget);
    await tester.pumpWidget(page({}));
    expect(find.text('Example teacher'),findsNothing);
    expect(find.text('Connect to restore verified records.'),findsOneWidget);
  });
}
