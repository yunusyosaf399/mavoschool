import 'dart:math' as math;
import 'finance_models.dart';

/// Recurring fees are cleared month-by-month, sharing a short payment
/// between tuition and transport; tuition receives the odd paisa.
List<FinanceBill> quickPayOrder(Iterable<FinanceBill> bills){
  int priority(FinanceBill b)=>b.category=='tuition'?0:b.category=='transport'?1:2;
  final result=bills.where((b)=>b.remainingMinor>0).toList();
  result.sort((a,b){
    final recurringA=priority(a)<2,recurringB=priority(b)<2;
    if(recurringA!=recurringB)return recurringA?-1:1;
    final month=a.month.compareTo(b.month);
    if(month!=0)return month;
    final p=priority(a).compareTo(priority(b));
    return p!=0?p:a.id.compareTo(b.id);
  });
  return result;
}
Map<String,int> allocateQuickPay(Iterable<FinanceBill> bills,int available){
  final ordered=quickPayOrder(bills),result=<String,int>{};
  var left=math.max(0,available);
  final recurring=ordered.where((b)=>b.category=='tuition'||b.category=='transport');
  final months=recurring.map((b)=>b.month).toSet();
  void apply(Iterable<FinanceBill> items,int amount){
    var remaining=amount;
    for(final b in items){
      if(remaining<=0)break;
      final n=math.min(remaining,b.remainingMinor);
      if(n>0)result[b.id]=n;
      remaining-=n;
    }
  }
  for(final month in months){
    if(left==0)break;
    final tuition=recurring.where((b)=>b.month==month&&b.category=='tuition');
    final transport=recurring.where((b)=>b.month==month&&b.category=='transport');
    final t=tuition.fold<int>(0,(n,b)=>n+b.remainingMinor),v=transport.fold<int>(0,(n,b)=>n+b.remainingMinor);
    final budget=math.min(left,t+v);
    var a=math.min(t,(budget+1)~/2),c=math.min(v,budget~/2);
    var remainder=budget-a-c;
    final extra=math.min(t-a,remainder);a+=extra;remainder-=extra;
    c+=math.min(v-c,remainder);
    apply(tuition,a);apply(transport,c);
    left-=a+c;
  }
  for(final b in ordered.where((b)=>b.category!='tuition'&&b.category!='transport')){
    if(left==0)break;
    final n=math.min(left,b.remainingMinor);
    result[b.id]=n;left-=n;
  }
  return result;
}
class QuickPayTotals{
  const QuickPayTotals({required this.cash,required this.balance,required this.useAdvance,required this.allocated});
  final int cash,balance,allocated;
  final bool useAdvance;
  int get advanceUsed=>useAdvance?math.min(balance,allocated):0;
  int get cashApplied=>allocated-advanceUsed;
  int get advanceAdded=>math.max(0,cash-cashApplied);
  int get newBalance=>balance-advanceUsed+advanceAdded;
  int get available=>cash+(useAdvance?balance:0);
  bool get valid=>cash>=0&&balance>=0&&allocated>=0&&allocated<=available&&(cash>0||advanceUsed>0)&&newBalance<=100000000000;
}
String quickPayAmount(int minor)=>'${minor~/100}.${(minor%100).toString().padLeft(2,'0')}';
