import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/finance_models.dart';
import 'package:suffah_high_school/data/finance_repository.dart';
import 'package:suffah_high_school/data/finance_scheduler_models.dart';
import 'package:suffah_high_school/data/history_cursor.dart';
import 'package:suffah_high_school/screens/finance_expenses_tab.dart';
class _Repo extends FinanceRepository{
  final calls=<String>[];
  int plans=0,paid=2000;
  String? created;
  @override FinanceOutstandingPager expenseRegisterPager({required bool direct,String? month,required String status}){
    calls.add('$direct/$month/$status');
    final m=financeMonth(DateTime.now());
    final records=direct?[
      FinanceBill(id:'legacy',amountMinor:12000,paidMinor:12000,month:m,category:'expense',title:'Direct WiFi',expenseKind:'direct')
    ]:[
      FinanceBill(id:'rent',amountMinor:10000,paidMinor:paid,month:m,category:'expense',title:'Building Rent'),
      FinanceBill(id:'one',amountMinor:5000,paidMinor:0,month:m,category:'expense',title:'Printer repair',expenseKind:'one_time'),
      if(created!=null)FinanceBill(id:'new',amountMinor:8000,paidMinor:0,month:m,category:'expense',title:created!,expenseKind:'one_time'),
      FinanceBill(id:'old',amountMinor:1000,paidMinor:1000,month:'2025-01',category:'expense',title:'Old expense')
    ];
    return FinanceOutstandingPager(checkAccount:(){},fetch:(_)async=>HistoryPage(rows:{
      for(final b in records)if((month==null||month==b.month)&&(status=='all'||(status=='paid'?b.isPaid:!b.isPaid)))b.id:b
    },cursor:null,hasMore:false));
  }
  @override Future<List<FinanceAutomationPlan>> loadExpensePlans()async{
    plans++;return const [FinanceAutomationPlan(id:'plan',name:'Rent setup',amountMinor:10000,scheduleDay:7,active:true,automaticEnabled:true,cloudflareConfigured:true)];
  }
  @override Future<String> createOneTimeExpense({required String name,required String category,required String subcategory,required String description,required int amountMinor})async{created=name;return 'new';}
  @override Future<String> payRecurringExpense({required String billId,required int amountMinor,required String method,String reference='',String notes=''})async{
    expect(billId,'rent');paid+=amountMinor;return 'receipt';
  }
}
void main(){
 testWidgets('register shows direct, monthly and one-time records; filters and setup remain in tab',(tester)async{
  tester.view.physicalSize=const Size(420,1000);tester.view.devicePixelRatio=1;
  addTearDown(tester.view.resetPhysicalSize);addTearDown(tester.view.resetDevicePixelRatio);
  final repo=_Repo();
  await tester.pumpWidget(MaterialApp(home:Scaffold(appBar:AppBar(title:const Text('Fees & Finance')),body:FinanceExpensesTab(repository:repo))));
  await tester.pumpAndSettle();
  expect(find.text('Building Rent'),findsOneWidget);
  expect(find.text('Printer repair'),findsOneWidget);
  expect(find.text('Direct WiFi'),findsOneWidget);
  expect(find.text('Partial'),findsOneWidget);
  expect(find.text('Old expense'),findsNothing);
  expect(repo.plans,0);
  await tester.tap(find.byKey(const Key('expense_status')));await tester.pumpAndSettle();
  await tester.tap(find.text('Outstanding').last);await tester.pumpAndSettle();
  expect(find.text('Direct WiFi'),findsNothing);
  expect(repo.calls.last,endsWith('/outstanding'));
  await tester.tap(find.byTooltip('Filter month'));await tester.pumpAndSettle();
  await tester.tap(find.text('All months'));await tester.pumpAndSettle();
  expect(repo.calls.last,'false/null/outstanding');
  await tester.tap(find.byKey(const Key('expense_status')));await tester.pumpAndSettle();
  await tester.tap(find.text('Paid').last);await tester.pumpAndSettle();
  expect(find.text('Old expense'),findsOneWidget);
  expect(find.text('Direct WiFi'),findsOneWidget);
  expect(find.text('Printer repair'),findsNothing);
  await tester.tap(find.byKey(const Key('expense_add')));await tester.pumpAndSettle();
  expect(find.text('Fees & Finance'),findsOneWidget);
  expect(find.text('Expense setup'),findsOneWidget);
  expect(find.byType(AlertDialog),findsNothing);
  await tester.tap(find.text('Monthly'));await tester.pumpAndSettle();
  expect(find.text('Rent setup'),findsOneWidget);
  expect(repo.plans,1);
  await tester.tap(find.text('One-time'));await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const Key('expense_plan_name')),'New repair');
  await tester.enterText(find.widgetWithText(TextFormField,'Expense amount'),'80');
  await tester.ensureVisible(find.byKey(const Key('finance_submit_expense')));
  await tester.tap(find.byKey(const Key('finance_submit_expense')));await tester.pumpAndSettle();
  expect(repo.created,'New repair');
  expect(find.text('New repair'),findsOneWidget);
  expect(find.text('Expense setup'),findsNothing);
  expect(tester.takeException(),isNull);
 });
 testWidgets('debit payment refreshes balance and changes partial to paid',(tester)async{
  tester.view.physicalSize=const Size(420,1000);tester.view.devicePixelRatio=1;
  addTearDown(tester.view.resetPhysicalSize);addTearDown(tester.view.resetDevicePixelRatio);
  final repo=_Repo();
  await tester.pumpWidget(MaterialApp(home:Scaffold(body:FinanceExpensesTab(repository:repo))));
  await tester.pumpAndSettle();
  final card=find.ancestor(of:find.text('Building Rent'),matching:find.byType(Card));
  await tester.tap(find.descendant(of:card,matching:find.text('Pay (Debit)')));await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const Key('finance_payment_amount')),'30');
  await tester.tap(find.byKey(const Key('finance_confirm_payment')));await tester.pumpAndSettle();
  expect(repo.paid,5000);
  expect(find.descendant(of:card,matching:find.text('Partial')),findsOneWidget);
  await tester.tap(find.descendant(of:card,matching:find.text('Pay (Debit)')));await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('finance_confirm_payment')));await tester.pumpAndSettle();
  expect(repo.paid,10000);
  expect(find.descendant(of:card,matching:find.text('Paid')),findsOneWidget);
  expect(find.descendant(of:card,matching:find.text('Pay (Debit)')),findsNothing);
  expect(tester.takeException(),isNull);
 });
}
