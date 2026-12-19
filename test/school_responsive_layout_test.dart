import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/screens/school_responsive_layout.dart';

void main(){
  testWidgets('responsive fields stack on small modules and retain typed input when widened',(tester)async{
    tester.view.physicalSize=const Size(320,680);
    tester.view.devicePixelRatio=1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const first=Key('first_field'),second=Key('second_field');
    await tester.pumpWidget(const MaterialApp(home:Scaffold(body:Padding(
      padding:EdgeInsets.all(16),child:SchoolResponsivePair(
        first:TextField(key:first,decoration:InputDecoration(labelText:'Student')),
        second:TextField(key:second,decoration:InputDecoration(labelText:'Date')),
      )))));
    expect(tester.getTopLeft(find.byKey(second)).dy,greaterThan(tester.getTopLeft(find.byKey(first)).dy));
    await tester.enterText(find.byKey(first),'Retained search');
    await tester.pump();
    tester.view.physicalSize=const Size(1000,700);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.byKey(second)).dx,greaterThan(tester.getTopLeft(find.byKey(first)).dx));
    expect(find.text('Retained search'),findsOneWidget);
    expect(tester.takeException(),isNull);
  });
  testWidgets('larger accessible text also causes controls to stack',(tester)async{
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:MediaQuery(
      data:const MediaQueryData(textScaler:TextScaler.linear(1.6)),
      child:const SizedBox(width:550,child:SchoolResponsivePair(
        first:Text('First field'),second:Text('Second field'),
      )),
    ))));
    expect(tester.getTopLeft(find.text('Second field')).dy,greaterThan(tester.getTopLeft(find.text('First field')).dy));
    expect(tester.takeException(),isNull);
  });
  testWidgets('wide tables have their own horizontal controller',(tester)async{
    tester.view.physicalSize=const Size(320,600);
    tester.view.devicePixelRatio=1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const MaterialApp(home:Scaffold(body:SchoolHorizontalTable(
      child:SizedBox(width:900,height:90,child:Text('Wide report')),
    ))));
    await tester.pumpAndSettle();
    final scroll=tester.widget<SingleChildScrollView>(find.byType(SingleChildScrollView));
    expect(scroll.scrollDirection,Axis.horizontal);
    expect(scroll.controller!.position.maxScrollExtent,greaterThan(0));
    expect(find.byType(Scrollbar),findsOneWidget);
    scroll.controller!.jumpTo(200);
    await tester.pump();
    expect(scroll.controller!.offset,200);
    expect(tester.takeException(),isNull);
  });
}
