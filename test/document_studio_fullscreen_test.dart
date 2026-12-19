import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/screens/document_studio_page.dart';
import 'package:suffah_high_school/data/document_studio_render.dart';

void main(){
  testWidgets('full screen uses the same unsaved document and undo history',(tester)async{
    await tester.pumpWidget(MaterialApp(home:Scaffold(
      appBar:AppBar(title:const Text('Documents Center')),
      body:const DocumentStudioPage(role:'owner'),
      floatingActionButton:const FloatingActionButton(onPressed:null,child:Icon(Icons.chat)),
    )));
    StudioCanvasPainter painter()=>tester.widgetList<CustomPaint>(find.byType(CustomPaint))
      .map((w)=>w.painter).whereType<StudioCanvasPainter>().single;
    await tester.tap(find.text('Text'));
    await tester.pumpAndSettle();
    final doc=painter().doc;
    expect(doc.pages.first.elements.length,1);
    await tester.tap(find.byTooltip('Open full screen'));
    await tester.pumpAndSettle();
    expect(find.text('Documents Center'),findsNothing);
    expect(find.byType(FloatingActionButton),findsNothing);
    expect(identical(painter().doc,doc),isTrue);
    await tester.tap(find.byTooltip('Add page'));
    await tester.pumpAndSettle();
    expect(find.text('2 / 2'),findsOneWidget);
    expect(doc.pages.length,2);
    await tester.tap(find.byTooltip('Exit full screen'));
    await tester.pumpAndSettle();
    expect(find.text('Documents Center'),findsOneWidget);
    expect(identical(painter().doc,doc),isTrue);
    expect(find.text('2 / 2'),findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(painter().doc.pages.length,1);
    await tester.tap(find.byTooltip('Open full screen'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byTooltip('Open full screen'),findsOneWidget);
    expect(painter().doc.pages.first.elements.length,1);
    expect(tester.takeException(),isNull);
  });
}
