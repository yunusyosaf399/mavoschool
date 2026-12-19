/// Shared manual generation semantics, matched by the Worker and rules.
Map<String,dynamic>? recurringScholarshipPeriod(Map<String,dynamic> bill,Map<String,dynamic>? policy){
  if(policy==null)return null;
  if(policy['studentId']!=bill['studentId']||policy['category']!=bill['category'])throw StateError('Scholarship identity mismatch.');
  final month=int.parse((bill['month'] as String).replaceAll('-',''));
  final periods=<Map<String,dynamic>>[];
  for(final key in ['current','previous']){
    final raw=policy[key];
    if(raw is! Map)throw StateError('Invalid scholarship policy.');
    final p=Map<String,dynamic>.from(raw);
    if(p['id'] is! String||p['from'] is! int||p['to'] is! int)throw StateError('Invalid scholarship period.');
    if((p['id'] as String).isNotEmpty&&(p['from'] as int)<=month&&(p['to'] as int)>=month)periods.add(p);
  }
  if(periods.length>1)throw StateError('Overlapping scholarship periods.');
  return periods.isEmpty?null:periods.single;
}
Map<String,dynamic> recurringScholarshipFields(Map<String,dynamic> bill,Map<String,dynamic> p){
  final gross=bill['amountMinor'],bps=p['bps'];
  if(gross is! int||gross<=0||gross>100000000000||bps is! int||bps<1||bps>10000||p['note'] is! String)throw StateError('Invalid scholarship or fee rate.');
  final discount=(gross*bps+5000)~/10000,net=gross-discount;
  return {'originalAmountMinor':gross,'adjustmentMinor':discount,'amountMinor':net,'status':net==0?'paid':'unpaid','scholarshipId':p['id'],'scholarshipBasisPoints':bps,'scholarshipNote':p['note']};
}
