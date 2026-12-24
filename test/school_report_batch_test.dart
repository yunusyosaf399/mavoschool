import 'dart:async';
import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/analytics_period.dart';
import 'package:suffah_high_school/data/finance_models.dart';
import 'package:suffah_high_school/data/school_report_batch.dart';

void main(){
  const month=AnalyticsPeriod(AnalyticsScope.month,2026,12);
  test('registered report rejects malformed money, month, currency and inconsistent bill balances',(){
    final ledger={'entryId':'r','direction':'debit','currency':'PKR','amountMinor':500,'postedMonth':'2026-12','createdAt':Timestamp.fromDate(DateTime.utc(2026,12,1)),'sourceType':'fee_reversal','category':'tuition'};
    validateTenantLedger('r',ledger,month);
    for(final patch in [{'amountMinor':0},{'amountMinor':1.5},{'currency':'USD'},{'direction':'unknown'},{'postedMonth':'2026-11'}]){expect(()=>validateTenantLedger('r',{...ledger,...patch},month),throwsStateError);}
    final bill={'billId':'b','currency':'PKR','category':'tuition','amountMinor':1000,'paidMinor':400,'month':'2026-12','status':'partial'};
    validateTenantBill('b',bill,'finance_fee_bills',month);
    for(final patch in [{'paidMinor':1100},{'status':'paid'},{'category':'salary'}]){expect(()=>validateTenantBill('b',{...bill,...patch},'finance_fee_bills',month),throwsStateError);}
    validateTenantBill('b',{...bill,'amountMinor':0,'paidMinor':0,'status':'paid'},'finance_fee_bills',month);
  });
  test('finance summaries preserve integer amounts, individual outstanding and category totals',(){
    final summary=FinanceReportSummary.calculate(month,[
      const FinanceEntry(id:'credit',direction:'credit',category:'tuition',amountMinor:12000,postedMonth:'2026-12',sourceId:'1',sourceType:'fee',displayName:'Fixture',createdBy:'test'),
      const FinanceEntry(id:'salary',direction:'debit',category:'salary',amountMinor:4000,postedMonth:'2026-12',sourceId:'2',sourceType:'salary',displayName:'Fixture',createdBy:'test'),
      const FinanceEntry(id:'expense',direction:'debit',category:'Utilities',amountMinor:1000,postedMonth:'2026-12',sourceId:'3',sourceType:'expense',displayName:'Fixture',createdBy:'test'),
    ],[
      const FinanceBill(id:'a',amountMinor:10000,paidMinor:6000,month:'2026-12',category:'tuition',title:'Fee'),
      const FinanceBill(id:'b',amountMinor:2000,paidMinor:2500,month:'2026-12',category:'transport',title:'Legacy'),
      const FinanceBill(id:'c',amountMinor:1500,paidMinor:0,month:'2026-12',category:'one_time',subcategory:'Custom fee',title:'Fee'),
    ],[
      const FinanceBill(id:'s',amountMinor:10000,paidMinor:4000,month:'2026-12',category:'salary',title:'Salary'),
    ],[]);
    expect(summary.overview.creditsMinor,12000);
    expect(summary.overview.debitsMinor,5000);
    expect(summary.overview.unpaidFeesMinor,5500);
    expect(summary.overview.unpaidSalariesMinor,6000);
    expect(summary.nonSalaryCashDebits,1000);
    expect(summary.feesByMonth['2026-12']!.outstanding,5500);
    expect(summary.feesByCategory['tuition']!.paid,6000);
    expect(summary.otherFeeTypes['Custom fee'],1500);
    final encoded=jsonEncode(summary.toAggregate());
    expect(encoded, isNot(contains('Fixture')));
    expect(encoded, isNot(contains('createdBy')));
    final restored=FinanceReportSummary.fromAggregate(Map<String,dynamic>.from(jsonDecode(encoded) as Map));
    expect(restored.localCache,isTrue);
    expect(restored.overview.creditsMinor,12000);
    expect(restored.overview.debitsMinor,5000);
    expect(restored.overview.unpaidFeesMinor,5500);
    expect(restored.overview.recentEntries,isEmpty);
    expect(restored.feesByMonth['2026-12']!.outstanding,5500);
  });
  test('attendance trend weights recorded marks and excludes unmarked or missing records',(){
    final report=AttendanceReportAccumulator(month);
    report.addRegister('2026-12-01',['present','late','absent','leave','unmarked']);
    report.addRegister('2026-12-01',['present','present','unmarked']);
    report.addRegister('2026-12-02',['unmarked']);
    final result=report.finish();
    expect(result.registerCount,3);
    expect(result.counts['unmarked'],3);
    expect(result.counts['present'],3);
    expect(result.trend['2026-12-01'],closeTo(4*100/6,0.001));
    expect(result.trend['2026-12-02'],isNull);
    final restored=AttendanceReportSummary.fromAggregate(Map<String,dynamic>.from(jsonDecode(jsonEncode(result.toAggregate())) as Map));
    expect(restored.localCache,isTrue);
    expect(restored.counts,result.counts);
    expect(restored.trend,result.trend);
  });
  test('simultaneous report consumers share one request; expiry and invalidation reload',()async{
    var clock=DateTime(2026,12,6),calls=0;
    final memo=ReportMemo<int>(clock:()=>clock);
    final pending=Completer<int>();
    Future<int> fetch(){calls++;return pending.future;}
    final first=memo.load(month,fetch),second=memo.load(month,fetch);
    expect(identical(first,second),isTrue);
    expect(calls,1);
    pending.complete(7);
    expect(await first,7);
    expect(await second,7);
    expect(await memo.load(month,()async{calls++;return 8;}),7);
    expect(calls,1);
    clock=clock.add(const Duration(minutes:5));
    expect(await memo.load(month,()async{calls++;return 8;}),8);
    memo.clear();
    expect(await memo.load(month,()async{calls++;return 9;}),9);
    expect(calls,3);
  });
  test('failed request is not cached and stale completion cannot overwrite a newer request',()async{
    final memo=ReportMemo<int>();
    await expectLater(memo.load(month,()async{throw StateError('Server denied');}),throwsStateError);
    expect(await memo.load(month,()async=>1),1);
    memo.clear();
    final pending=Completer<int>();
    final old=memo.load(month,()=>pending.future);
    memo.clear();
    expect(await memo.load(month,()async=>2),2);
    pending.complete(3);
    expect(await old,3);
    expect(await memo.load(month,()async=>4),2);
  });
}
