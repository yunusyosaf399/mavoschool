import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../data/finance_models.dart';
import '../data/finance_document_reports.dart';
import '../data/school_admin_client.dart';
import '../data/school_errors.dart';
import 'school_print_wizard.dart';
import '../data/school_tenant_scope.dart';
import '../data/school_print_identity.dart';
import '../data/admission_storage.dart';
import 'dart:typed_data';

const reconciliationLabels={'cash':'Cash in hand','bank':'Bank (combined)','easypaisa':'Easypaisa','jazzcash':'JazzCash','other':'Other payment methods'};
int reconciliationMinor(String input,{bool allowNegative=false}){
  final s=input.trim().replaceAll(',','');
  if(RegExp(r'^0+(\.0{1,2})?$').hasMatch(s))return 0;
  if(allowNegative&&s.startsWith('-'))return -financeMinorUnits(s.substring(1));
  return financeMinorUnits(s);
}
Map<String,dynamic> _map(Object? raw)=>Map<String,dynamic>.from(raw as Map);
List<Map<String,dynamic>> _rows(Object? raw)=>(raw as List? ?? []).map(_map).toList();
int _amount(Map<String,dynamic> r,String key)=>(r[key] as num).toInt();
String _money(Map<String,dynamic> r,String key)=>financeMoney(_amount(r,key));

