import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/analytics_period.dart';
import 'package:suffah_high_school/data/tenant_finance_member.dart';

void main(){
  final documentData=<String,dynamic>{
    'row':{'id':'ADJ-1','studentId':'ST-2026-0001','amountMinor':100},
    'branding':{'name':'Registered School A','phone':'123'},
    'logoVersion':'00000000-0000-4000-8000-000000000001',
  };
  TenantConcessionDocument parse(Map<String,dynamic> data)=>TenantConcessionDocument.fromData(data,studentId:'ST-2026-0001',noticeId:'ADJ-1');
  test('concession document has registered identity and verifies current version',(){
    final document=parse(documentData);
    expect(document.branding.name,'Registered School A');
    expect(document.branding.phones,'123');
    expect(document.matches(parse(documentData)),isTrue);
    expect(document.matches(parse({...documentData,'logoVersion':''})),isFalse);
    expect(document.matches(parse({...documentData,'branding':{'name':'Another school'}})),isFalse);
    expect(document.matches(parse({...documentData,'row':{'id':'ADJ-1','studentId':'ST-2026-0001','amountMinor':200}})),isFalse);
  });
  test('concession document rejects wrong notice, missing branding or arbitrary logo path',(){
    expect(()=>parse({...documentData,'row':{'id':'ADJ-2','studentId':'ST-2026-0001'}}),throwsStateError);
    expect(()=>parse({...documentData,'branding':<String,dynamic>{}}),throwsStateError);
    expect(()=>parse({...documentData,'logoVersion':'schools/b/secret'}),throwsStateError);
    expect(()=>parse({...documentData,'logoVersion':'00000000-0000-4000-8000-000000000001extra'}),throwsStateError);
    expect(parse({...documentData,'logoVersion':''}).logoVersion,isEmpty);
  });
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
