import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:suffah_high_school/screens/school_keyboard_shortcuts.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/screens/global_search_page.dart';

void main() {
  testWidgets('Global search entry is visible, active and responds to taps', (tester) async {
    var opened = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GlobalSearchEntry(
            onTap: () => opened = true,
          ),
        ),
      ),
    );
    expect(find.text('Global search'), findsOneWidget);
    expect(find.textContaining('Students, reports'), findsOneWidget);
    expect(find.text('Soon'), findsNothing);
    await tester.tap(find.text('Global search'));
    await tester.pumpAndSettle();
    expect(opened, isTrue);
  });

  test('shortcut normalization and reserved editing keys',(){
    expect(normalizeSchoolShortcut('Ctrl + F + 1'),'CTRL+F+1');
    expect(normalizeSchoolShortcut('shift+ctrl+s'),'CTRL+SHIFT+S');
    expect(normalizeSchoolShortcut('Ctrl+C'),isNull);
    expect(normalizeSchoolShortcut('Alt+F4'),isNull);
    expect(normalizeSchoolShortcut('S'),isNull);
  });
  testWidgets('search finds aliases and supports arrow keys and enter',(tester)async{
    String? opened;
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:Builder(builder:(context)=>TextButton(
      onPressed:()=>Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>GlobalSearchPage(targets:[
        SchoolNavigationTarget('finance.0','Fee Setup','Fees & Finance','Tabs',()=>opened='setup',keywords:'tuition'),
        SchoolNavigationTarget('finance.3','Collections','Fees & Finance','Tabs',()=>opened='collections',keywords:'fee receipts'),
        SchoolNavigationTarget('staff','Staff','Staff','Screens',()=>opened='staff'),
      ]))),child:const Text('Open search'),
    )))));
    await tester.tap(find.text('Open search'));await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField),'fee');await tester.pumpAndSettle();
    expect(find.text('Fee Setup'),findsOneWidget);
    expect(find.text('Collections'),findsOneWidget);
    expect(find.text('Staff'),findsNothing);
    final first=tester.widget<ListTile>(find.byKey(const ValueKey('finance.0')));
    expect(first.selected,isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);await tester.pump();
    expect(tester.widget<ListTile>(find.byKey(const ValueKey('finance.3'))).selected,isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);await tester.pumpAndSettle();
    expect(opened,'collections');
    expect(tester.takeException(),isNull);
  });
}
