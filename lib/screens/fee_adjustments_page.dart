import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:uuid/uuid.dart';
import '../data/school_admin_client.dart';
import '../data/school_errors.dart';
import '../data/school_repository.dart';
import '../data/finance_models.dart';
import '../data/finance_document_reports.dart';
import 'fee_concession_page.dart';
import '../data/school_tenant_scope.dart';
import '../data/finance_repository.dart';
import '../data/student_invoice_repository.dart';

const _types={'scholarship':'Scholarship','sibling_discount':'Sibling discount','concession':'Fee concession','waiver':'Fee waiver'};
const _modes={'fixed':'Fixed PKR amount','percent':'Percentage of unpaid balance','full':'Full unpaid balance'};
String _s(Object? v)=>v?.toString()??'';
String _money(Object? v)=>v is num?financeMoney(v.toInt()):'—';
Map<String,dynamic> _map(Object? v)=>Map<String,dynamic>.from(v as Map);

class FeeAdjustmentsPage extends StatefulWidget{
  const FeeAdjustmentsPage({super.key,required this.role,this.studentId,this.tenant});
  final SchoolTenantScope? tenant;
  final String role;
  final String? studentId;
  @override State<FeeAdjustmentsPage> createState()=>_FeeAdjustmentsPageState();
}
class _FeeAdjustmentsPageState extends State<FeeAdjustmentsPage>{
  final _client=SchoolAdminClient();
  final _uid=FirebaseAuth.instance.currentUser?.uid;
  final _rows=<Map<String,dynamic>>[];
  String _cursor='',_query='',_filter='',_error='';
  bool _busy=false,_loaded=false;
  bool get _same=>mounted&&_uid!=null&&FirebaseAuth.instance.currentUser?.uid==_uid;
  bool get _allowed=>widget.tenant==null?widget.role=='owner'||widget.role=='principal':widget.role=='owner'&&widget.tenant!.uid==_uid&&SchoolTenantScope.financeEnabled&&SchoolTenantScope.feeAdjustmentsEnabled;
  bool get _owner=>widget.role=='owner';
  @override void initState(){super.initState();if(_allowed)_run(()=>_load(reset:true));}
  Future<void> _run(Future<void> Function() task)async{
    if(!_same||_busy||!_allowed)return;
    setState((){_busy=true;_error='';});
    try{await task();}catch(e){if(_same)setState(()=>_error=schoolErrorMessage(e));}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  Future<Map<String,dynamic>> _call(String action,Map<String,dynamic> data)async{if(!_same||!_allowed)throw StateError('School session changed.');final result=await _client.request(action,data,widget.tenant?.schoolId);if(!_same)throw StateError('School session changed.');return result;}
  Future<void> _load({bool reset=false})async{
    final r=await _call('feeAdjustmentList',{if(widget.studentId!=null)'studentId':widget.studentId,'cursor':reset?'':_cursor});
    if(_same)setState((){if(reset)_rows.clear();_rows.addAll((r['rows'] as List).map(_map));_cursor=_s(r['cursor']);_loaded=true;});
  }
  Future<void> _request()=>_run(()async{
    String? id=widget.studentId;
    if(id==null){
      final selected=await showDialog<StudentRecord>(context:context,builder:(_)=>_StudentPicker(tenant:widget.tenant));
      if(selected==null||!_same)return;
      id=selected.id;
    }
    final records=widget.tenant==null?(await FinanceDocumentRepository().student(id)).bills:(await StudentInvoiceRepository(tenant:widget.tenant).loadBills({id}))[id]??<FinanceBill>[];
    if(!_same)return;
    final bills=records.where((b)=>b.remainingMinor>0&&['tuition','transport','one_time'].contains(b.category)).toList();
    if(bills.isEmpty)throw StateError('No eligible outstanding fee bills.');
    final data=await showDialog<Map<String,dynamic>>(context:context,builder:(_)=>_RequestDialog(bills:bills));
    if(data==null||!_same)return;
    await _call('feeAdjustmentRequest',{'id':const Uuid().v4(),'studentId':id,...data});
    if(_same)await _load(reset:true);
  });
  Future<void> _recurring()=>_run(()async{
    String? id=widget.studentId;
    if(id==null){
      final selected=await showDialog<StudentRecord>(context:context,builder:(_)=>_StudentPicker(tenant:widget.tenant));
      if(selected==null||!_same)return;
      id=selected.id;
    }
    final data=await showDialog<Map<String,dynamic>>(context:context,builder:(_)=>const _RecurringDialog());
    if(data==null||!_same)return;
    await _call('feeAdjustmentRequest',{'id':const Uuid().v4(),'studentId':id,...data});
    if(_same)await _load(reset:true);
  });
  Future<void> _decide(Map<String,dynamic> row,String action)=>_run(()async{
    final reverse=action=='reverse';
    final data=await showDialog<Map<String,dynamic>>(context:context,builder:(_)=>_ReviewDialog(action:action,amount:row['recurring']==true?'${(row['value'] as num)/100}%':_money(row['amountMinor']),recurring:row['recurring']==true));
    if(data==null||!_same)return;
    await _call(reverse?'feeAdjustmentReverse':'feeAdjustmentDecide',{'id':row['id'],'revision':row['revision'],'decision':action,'confirmed':true,...data});
    if(_same)await _load(reset:true);
  });
  Future<void> _letters(String id)async{
    await Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>FeeConcessionPage(studentId:id,tenant:widget.tenant)));
  }
  @override Widget build(BuildContext context){
    if(!_allowed||!_same)return const Center(child:Text('Fee adjustment access denied.'));
    final rows=_rows.where((r)=>(_filter.isEmpty||r['state']==_filter)&&[r['studentName'],r['admissionNo'],r['month'],r['scope'],r['state'],_types[r['type']]].join(' ').toLowerCase().contains(_query)).toList()
      ..sort((a,b)=>_s(b['requestedDate']).compareTo(_s(a['requestedDate'])));
    return Column(children:[
      Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        Text('Fee adjustments & scholarships',style:Theme.of(context).textTheme.titleLarge),
        const Text('Reduce an issued bill or set up an ongoing monthly scholarship. Owner approval is required.'),
        const SizedBox(height:8),
        Wrap(spacing:8,runSpacing:8,children:[
          FilledButton.icon(onPressed:_busy?null:_request,icon:const Icon(Icons.add),label:const Text('Request adjustment')),
          FilledButton.tonalIcon(onPressed:_busy?null:_recurring,icon:const Icon(Icons.repeat),label:const Text('Monthly scholarship')),
          OutlinedButton.icon(onPressed:_busy?null:()=>_run(()=>_load(reset:true)),icon:const Icon(Icons.refresh),label:const Text('Refresh')),
          if(widget.studentId!=null)OutlinedButton(onPressed:()=>_letters(widget.studentId!),child:const Text('Parent approval letters')),
        ]),
        const SizedBox(height:8),
        TextField(decoration:const InputDecoration(prefixIcon:Icon(Icons.search),hintText:'Search loaded requests by student, month, type or status'),onChanged:(v)=>setState(()=>_query=v.trim().toLowerCase())),
        DropdownButton<String>(value:_filter,isExpanded:true,items:[const DropdownMenuItem(value:'',child:Text('All statuses')),for(final s in ['pending','approved','rejected','reversed','stopped'])DropdownMenuItem(value:s,child:Text(s.toUpperCase()))],onChanged:(v)=>setState(()=>_filter=v??'')),
      ])),
      if(_busy)const LinearProgressIndicator(),
      if(_error.isNotEmpty)Padding(padding:const EdgeInsets.all(12),child:Text(_error,style:TextStyle(color:Theme.of(context).colorScheme.error))),
      Expanded(child:ListView(padding:const EdgeInsets.all(12),children:[
        if(_loaded&&rows.isEmpty)const Center(child:Text('No matching adjustment requests.')),
        for(final r in rows)Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          Text(_s(r['studentName'])+' · '+(_types[r['type']]??_s(r['type'])),style:Theme.of(context).textTheme.titleMedium),
          Text(_s(r['admissionNo'])+' · '+_s(r['month'])+' · '+_s(r['scope'])),
          Text((r['recurring']==true?'${(r['value'] as num)/100}% monthly':_money(r['amountMinor']))+' · '+_s(r['state']).toUpperCase(),style:Theme.of(context).textTheme.titleMedium),
          if(r['recurring']==true)Text('From ${r['month']} · ${_s(r['endMonth']).isEmpty?'Until stopped':'Through ${r['endMonth']}'}')
          else Text('Reviewed payable before adjustment: '+_money(r['expectedAmountMinor'])+' | Paid: '+_money(r['expectedPaidMinor'])),
          if(r['approvedAfterMinor']!=null)Text('Net fee after approval: '+_money(r['approvedAfterMinor'])),
          if(r['reversedAfterMinor']!=null)Text('Net fee after reversal: '+_money(r['reversedAfterMinor'])),
          Text('Confidential reason: '+_s(r['reason'])),
          Text('Requested by: '+_s(r['requestedBy'])+' · '+_s(r['requestedDate'])),
          if(r['reviewNote']!=null)Text('Review: '+_s(r['reviewNote'])+' · '+_s(r['reviewedDate'])),
          if(r['reversalNote']!=null)Text('Reversal: '+_s(r['reversalNote'])+' · '+_s(r['reversedDate'])),
          Wrap(spacing:8,runSpacing:8,children:[
            if(_owner&&r['state']=='pending')...[
              FilledButton(onPressed:_busy?null:()=>_decide(r,'approve'),child:const Text('Approve & apply')),
              OutlinedButton(onPressed:_busy?null:()=>_decide(r,'reject'),child:const Text('Reject')),
            ],
            if(_owner&&r['state']=='approved')OutlinedButton(onPressed:_busy?null:()=>_decide(r,'reverse'),child:Text(r['recurring']==true?'Stop scholarship':'Reverse adjustment')),
            if(r['recurring']!=true&&['approved','reversed'].contains(r['state']))TextButton.icon(onPressed:()=>_letters(_s(r['studentId'])),icon:const Icon(Icons.description_outlined),label:const Text('Approval letters')),
          ]),
        ]))),
        if(_cursor.isNotEmpty)TextButton(onPressed:_busy?null:()=>_run(()=>_load()),child:const Text('Load more')),
      ])),
    ]);
  }
}