class FinanceReconciliationPage extends StatefulWidget{
  const FinanceReconciliationPage({super.key,required this.role,this.tenant});
  final SchoolTenantScope? tenant;
  final String role;
  @override State<FinanceReconciliationPage> createState()=>_FinanceReconciliationPageState();
}
class _FinanceReconciliationPageState extends State<FinanceReconciliationPage>{
  final _client=SchoolAdminClient();
  late final _uid=FirebaseAuth.instance.currentUser?.uid;
  String _channel='cash',_today='',_through='',_error='',_cursor='';
  bool _busy=false,_loaded=false;
  Map<String,dynamic>? _account,_preview;
  final _history=<Map<String,dynamic>>[];
  final _matches=<String,Map<String,dynamic>>{};
  final _actual=TextEditingController(),_evidence=TextEditingController(),_note=TextEditingController();
  String? _operation;
  bool get _same=>mounted&&_uid!=null&&FirebaseAuth.instance.currentUser?.uid==_uid&&(widget.tenant==null||widget.role=='owner'&&widget.tenant!.uid==_uid&&SchoolTenantScope.financeEnabled&&SchoolTenantScope.financeAuditEnabled);
  bool get _owner=>widget.role=='owner';
  @override void initState(){super.initState();_reload();}
  @override void dispose(){_actual.dispose();_evidence.dispose();_note.dispose();super.dispose();}
  Future<Map<String,dynamic>> _request(String action,[Map<String,dynamic> data=const {}])=>
    _client.request('financeReconciliation'+action,{'channel':_channel,...data},widget.tenant?.schoolId);
  void _clearPreview(){
    _preview=null;_matches.clear();_actual.clear();_evidence.clear();_note.clear();_operation=null;
  }
  Future<void> _run(Future<void> Function() action)async{
    if(_busy||!_same)return;
    setState((){_busy=true;_error='';});
    try{await action();}catch(e){if(_same)setState((){_error=schoolErrorMessage(e);});}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  Future<void> _readAccount()async{
    final data=await _request('Status');
    if(!_same)return;
    setState((){
      _account=data['account']==null?null:_map(data['account']);
      _today=data['today'].toString();_through=_account?['nextDate']?.toString()??_today;_loaded=true;
      _clearPreview();
    });
    await _readHistory(reset:true);
  }
  Future<void> _reload()=>_run(_readAccount);
  Future<void> _readHistory({bool reset=false})async{
    final data=await _request('History',{'cursor':reset?'':_cursor});
    if(!_same)return;
    setState((){if(reset)_history.clear();_history.addAll(_rows(data['rows']));_cursor=(data['cursor']??'').toString();});
  }
  String _iso(DateTime d)=>d.toIso8601String().substring(0,10);
  Future<String?> _pickDate(String selected,{required String first,required String last})async{
    if(first.compareTo(last)>0)return null;
    final value=selected.compareTo(first)<0?first:selected.compareTo(last)>0?last:selected;
    final d=await showDatePicker(context:context,initialDate:DateTime.parse(value),firstDate:DateTime.parse(first),lastDate:DateTime.parse(last));
    return d==null?null:_iso(d);
  }
  Future<void> _open()async{
    if(!_owner||_busy||_today.isEmpty)return;
    final form=GlobalKey<FormState>();
    final balance=TextEditingController(),reference=TextEditingController();
    String first=_today;
    final payload=await showDialog<Map<String,dynamic>>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,change)=>AlertDialog(
      title:Text('Opening balance — '+reconciliationLabels[_channel]!),
      content:SizedBox(width:440,child:Form(key:form,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        const Text('Use independently counted cash or statement balance immediately before the start date. This baseline is not a ledger entry and cannot be overwritten.'),
        TextButton.icon(onPressed:()async{final d=await _pickDate(first,first:'2000-01-01',last:_today);if(d!=null&&ctx.mounted)change(()=>first=d);},icon:const Icon(Icons.calendar_today),label:Text('First date: '+first)),
        TextFormField(controller:balance,decoration:const InputDecoration(labelText:'Opening balance (PKR)'),keyboardType:const TextInputType.numberWithOptions(decimal:true,signed:true),validator:(s){
          try{reconciliationMinor(s??'',allowNegative:_channel!='cash');return null;}catch(_){return 'Enter a valid amount (zero is allowed).';}}),
        TextFormField(controller:reference,maxLength:500,decoration:const InputDecoration(labelText:'Count / statement reference'),validator:(s)=>s==null||s.trim().isEmpty?'Required':null),
      ])))),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),FilledButton(onPressed:(){
        if(form.currentState!.validate())Navigator.pop(ctx,{'from':first,'openingMinor':reconciliationMinor(balance.text,allowNegative:_channel!='cash'),'reference':reference.text.trim()});
      },child:const Text('Confirm opening balance'))],
    )));
    // Dialog route may still be animating; dispose after its closing animation.
    Future<void>.delayed(const Duration(milliseconds:400),(){balance.dispose();reference.dispose();});
    if(payload!=null&&_same)await _run(()async{await _request('Open',payload);await _readAccount();});
  }
  Future<void> _loadPreview()=>_run(()async{
    final data=await _request('Preview',{'through':_through});
    if(_same)setState((){_clearPreview();_preview=data;});
  });
  Future<void> _match(Map<String,dynamic> group)async{
    if(_busy||_preview==null)return;
    final form=GlobalKey<FormState>(),id=group['id'].toString();
    final old=_matches[id];
    final ref=TextEditingController(text:old?['reference']?.toString()??'');
    final amount=TextEditingController(text:old==null?'':(_amount(old,'amountMinor')/100).toStringAsFixed(2));
    String direction=old?['direction']?.toString()??'',date=old?['date']?.toString()??_preview!['through'].toString();
    final result=await showDialog<Map<String,dynamic>>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,change)=>AlertDialog(
      title:const Text('Match statement transaction'),
      content:SizedBox(width:420,child:Form(key:form,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        Text('Recorded: '+group['reference'].toString()+' · '+group['direction'].toString()+' · '+_money(group,'amountMinor')),
        const Text('Enter actual independent statement values and a unique reference.'),
        TextFormField(controller:ref,maxLength:120,decoration:const InputDecoration(labelText:'Statement transaction reference'),validator:(s)=>s==null||s.trim().isEmpty?'Required':null),
        TextFormField(controller:amount,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Statement amount (PKR)'),validator:(s){
          try{return reconciliationMinor(s??'')==_amount(group,'amountMinor')?null:'Statement amount does not match.';}catch(_){return 'Enter a valid amount.';}}),
        DropdownButtonFormField<String>(initialValue:direction.isEmpty?null:direction,decoration:const InputDecoration(labelText:'Statement movement'),items:const [
          DropdownMenuItem(value:'credit',child:Text('Credit / received')),DropdownMenuItem(value:'debit',child:Text('Debit / paid'))],
          onChanged:(v)=>change(()=>direction=v??''),validator:(v)=>v!=group['direction']?'Movement does not match.':null),
        TextButton.icon(onPressed:()async{final d=await _pickDate(date,first:_preview!['from'].toString(),last:_preview!['through'].toString());if(d!=null&&ctx.mounted)change(()=>date=d);},icon:const Icon(Icons.calendar_today),label:Text('Statement date: '+date)),
      ])))),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),
        FilledButton(onPressed:(){if(form.currentState!.validate())Navigator.pop(ctx,{'id':id,'reference':ref.text.trim(),'date':date,'direction':direction,'amountMinor':reconciliationMinor(amount.text)});},child:const Text('Match'))],
    )));
    Future<void>.delayed(const Duration(milliseconds:400),(){ref.dispose();amount.dispose();});
    if(result!=null&&_same){
      if(_matches.entries.any((e)=>e.key!=id&&e.value['reference'].toString().toLowerCase()==result['reference'].toString().toLowerCase())){
        setState(()=>_error='This statement reference is already matched.');return;
      }
      setState(()=>_matches[id]=result);
    }
  }
  int? get _difference{
    if(_preview==null)return null;
    try{return reconciliationMinor(_actual.text,allowNegative:_channel!='cash')-_amount(_preview!,'expectedMinor');}catch(_){return null;}
  }
  Future<void> _close()async{
    final p=_preview,diff=_difference;
    if(p==null||diff==null||_busy||!_same)return;
    if(_evidence.text.trim().isEmpty||(_channel=='cash'&&diff!=0&&(!_owner||_note.text.trim().isEmpty))||
      (_channel!='cash'&&(diff!=0||_matches.length!=_rows(p['payments']).length))){
      setState(()=>_error='Complete the independent balance, evidence and required matches or discrepancy explanation.');return;
    }
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('Confirm immutable period closing'),
      content:Text('Expected: '+_money(p,'expectedMinor')+'\nActual: '+financeMoney(reconciliationMinor(_actual.text,allowNegative:_channel!='cash'))+'\nDifference: '+financeMoney(diff)+'\n\nConfirm the balance was independently verified. This closing will not edit the ledger.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Close period'))]));
    if(ok!=true||!_same)return;
    _operation??='close-'+DateTime.now().microsecondsSinceEpoch.toString();
    final payload={'through':p['through'],'headVersion':p['headVersion'],'fingerprint':p['fingerprint'],'operationId':_operation,
      'actualMinor':reconciliationMinor(_actual.text,allowNegative:_channel!='cash'),'evidence':_evidence.text.trim(),'note':_note.text.trim(),'matches':_matches.values.toList()};
    await _run(()async{
      final result=await _request('Close',payload);
      if(!_same)return;
      final closing=_map(result['closing']);
      await _readAccount();
      if(_same)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Closing recorded: '+closing['status'].toString())));
    });
  }
  Future<void> _print(Map<String,dynamic> closing)=>_run(()async{
    final matched={for(final m in _rows(closing['matches']))m['id']:m};
    final tenant=widget.tenant;
      RegisteredPrintIdentity? branding;Uint8List? logo;
      if(tenant!=null){final verified=await SchoolTenantScope.verifyOwner(schoolId:tenant.schoolId);if(verified.uid!=_uid)throw StateError('School session changed.');branding=RegisteredPrintIdentity.fromData(await verified.registeredIdentity());final storage=AdmissionStorage(tenant:verified);try{logo=await storage.downloadSchoolLogoIfPresent();}finally{storage.close();}}
      final bytes=await FinanceReportPdf.build(FinancePrintData(
      title:'Financial reconciliation statement',subtitle:reconciliationLabels[closing['channel']]!+' · '+closing['from'].toString()+' to '+closing['through'].toString(),
      intro:'Confidential account closing. Book balance is carried forward; discrepancies remain visible until investigated and corrected.',
      metrics:[for(final field in [('Opening','openingMinor'),('Credits','creditMinor'),('Debits','debitMinor'),('Expected closing','expectedMinor'),('Verified actual','actualMinor'),('Difference','differenceMinor')])(field.$1,_money(closing,field.$2))],
      headers:const ['Payment group','Party','Direction','Amount','Statement date / reference'],
      rows:[for(final r in _rows(closing['payments']))[r['reference'].toString(),r['displayName'].toString(),r['direction'].toString(),_money(r,'amountMinor'),
        matched[r['id']]==null?'—':matched[r['id']]!['date'].toString()+' / '+matched[r['id']]!['reference'].toString()]],
      note:'Status: '+closing['status'].toString()+' | Evidence: '+closing['evidence'].toString()+' | Review note: '+closing['note'].toString()+' | Closed by: '+closing['closedBy'].toString()+' | Recorded: '+(closing['closedAt']??'').toString()+'\nPrepared by: __________________     Verified by: __________________     School stamp: __________________'),branding:branding,registeredLogo:logo);
    if(tenant!=null){final current=await SchoolTenantScope.verifyOwner(schoolId:tenant.schoolId);if(current.uid!=_uid)throw StateError('School session changed.');}
    if(_same)await Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>SchoolPrintWizard(bytes:bytes,name:'Reconciliation - '+closing['through'].toString())));
  });
  Widget _metric(String label,String value)=>SizedBox(width:158,child:Card(child:Padding(padding:const EdgeInsets.all(10),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text(label,style:Theme.of(context).textTheme.bodySmall),Text(value,style:Theme.of(context).textTheme.titleMedium),
  ]))));
  @override Widget build(BuildContext context){
    if(!_same||!['owner','principal'].contains(widget.role))return const Center(child:Text('Finance access required.'));
    final p=_preview,diff=_difference,account=_account;
    return ListView(padding:const EdgeInsets.all(12),children:[
      Row(children:[
        Expanded(child:DropdownButtonFormField<String>(initialValue:_channel,isExpanded:true,decoration:const InputDecoration(labelText:'Reconciliation channel'),
          items:[for(final e in reconciliationLabels.entries)DropdownMenuItem(value:e.key,child:Text(e.value))],
          onChanged:_busy?null:(v){if(v!=null&&v!=_channel){setState((){_channel=v;_account=null;_loaded=false;_history.clear();_clearPreview();});_reload();}})),
        IconButton(tooltip:'Reload reconciliation',onPressed:_busy?null:_reload,icon:const Icon(Icons.refresh)),
      ]),
      const SizedBox(height:8),
      const Text('Pakistan calendar dates · PKR · Completed days only. Cash closes daily; statement channels close consecutive periods up to 31 days.'),
      if(_channel=='bank')const Text('Bank Transfer and Bank Deposit are pooled. Use only for a combined bank balance; separate bank accounts require account-specific ledger tagging.'),
      if(_busy)const LinearProgressIndicator(),
      if(_error.isNotEmpty)Padding(padding:const EdgeInsets.symmetric(vertical:8),child:Text(_error,style:TextStyle(color:Theme.of(context).colorScheme.error))),
      if(_loaded&&account==null)Card(child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        const Text('No opening balance has been set.'),
        if(_owner)FilledButton.icon(onPressed:_busy?null:_open,icon:const Icon(Icons.account_balance_wallet_outlined),label:const Text('Set opening balance'))
        else const Text('Ask the owner to initialize this channel.'),
      ]))),
      if(account!=null)...[
        Wrap(children:[_metric('Initial balance',_money(account,'initialMinor')),_metric('Book balance',_money(account,'balanceMinor')),_metric('Next date',account['nextDate'].toString()),if(account['lastDifferenceMinor']!=null)_metric('Last difference',_money(account,'lastDifferenceMinor'))]),
        Text('Opening evidence: '+account['openingReference'].toString()),
        if(account['nextDate'].toString().compareTo(_today)>=0)const Padding(padding:EdgeInsets.all(8),child:Text('All completed days are closed. The current day becomes eligible after midnight Pakistan time.'))
        else Wrap(spacing:8,runSpacing:8,crossAxisAlignment:WrapCrossAlignment.center,children:[
          Text('From '+account['nextDate'].toString()),
          if(_channel!='cash')OutlinedButton.icon(onPressed:_busy?null:()async{
            final from=account['nextDate'].toString(),max=_iso(DateTime.parse(from).add(const Duration(days:30))),yesterday=_iso(DateTime.parse(_today).subtract(const Duration(days:1)));
            final d=await _pickDate(_through,first:from,last:max.compareTo(yesterday)<0?max:yesterday);
            if(d!=null&&_same)setState((){_through=d;_clearPreview();});
          },icon:const Icon(Icons.calendar_today),label:Text('Through '+_through)),
          FilledButton(onPressed:_busy?null:_loadPreview,child:const Text('Preview closing')),
        ]),
      ],
      if(p!=null)...[
        const Divider(),Text('Closing preview: '+p['from'].toString()+' — '+p['through'].toString(),style:Theme.of(context).textTheme.titleLarge),
        Wrap(children:[_metric('Opening',_money(p,'openingMinor')),_metric('Money received',_money(p,'creditMinor')),_metric('Money paid',_money(p,'debitMinor')),_metric('Expected closing',_money(p,'expectedMinor'))]),
        TextField(controller:_actual,enabled:!_busy,keyboardType:const TextInputType.numberWithOptions(decimal:true,signed:true),decoration:InputDecoration(labelText:_channel=='cash'?'Actual counted cash (PKR)':'Independent statement closing balance (PKR)'),onChanged:(_)=>setState((){})),
        if(diff!=null)Padding(padding:const EdgeInsets.symmetric(vertical:8),child:Text('Difference: '+financeMoney(diff),style:Theme.of(context).textTheme.titleMedium?.copyWith(color:diff==0?null:Theme.of(context).colorScheme.error))),
        TextField(controller:_evidence,enabled:!_busy,maxLength:500,decoration:const InputDecoration(labelText:'Cash count sheet / statement evidence reference')),
        TextField(controller:_note,enabled:!_busy,maxLength:1000,maxLines:2,decoration:const InputDecoration(labelText:'Review note / discrepancy explanation')),
        if(_channel=='cash'&&diff!=null&&diff!=0)const Text('A discrepancy requires an owner explanation. No cash adjustment is posted automatically; the book balance carries forward.'),
        if(_channel!='cash')Text('Matched '+_matches.length.toString()+' of '+_rows(p['payments']).length.toString()+' payment groups. All groups must match and the balance difference must be zero.'),
        for(final g in _rows(p['payments']))ListTile(dense:true,leading:Icon(_channel=='cash'?Icons.receipt_long:_matches.containsKey(g['id'])?Icons.check_circle_outline:Icons.radio_button_unchecked),
          title:Text(g['displayName'].toString()+' · '+_money(g,'amountMinor')),subtitle:Text(g['reference'].toString()+' · '+g['direction'].toString()+' · '+g['count'].toString()+' entries'+(_matches.containsKey(g['id'])?' · '+_matches[g['id']]!['reference'].toString():'')),
          trailing:_channel=='cash'?null:TextButton(onPressed:_busy?null:()=>_match(g),child:Text(_matches.containsKey(g['id'])?'Edit match':'Match'))),
        FilledButton.icon(onPressed:_busy||diff==null?null:_close,icon:const Icon(Icons.lock_outline),label:const Text('Confirm closing')),
      ],
      const Divider(),
      Text('Closing history',style:Theme.of(context).textTheme.titleLarge),
      if(_loaded&&_history.isEmpty)const Text('No saved closings.'),
      for(final h in (_history.toList()..sort((a,b)=>b['through'].toString().compareTo(a['through'].toString()))))Card(child:ListTile(
        title:Text(h['from'].toString()+' — '+h['through'].toString()+' · '+h['status'].toString()),
        subtitle:Text('Book '+_money(h,'expectedMinor')+' · Actual '+_money(h,'actualMinor')+' · Difference '+_money(h,'differenceMinor')+'\nEvidence: '+h['evidence'].toString()+'\n'+h['note'].toString()),
        trailing:IconButton(tooltip:'Print closing statement',onPressed:_busy?null:()=>_print(h),icon:const Icon(Icons.print_outlined)))),
      if(_cursor.isNotEmpty)TextButton(onPressed:_busy?null:()=>_run(()=>_readHistory()),child:const Text('Load more history')),
    ]);
  }
}
