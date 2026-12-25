import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/analytics_period.dart';
import 'package:suffah_high_school/data/tenant_finance_member.dart';

void main(){
  final rows=<Map<String,dynamic>>[
    {'id':'old-paid','month':'2025-03','status':'paid'},
    {'id':'old-unpaid','month':'2025-03','status':'unpaid'},
    {'id':'old-partial','month':'2025-04','status':'partial'},
    {'id':'current','month':'2026-12','status':'paid','receipts':[{'id':'receipt','amountMinor':500}]},
    {'id':'earlier','month':'2026-01','status':'paid'},
  ];
  test('selected month retains older outstanding salaries and receipt details',(){
    final actual=tenantSalaryRowsForPeriod(rows,const AnalyticsPeriod(AnalyticsScope.month,2026,12));
    expect(actual.map((r)=>r['id']),['old-unpaid','old-partial','current']);
    expect(actual.last['receipts'],rows[3]['receipts']);
    expect(rows.length,5);
  });
  test('selected year keeps outstanding bills from previous years',(){
    expect(tenantSalaryRowsForPeriod(rows,const AnalyticsPeriod(AnalyticsScope.year,2026,12)).map((r)=>r['id']),
      ['old-unpaid','old-partial','current','earlier']);
  });
  test('all history retains every verified bill',(){
    expect(tenantSalaryRowsForPeriod(rows,const AnalyticsPeriod(AnalyticsScope.all,2026,12)),rows);
  });
}
