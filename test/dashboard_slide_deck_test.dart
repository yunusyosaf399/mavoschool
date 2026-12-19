import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/screens/dashboard_slide_deck.dart';

void main(){
  testWidgets('dashboard rotates left, retains mounted pages, and pauses', (tester) async{
    var autoplay=true;
    late StateSetter update;
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:StatefulBuilder(builder:(context,setState){
      update=setState;
      return DashboardSlideDeck(height:120,autoplay:autoplay,interval:const Duration(seconds:6),label:'finance cards',
        pages:const [Center(child:Text('Credit')),Center(child:Text('Unpaid salaries'))]);
    }))));
    await tester.pump();
    final first=find.text('Credit');
    final next=find.text('Unpaid salaries');
    expect(first,findsOneWidget);
    expect(next,findsNothing);
    final element=tester.element(first);
    final original=tester.getCenter(first);
    await tester.pump(const Duration(seconds:6));
    await tester.pump(const Duration(milliseconds:500));
    expect(tester.getCenter(first).dx,lessThan(original.dx));
    await tester.pump(const Duration(milliseconds:700));
    expect(next,findsOneWidget);
    expect(first,findsNothing);
    expect(tester.element(find.text('Credit',skipOffstage:false)),same(element));
    update((){autoplay=false;});
    await tester.pump();
    await tester.pump(const Duration(seconds:12));
    expect(next,findsOneWidget);
    await tester.tap(find.byTooltip('Next finance cards'));
    await tester.pumpAndSettle();
    expect(first,findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(),isNull);
  });

  testWidgets('graph groups of two and three use identical card dimensions', (tester) async{
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:DashboardSlideDeck(
      height:340,autoplay:false,interval:const Duration(seconds:10),label:'graph group',
      pages:const [
        DashboardGraphPage(columns:3,cardHeight:340,cards:[Text('Fees'),Text('Canteen'),Text('Stationery')]),
        DashboardGraphPage(columns:3,cardHeight:340,cards:[Text('Attendance'),Text('Examinations')]),
      ],
    ))));
    final first=tester.getSize(find.byType(Card).first);
    expect(find.byType(Card),findsNWidgets(3));
    expect(first.height,340);
    await tester.tap(find.byTooltip('Next graph group'));
    await tester.pumpAndSettle();
    expect(find.byType(Card),findsNWidgets(2));
    for(final card in find.byType(Card).evaluate()){
      expect(tester.getSize(find.byWidget(card.widget)),first);
    }
    expect(tester.takeException(),isNull);
  });
}
