import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/finance_models.dart';
import 'package:suffah_high_school/data/quick_pay_models.dart';

FinanceBill bill(String id,String month,String category,int rupees,{int paid=0})=>FinanceBill(id:id,amountMinor:rupees*100,paidMinor:paid*100,month:month,category:category,title:category);
void main(){
  final bills=[bill('t11','2026-11','tuition',1300),bill('v11','2026-11','transport',1400),
    bill('t12','2026-12','tuition',2000),bill('v12','2026-12','transport',1500),
    bill('t01','2027-01','tuition',2000),bill('v01','2027-01','transport',1500),
    bill('t02','2027-02','tuition',2000),bill('v02','2027-02','transport',1500),
    bill('certificate','2026-10','one_time',400)];
  test('10000 clears oldest paired months then splits remaining 300',(){
    expect(allocateQuickPay(bills,1000000),{'t11':130000,'v11':140000,'t12':200000,'v12':150000,'t01':200000,'v01':150000,'t02':15000,'v02':15000});
  });
  test('one-time fees are last even if older; fully paid bills skipped',(){
    final all=allocateQuickPay([...bills,bill('paid','2026-01','tuition',500,paid:500)],1360000);
    expect(all.values.fold<int>(0,(a,b)=>a+b),1360000);
    expect(all.keys.last,'certificate');expect(all.containsKey('paid'),isFalse);
  });
  test('odd paisa and capped categories are deterministic',(){
    expect(allocateQuickPay([bill('t','2026-01','tuition',1),bill('v','2026-01','transport',10)],501),{'t':100,'v':401});
    expect(allocateQuickPay(bills,1),{'t11':1});
  });
  test('advance is consumed first and excess new cash is saved only once',(){
    const a=QuickPayTotals(cash:100000,balance:50000,useAdvance:true,allocated:120000);
    expect(a.advanceUsed,50000);expect(a.cashApplied,70000);expect(a.advanceAdded,30000);expect(a.newBalance,30000);expect(a.valid,isTrue);
    const b=QuickPayTotals(cash:0,balance:50000,useAdvance:true,allocated:20000);
    expect(b.advanceUsed,20000);expect(b.newBalance,30000);expect(b.valid,isTrue);
    const c=QuickPayTotals(cash:100,balance:0,useAdvance:true,allocated:101);
    expect(c.valid,isFalse);
  });
}