class _StudentPicker extends StatefulWidget{
  const _StudentPicker({this.tenant});
  final SchoolTenantScope? tenant;
  @override State<_StudentPicker> createState()=>_StudentPickerState();
}
class _StudentPickerState extends State<_StudentPicker>{
  late final _stream=widget.tenant==null?SchoolRepository().watchStudents():FinanceRepository(tenant:widget.tenant).loadStudents().asStream();
  String _query='';
  @override Widget build(BuildContext context)=>AlertDialog(title:const Text('Select student'),content:SizedBox(width:480,height:420,child:Column(children:[
    TextField(autofocus:true,decoration:const InputDecoration(prefixIcon:Icon(Icons.search),hintText:'Name, admission or roll number'),onChanged:(v)=>setState(()=>_query=v.trim().toLowerCase())),
    Expanded(child:StreamBuilder<List<StudentRecord>>(stream:_stream,builder:(context,snapshot){
      if(snapshot.hasError)return Center(child:Text(schoolErrorMessage(snapshot.error!)));
      if(!snapshot.hasData)return const Center(child:CircularProgressIndicator());
      final rows=snapshot.data!.where((s)=>!s.isDraft&&[s.fullName,s.admissionNo,s.rollNo].join(' ').toLowerCase().contains(_query)).toList();
      return ListView.builder(itemCount:rows.length,itemBuilder:(_,i)=>ListTile(title:Text(rows[i].fullName),subtitle:Text(rows[i].admissionNo),onTap:()=>Navigator.pop(context,rows[i])));
    })),
  ])),actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancel'))]);
}

class _RequestDialog extends StatefulWidget{
  const _RequestDialog({required this.bills});
  final List<FinanceBill> bills;
  @override State<_RequestDialog> createState()=>_RequestDialogState();
}
class _RequestDialogState extends State<_RequestDialog>{
  late FinanceBill _bill=widget.bills.first;
  String _type='concession',_mode='fixed',_value='',_reason='',_parentNote='';
  int? get _units{
    if(_mode=='full')return 0;
    try{return financeMinorUnits(_value);}catch(_){return null;}
  }
  int? get _discount{
    final v=_units;
    if(v==null)return null;
    if(_mode=='full')return _bill.remainingMinor;
    if(_mode=='percent')return v>0&&v<=10000?(_bill.remainingMinor*v+5000)~/10000:null;
    return v;
  }
  @override Widget build(BuildContext context){
    final discount=_discount,valid=discount!=null&&discount>0&&discount<=_bill.remainingMinor&&_reason.trim().length>=5&&_parentNote.trim().length>=5;
    return AlertDialog(title:const Text('Request fee adjustment'),content:SizedBox(width:500,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      DropdownButtonFormField<String>(initialValue:_bill.id,isExpanded:true,decoration:const InputDecoration(labelText:'Issued fee bill'),items:[for(final b in widget.bills)DropdownMenuItem(value:b.id,child:Text(b.month+' · '+b.title+' · '+financeMoney(b.remainingMinor),overflow:TextOverflow.ellipsis))],onChanged:(v)=>setState(()=>_bill=widget.bills.firstWhere((b)=>b.id==v))),
      Text('Original: '+financeMoney(_bill.grossMinor)+' | Earlier adjustments: '+financeMoney(_bill.adjustmentMinor)),
      Text('Net bill: '+financeMoney(_bill.amountMinor)+' | Paid: '+financeMoney(_bill.paidMinor)),
      DropdownButtonFormField<String>(initialValue:_type,decoration:const InputDecoration(labelText:'Adjustment category'),items:[for(final e in _types.entries)DropdownMenuItem(value:e.key,child:Text(e.value))],onChanged:(v)=>setState(()=>_type=v!)),
      DropdownButtonFormField<String>(initialValue:_mode,isExpanded:true,decoration:const InputDecoration(labelText:'Calculation'),items:[for(final e in _modes.entries)DropdownMenuItem(value:e.key,child:Text(e.value))],onChanged:(v)=>setState(()=>_mode=v!)),
      if(_mode!='full')TextField(key:ValueKey(_mode),keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:InputDecoration(labelText:_mode=='percent'?'Percentage (0–100)':'Amount (PKR)'),onChanged:(v)=>setState(()=>_value=v)),
      if(discount!=null&&discount>0&&discount<=_bill.remainingMinor)Text('Proposed reduction: '+financeMoney(discount)+' | Remaining due: '+financeMoney(_bill.remainingMinor-discount)),
      TextField(maxLength:1000,maxLines:3,decoration:const InputDecoration(labelText:'Confidential eligibility / reason',helperText:'Verify scholarship or sibling eligibility manually.'),onChanged:(v)=>setState(()=>_reason=v)),
      TextField(maxLength:500,maxLines:3,decoration:const InputDecoration(labelText:'Parent-visible approval note'),onChanged:(v)=>setState(()=>_parentNote=v)),
      const Text('Only this issued bill is affected. No payment is recorded and future bills are not automatically discounted.'),
    ]))),actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancel')),
      FilledButton(onPressed:!valid?null:()=>Navigator.pop(context,{'billId':_bill.id,'type':_type,'mode':_mode,'value':_units,'expectedAmountMinor':_bill.amountMinor,'expectedPaidMinor':_bill.paidMinor,'expectedAdjustmentMinor':_bill.adjustmentMinor,'reason':_reason.trim(),'parentNote':_parentNote.trim()}),child:const Text('Submit for approval'))]);
  }
}

