import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/analytics_period.dart';
import 'package:suffah_high_school/data/finance_history_query.dart';
import 'package:suffah_high_school/data/school_download_history.dart';
import 'package:suffah_high_school/screens/role_portal_pages.dart';

void main(){
  final now=DateTime(2026,12,5);
  test('billing period includes overlapping months and does not imply all-time completeness',(){
    final history=SchoolDownloadHistory(period:SchoolHistoryPeriod.custom,
      start:DateTime(2026,11,29),end:DateTime(2026,12,5));
    final range=financeHistoryMonths(history,now);
    expect(range,(from:'2026-11',to:'2026-12'));
    expect(financeMonthsCover(range,(from:'2026-12',to:'2026-12')),isTrue);
    expect(financeMonthsCover(range,null),isFalse);
    expect(financeMonthsCover(null,range),isTrue);
    expect(financeMonthInRange('2026-10',range),isFalse);
  });
  test('old outstanding or partial bills survive every history period',(){
    const period=SchoolDownloadHistory(period:SchoolHistoryPeriod.days7);
    for(final key in ['Fee bills','Fee bills · S1','Salary bills','My salary bills']){
      expect(schoolHistoryIncludes(key,{'month':'2023-01','amountMinor':100,'paidMinor':25,'status':'partial'},period,now),isTrue);
      expect(schoolHistoryIncludes(key,{'amountMinor':100,'paidMinor':0,'status':'unpaid'},period,now),isTrue);
      expect(schoolHistoryIncludes(key,{'month':'2023-01','amountMinor':100,'paidMinor':100,'status':'paid'},period,now),isFalse);
      expect(schoolHistoryIncludes(key,{'month':'2026-11','amountMinor':100,'paidMinor':100,'status':'paid'},period,now),isTrue);
    }
  });
  test('disjoint query merge avoids duplicating a newly settled bill',(){
    final outstanding=<Map<String,dynamic>>[
      {'id':'old','paidMinor':25},{'id':'settled','paidMinor':30}];
    final paid=<Map<String,dynamic>>[
      {'id':'settled','paidMinor':100},{'id':'recent','paidMinor':100}];
    final merged=mergeFinanceHistory<Map<String,dynamic>>(outstanding,paid,(d)=>d['id'] as String,(d)=>d);
    expect(merged.length,3);
    expect(merged.singleWhere((d)=>d['id']=='settled')['paidMinor'],100);
    final reversed=mergeFinanceHistory<Map<String,dynamic>>(paid,outstanding,(d)=>d['id'] as String,(d)=>d);
    expect(reversed.singleWhere((d)=>d['id']=='settled')['paidMinor'],100);
  });
  test('compatibility path is only for missing index, never permission denial',(){
    expect(financeMissingIndex(FirebaseException(plugin:'cloud_firestore',code:'failed-precondition',message:'The query requires an index.')),isTrue);
    expect(financeMissingIndex(FirebaseException(plugin:'cloud_firestore',code:'permission-denied',message:'Index access denied')),isFalse);
    expect(financeMissingIndex(FirebaseException(plugin:'cloud_firestore',code:'failed-precondition',message:'Other condition')),isFalse);
    const months=(from:'2026-12',to:'2026-12');
    expect(financeBranchIncludes({'month':'2023-01','amountMinor':100,'paidMinor':20},paid:false,months:months),isTrue);
    expect(financeBranchIncludes({'month':'2023-01','status':'paid','amountMinor':100,'paidMinor':100},paid:true,months:months),isFalse);
    expect(financeBranchIncludes({'month':'2026-12','status':'paid','amountMinor':100,'paidMinor':100},paid:true,months:months),isTrue);
  });
  test('parent dashboard shows selected-period charges and all-period outstanding balances',(){
    final rows=<Map<String,dynamic>>[
      {'month':'2023-01','amountMinor':100,'paidMinor':25},
      {'month':'2026-12','amountMinor':200,'paidMinor':100},
      {'month':'2026-12','amountMinor':80,'paidMinor':80},
    ];
    expect(parentOverviewMetrics('fees',rows,const AnalyticsPeriod(AnalyticsScope.month,2026,12)),
      {'billed':280,'paid':180,'due':175});
  });
}
