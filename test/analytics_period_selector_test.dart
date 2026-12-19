import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/analytics_period.dart';
import 'package:suffah_high_school/screens/analytics_period_selector.dart';

void main() {
  testWidgets('monthly period, year and month fit one row at phone width', (tester) async {
    var value = const AnalyticsPeriod(AnalyticsScope.month, 2026, 12);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Align(
      alignment: Alignment.topLeft, child: SizedBox(width: 326, child: StatefulBuilder(
        builder: (context, setState)=>AnalyticsPeriodSelector(value:value,
          onChanged:(next)=>setState(()=>value=next)),
      )),
    ))));
    final scope = find.byKey(const Key('analytics_scope'));
    final year = find.byKey(const ValueKey('analytics_year_2026'));
    final month = find.byKey(const ValueKey('analytics_month_12'));
    expect(tester.getTopLeft(scope).dy, tester.getTopLeft(year).dy);
    expect(tester.getTopLeft(scope).dy, tester.getTopLeft(month).dy);
    expect(tester.getRect(month).right-tester.getRect(scope).left, lessThanOrEqualTo(326));
    expect(tester.takeException(), isNull);
    await tester.tap(find.descendant(of:scope,matching:find.byType(DropdownButton<AnalyticsScope>)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Yearly').last);
    await tester.pumpAndSettle();
    expect(value.scope, AnalyticsScope.year);
    expect(month, findsNothing);
    expect(year, findsOneWidget);
    await tester.tap(find.descendant(of:scope,matching:find.byType(DropdownButton<AnalyticsScope>)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('All time').last);
    await tester.pumpAndSettle();
    expect(value.scope, AnalyticsScope.all);
    expect(year, findsNothing);
    expect(tester.takeException(),isNull);
  });
  testWidgets('narrow screen retains one scrollable row', (tester) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Align(
      alignment: Alignment.topLeft, child: SizedBox(width:220,child:
        AnalyticsPeriodSelector(value:const AnalyticsPeriod(AnalyticsScope.month,2026,12),
          onChanged:(_){})),
    ))));
    expect(find.byKey(const Key('analytics_period_row')),findsOneWidget);
    await tester.drag(find.byType(SingleChildScrollView),const Offset(-120,0));
    await tester.pumpAndSettle();
    expect(tester.takeException(),isNull);
  });
}