class _RecurringDialog extends StatefulWidget{
  const _RecurringDialog();
  @override State<_RecurringDialog> createState()=>_RecurringDialogState();
}
class _RecurringDialogState extends State<_RecurringDialog>{
  String _category='tuition',_percentage='',_reason='',_note='',_end='';
  late String _start=financeMonth(DateTime.now().toUtc().add(const Duration(hours:5)));
  int? get _bps{try{final n=financeMinorUnits(_percentage);return n>0&&n<=10000?n:null;}catch(_){return null;}}
  bool _month(String s)=>RegExp(r'^\d{4}-(0[1-9]|1[0-2])$').hasMatch(s);
  @override Widget build(BuildContext context){
    final valid=_bps!=null&&_month(_start)&&(_end.isEmpty||_month(_end)&&_end.compareTo(_start)>=0)&&_reason.trim().length>=5&&_note.trim().length>=5;
    return AlertDialog(title:const Text('Monthly scholarship'),content:SizedBox(width:500,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      DropdownButtonFormField<String>(initialValue:_category,decoration:const InputDecoration(labelText:'Fee type'),items:const [DropdownMenuItem(value:'tuition',child:Text('Tuition fee')),DropdownMenuItem(value:'transport',child:Text('Transport fee'))],onChanged:(v)=>setState(()=>_category=v!)),
      const SizedBox(height:12),
      TextField(key:const Key('recurring_scholarship_percentage'),keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Scholarship (%)',hintText:'e.g. 25'),onChanged:(v)=>setState(()=>_percentage=v.trim())),
      const SizedBox(height:12),
      TextFormField(initialValue:_start,decoration:const InputDecoration(labelText:'Start month (YYYY-MM)'),onChanged:(v)=>setState(()=>_start=v.trim())),
      const SizedBox(height:12),
      TextField(decoration:const InputDecoration(labelText:'End month (optional)',hintText:'YYYY-MM · blank = ongoing'),onChanged:(v)=>setState(()=>_end=v.trim())),
      const SizedBox(height:12),
      TextField(maxLength:1000,maxLines:2,decoration:const InputDecoration(labelText:'Confidential eligibility / reason'),onChanged:(v)=>setState(()=>_reason=v)),
      TextField(maxLength:500,maxLines:2,decoration:const InputDecoration(labelText:'Parent-visible approval note'),onChanged:(v)=>setState(()=>_note=v)),
      const Text('Applies to new monthly bills after approval. Already issued bills and payments are unchanged.'),
    ]))),actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancel')),FilledButton(onPressed:!valid?null:()=>Navigator.pop(context,{'recurring':true,'type':'scholarship','mode':'percent','category':_category,'value':_bps,'startMonth':_start,'endMonth':_end,'reason':_reason.trim(),'parentNote':_note.trim()}),child:const Text('Submit for approval'))]);
  }
}
class _ReviewDialog extends StatefulWidget{
  const _ReviewDialog({required this.action,required this.amount,this.recurring=false});
  final String action,amount;
  final bool recurring;
  @override State<_ReviewDialog> createState()=>_ReviewDialogState();
}
class _ReviewDialogState extends State<_ReviewDialog>{
  String _note='',_parentNote='';bool _confirm=false;
  @override Widget build(BuildContext context)=>AlertDialog(title:Text(widget.action=='approve'?(widget.recurring?'Approve monthly scholarship':'Approve fee reduction'):widget.action=='reverse'?(widget.recurring?'Stop monthly scholarship':'Reverse fee reduction'):'Reject request'),
    content:SizedBox(width:460,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
      Text(widget.action=='approve'?(widget.recurring?'Apply '+widget.amount+' to eligible new monthly bills. Existing bills stay unchanged.':'Reduce the payable fee by '+widget.amount+'. No cash payment is recorded.'):widget.action=='reverse'?(widget.recurring?'Stop the scholarship from next month. Existing bills stay unchanged.':'Restore '+widget.amount+' to the payable fee. Existing payments remain unchanged.'):'Reject without changing any fee balance.'),
      TextField(maxLength:1000,maxLines:3,decoration:const InputDecoration(labelText:'Confidential review reason'),onChanged:(v)=>setState(()=>_note=v)),
      if(widget.action=='reverse'&&!widget.recurring)TextField(maxLength:500,maxLines:3,decoration:const InputDecoration(labelText:'Parent-visible reversal reason'),onChanged:(v)=>setState(()=>_parentNote=v)),
      CheckboxListTile(value:_confirm,onChanged:(v)=>setState(()=>_confirm=v??false),title:const Text('I confirm this financial decision.')),
    ]))),actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancel')),FilledButton(onPressed:!_confirm||_note.trim().length<5||widget.action=='reverse'&&!widget.recurring&&_parentNote.trim().length<5?null:()=>Navigator.pop(context,{'note':_note.trim(),'parentNote':_parentNote.trim()}),child:const Text('Confirm'))]);
}
