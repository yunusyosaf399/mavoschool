import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/finance_models.dart';
import 'package:suffah_high_school/data/finance_repository.dart';
import 'package:suffah_high_school/screens/owner_dashboard.dart';
import 'package:suffah_high_school/screens/finance_analytics_tab.dart';
import 'package:suffah_high_school/data/school_repository.dart';

class _Repository extends FinanceRepository {
  int calls = 0;
  int settingsCalls = 0;
  Completer<FinanceOverview>? pending;
  @override
  Future<FinanceOverview> loadOverview({DateTime? at}) {
    calls++;
    return (pending = Completer<FinanceOverview>()).future;
  }
  @override
  Future<Map<String, dynamic>?> loadDashboardPreferences() async {
    settingsCalls++;
    return null;
  }
}

FinanceOverview overview(int credit) => FinanceOverview(
  months: [FinanceMonthSummary(month: financeMonth(DateTime.now()), creditsMinor: credit)],
  unpaidFeesMinor: 50000, unpaidSalariesMinor: 0,
  unpaidExpensesMinor: 0, recentEntries: const [],
);

void main() {
  testWidgets('compact finance carousel removes wrapper and retains equal colored cards', (tester) async {
    final repo=_Repository();
    tester.view.physicalSize=const Size(1200,700);
    tester.view.devicePixelRatio=1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:FinanceDashboardPreview(
      repository:repo,carousel:true,autoplay:false,
    ))));
    await tester.pump();
    repo.pending!.complete(overview(123400));
    await tester.pumpAndSettle();
    expect(find.text('Finance at a glance'),findsNothing);
    expect(find.byType(Card),findsNothing);
    final credit=find.byKey(const ValueKey('credit'));
    final debit=find.byKey(const ValueKey('debit'));
    final net=find.byKey(const ValueKey('net'));
    expect(tester.getSize(credit),tester.getSize(debit));
    expect(tester.getSize(net).height,88);
    final decoration=tester.widget<Container>(credit).decoration! as BoxDecoration;
    expect(decoration.border,isNotNull);
    await tester.tap(find.byTooltip('Next finance cards'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('fees')),findsOneWidget);
    expect(repo.calls,1);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(),isNull);
  });

  testWidgets('finance preview keeps data and settings across scrolling and refresh',
      (tester) async {
    final repo = _Repository();
    tester.view.physicalSize = const Size(390, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: nav,
      home: OwnerDashboard(
        displayName: 'School Owner',
        summaryLoader: () async => const SchoolSummary(students: 3, classes: 11),
        financeRepository: repo,
      ),
    ));
    await tester.pump();
    expect(repo.calls, 1);
    repo.pending!.complete(overview(123400));
    await tester.pumpAndSettle();
    expect(find.text('Rs 1,234.00'), findsWidgets);
    final dashboard = find.byKey(const Key('owner_dashboard_scroll'));
    final scrollable = find.descendant(of: dashboard, matching: find.byType(Scrollable)).first;
    final position = tester.state<ScrollableState>(scrollable).position;
    position.jumpTo(position.maxScrollExtent);
    await tester.pumpAndSettle();
    final savedOffset = position.pixels;
    // Reproduce opening another page from a scrolled dashboard and popping it.
    unawaited(nav.currentState!.push<void>(MaterialPageRoute(builder: (_) =>
      const Scaffold(body: Center(child: Text('Other screen'))))));
    await tester.pumpAndSettle();
    nav.currentState!.pop();
    await tester.pumpAndSettle();
    expect(position.pixels, closeTo(savedOffset, 1));
    expect(tester.takeException(), isNull);
    position.jumpTo(0);
    await tester.pumpAndSettle();
    expect(repo.calls, 1);
    expect(repo.settingsCalls, 1);
    expect(find.text('Rs 1,234.00'), findsWidgets);
    expect(find.byTooltip('Refresh school overview'),findsNothing);
    expect(find.byTooltip('Refresh financial data'),findsNothing);
    expect(find.byTooltip('Refresh dashboard analytics'),findsNothing);
    expect(find.byKey(const Key('dashboard_cashbook')),findsOneWidget);
    // The fallback preview used by this injected repository keeps its
    // original five-minute refresh interval without a manual reload button.
    await tester.pump(const Duration(minutes:5));
    await tester.pump();
    expect(repo.calls,2);
    expect(find.text('Rs 1,234.00'),findsWidgets);
    repo.pending!.complete(overview(234500));
    await tester.pumpAndSettle();
    expect(find.text('Rs 2,345.00'),findsWidgets);
    await tester.pump(const Duration(minutes:5));
    await tester.pump();
    expect(repo.calls,3);
    repo.pending!.completeError(StateError('Offline'));
    await tester.pumpAndSettle();
    expect(find.text('Rs 2,345.00'),findsWidgets);
    expect(find.text('Sync failed · showing last saved totals'),findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });
}
