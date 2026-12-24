import 'student_avatar.dart';
import '../data/school_tenant_scope.dart';
import '../data/school_print_identity.dart';
import '../data/admission_storage.dart';
import '../data/finance_document_reports.dart';
import 'package:flutter/material.dart';
import '../data/finance_models.dart';
import '../data/finance_repository.dart';
import '../data/quick_pay_models.dart';
import '../data/quick_pay_repository.dart';
import '../data/school_repository.dart';
import '../data/school_errors.dart';
import '../data/academic_print_documents.dart';
import '../data/search_report_repository.dart';
import 'finance_common.dart';
import 'school_print_wizard.dart';
import 'finance_corrections_page.dart';

class FinanceQuickPayTab extends StatefulWidget {
  const FinanceQuickPayTab({super.key,required this.repository,this.quickRepository});
  final FinanceRepository repository;
  final QuickPayRepository? quickRepository;
  @override State<FinanceQuickPayTab> createState()=>_FinanceQuickPayTabState();
}
class _FinanceQuickPayTabState extends State<FinanceQuickPayTab>{
  late final _repo=widget.quickRepository??QuickPayRepository(tenant:widget.repository.tenant);
  late Future<List<StudentRecord>> _directory=widget.repository.loadStudents();
  late Future<List<SchoolClass>> _classes=_loadClasses();
  Future<List<SchoolClass>> _loadClasses()async{try{return await widget.repository.loadClasses();}catch(_){return [];}}
  StudentRecord? _student;
  Future<QuickPaySnapshot>? _details;
  String _query='';
  bool _showPaid=true;
  bool _printing=false;
  void _select(StudentRecord s)=>setState((){_student=s;_details=_repo.load(s.id);});
  void _refresh(){final s=_student;if(s!=null)setState(()=>_details=_repo.load(s.id));}
  Future<void> _pay(QuickPaySnapshot snapshot)async{
    final s=_student!;
    final result=await showDialog<Map<String,dynamic>>(context:context,barrierDismissible:false,builder:(_)=>QuickPayDialog(student:s,snapshot:snapshot,repository:_repo));
    if(!mounted)return;
    _refresh();
    if(result!=null)await _receipt(result);
  }
  Future<void> _receipt(Map<String,dynamic> r)async{
    if(!mounted)return;
    int amount(String key)=>(r[key] as num?)?.toInt()??0;
    final String? action=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(title:Text(r['reversed']==true?'Quick Pay receipt (reversed)':'Quick Pay receipt'),content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
      Text(r['studentName'].toString()),SelectableText('Receipt: '+r['receiptId'].toString()),
      Text('Cash received: '+financeMoney(amount('cashMinor'))),
      Text('Advance used: '+financeMoney(amount('advanceUsedMinor'))),
      Text('Applied to fees: '+financeMoney(amount('allocatedMinor'))),
      Text('New advance: '+financeMoney(amount('advanceAddedMinor'))),
      Text('Advance balance at original payment: '+financeMoney(amount('advanceBalanceMinor'))),
      if(r['reversed']==true)const Text('Reversed receipt — use the approved correction record instead of printing this original as valid.'),
    ])),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Close')),if(r['reversed']!=true)...[
      if(widget.repository.tenant==null||SchoolTenantScope.financeAuditEnabled)TextButton(onPressed:()=>Navigator.pop(ctx,'correct'),child:const Text('Request correction')),
      FilledButton.icon(onPressed:()=>Navigator.pop(ctx,'print'),icon:const Icon(Icons.print_outlined),label:const Text('Print / PDF'))]]));
    if(action==null||!mounted||_printing)return;
    if(action=='correct'){
      final ok=await requestQuickPayCorrection(context,r,tenant:widget.repository.tenant);
      if(ok&&mounted)financeSnack(context,'Correction requested. Review in Fees & Finance → Corrections.');
      return;
    }
    setState(()=>_printing=true);
    try{
      final tenant=widget.repository.tenant;
      if(tenant!=null)r=await _repo.receipt(r['receiptId'].toString(),r['studentId'].toString());
      if(await _repo.isReversed(r['receiptId'].toString()))throw StateError('Receipt reversed. Print the financial correction receipt instead.');
      final rows=(r['allocations'] as List? ?? []).whereType<Map>().map((a)=>[
        a['title'].toString(),financeMonthLabel(a['month'].toString()),financeMoney((a['cashMinor'] as num).toInt()),financeMoney((a['advanceMinor'] as num).toInt()),financeMoney((a['amountMinor'] as num).toInt()),financeMoney((a['remainingMinor'] as num).toInt()),
      ]).toList();
      if(rows.isEmpty)rows.add(['Advance deposit','—',financeMoney(amount('cashMinor')),'—','—','—']);
      final registered=tenant==null?null:await SchoolTenantScope.verifyOwner(schoolId:tenant.schoolId);
      if(registered!=null&&registered.uid!=tenant!.uid)throw StateError('School session changed.');
      final branding=registered==null?null:RegisteredPrintIdentity.fromData(await registered.registeredIdentity());
      final logo=registered==null?null:await (()async{final storage=AdmissionStorage(tenant:registered);try{return await storage.downloadSchoolLogoIfPresent();}finally{storage.close();}})();
      final bytes=tenant!=null?await FinanceReportPdf.build(FinancePrintData(title:'Quick Pay receipt',subtitle:r['studentName'].toString()+' · '+r['receiptId'].toString(),headers:const ['Fee','Month','New cash','Advance used','Applied','Remaining due'],rows:rows,metrics:[('Cash received',financeMoney(amount('cashMinor'))),('Advance used',financeMoney(amount('advanceUsedMinor'))),('Applied to fees',financeMoney(amount('allocatedMinor'))),('Advance added',financeMoney(amount('advanceAddedMinor'))),('Advance balance',financeMoney(amount('advanceBalanceMinor')))],note:'Payment method: '+r['method'].toString()+' · Period: '+r['postedMonth'].toString()+'. Advance use is not new cash income.'),branding:branding,registeredLogo:logo):await AcademicPrintDocuments.searchReport(SearchReport('Quick Pay receipt',r['studentName'].toString()+' · '+r['receiptId'].toString(),['Fee','Month','New cash','Advance used','Applied','Remaining due'],rows,metrics:{
        'Cash received':financeMoney(amount('cashMinor')),'Advance used':financeMoney(amount('advanceUsedMinor')),'Applied to fees':financeMoney(amount('allocatedMinor')),'Advance added':financeMoney(amount('advanceAddedMinor')),'Advance balance':financeMoney(amount('advanceBalanceMinor')),
      },note:'Payment method: '+r['method'].toString()+' · Period: '+r['postedMonth'].toString()+'. Advance use is not new cash income.'));
      _repo.checkSession();
      if(mounted)await Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>SchoolPrintWizard(bytes:bytes,name:'Quick Pay '+r['receiptId'].toString())));
    }catch(e){if(mounted)financeSnack(context,schoolErrorMessage(e));}
    finally{if(mounted)setState(()=>_printing=false);}
  }
  @override Widget build(BuildContext context)=>FutureBuilder<List<SchoolClass>>(future:_classes,builder:(context,snapshot){
    final classNames={for(final c in snapshot.data??<SchoolClass>[])c.id:c.label};
    return Column(children:[
    Padding(padding:const EdgeInsets.fromLTRB(12,10,12,6),child:Row(children:[
      Expanded(child:TextField(key:const Key('quick_pay_search'),decoration:const InputDecoration(isDense:true,labelText:'Search student name, admission or roll no.',prefixIcon:Icon(Icons.search)),onChanged:(v)=>setState(()=>_query=v.trim().toLowerCase()))),
      IconButton(tooltip:'Refresh',onPressed:(){setState((){_directory=widget.repository.loadStudents();_classes=_loadClasses();});_refresh();},icon:const Icon(Icons.refresh)),
    ])),
    if(_student==null)Expanded(child:FutureBuilder<List<StudentRecord>>(future:_directory,builder:(context,s){
      if(s.connectionState==ConnectionState.waiting)return const Center(child:CircularProgressIndicator());
      if(s.hasError)return FinanceEmpty(schoolErrorMessage(s.error!));
      final matches=(s.data??[]).where((s)=>_query.isEmpty||[s.fullName,s.admissionNo,s.rollNo,s.guardianName,s.id].join(' ').toLowerCase().contains(_query)).toList();
      return ListView.builder(itemCount:matches.length,itemBuilder:(context,i){final s=matches[i];return ListTile(dense:true,leading:StudentAvatar(studentId:s.id,name:s.fullName,photoPath:s.photoPath,tenant:widget.repository.tenant),title:Text(s.listName,maxLines:2,overflow:TextOverflow.ellipsis),subtitle:Text(s.admissionNo+' · '+(classNames[s.classId]??studentClassLabel(s.classId))),trailing:const Icon(Icons.chevron_right),onTap:()=>_select(s));});
    }))else...[
      ListTile(dense:true,leading:StudentAvatar(studentId:_student!.id,name:_student!.fullName,photoPath:_student!.photoPath,tenant:widget.repository.tenant),title:Text(_student!.listName,style:const TextStyle(fontWeight:FontWeight.w700)),subtitle:Text(_student!.admissionNo+' · '+(classNames[_student!.classId]??studentClassLabel(_student!.classId))),trailing:TextButton(onPressed:()=>setState((){_student=null;_details=null;}),child:const Text('Change student'))),
      Expanded(child:FutureBuilder<QuickPaySnapshot>(future:_details,builder:(context,s){
        if(s.connectionState==ConnectionState.waiting)return const Center(child:CircularProgressIndicator());
        if(s.hasError)return Center(child:Column(mainAxisSize:MainAxisSize.min,children:[Text(schoolErrorMessage(s.error!)),TextButton(onPressed:_refresh,child:const Text('Retry'))]));
        final data=s.data!,billed=data.bills.fold<int>(0,(n,b)=>n+b.amountMinor),paid=data.bills.fold<int>(0,(n,b)=>n+b.paidMinor),due=data.bills.fold<int>(0,(n,b)=>n+(b.remainingMinor>0?b.remainingMinor:0));
        return Column(children:[
          Expanded(child:ListView(padding:const EdgeInsets.symmetric(horizontal:12),children:[
            Wrap(spacing:8,runSpacing:8,children:[
              _metric('Billed',billed),_metric('Paid',paid),_metric('Outstanding',due),_metric('Advance credit',data.advanceMinor),
            ]),
            SwitchListTile(dense:true,contentPadding:EdgeInsets.zero,title:const Text('Include paid records'),value:_showPaid,onChanged:(v)=>setState(()=>_showPaid=v)),
            for(final category in ['tuition','transport','one_time'])...[
              Text(category=='tuition'?'Tuition':category=='transport'?'Transport':'One-time fees',style:Theme.of(context).textTheme.titleSmall),
              for(final b in data.bills.where((b)=>b.category==category&&(_showPaid||!b.isPaid)))
                Card(margin:const EdgeInsets.symmetric(vertical:3),child:ListTile(dense:true,title:Text(b.title.isEmpty?category:b.title),subtitle:Text(financeMonthLabel(b.month)+' · Paid '+financeMoney(b.paidMinor)),trailing:Text(financeMoney(b.remainingMinor),style:TextStyle(fontWeight:FontWeight.w700,color:b.isPaid?Colors.green:null)))),
            ],
            if(data.bills.isEmpty)const Text('No fee bills recorded. You may collect an advance for future fees.'),
            const Divider(),Text('Quick Pay receipt history',style:Theme.of(context).textTheme.titleMedium),
            if(data.receipts.isEmpty)const Text('No Quick Pay receipts yet.'),
            for(final r in data.receipts)ListTile(dense:true,leading:const Icon(Icons.receipt_long_outlined),title:Text(financeMoney((r['cashMinor'] as num).toInt())+(r['reversed']==true?' · REVERSED':' received')),subtitle:Text(r['receiptId'].toString()+' · '+r['postedMonth'].toString()),trailing:IconButton(tooltip:'View receipt',onPressed:_printing?null:()=>_receipt(r),icon:const Icon(Icons.print_outlined))),
          ])),
          SafeArea(top:false,child:Padding(padding:const EdgeInsets.all(12),child:SizedBox(width:double.infinity,child:FilledButton.icon(key:const Key('quick_pay_proceed'),onPressed:()=>_pay(data),icon:const Icon(Icons.payments_outlined),label:const Text('Proceed to pay'))))),
        ]);
      })),
    ],
  ]);});
  Widget _metric(String label,int n)=>Card(child:Padding(padding:const EdgeInsets.all(10),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(label,style:const TextStyle(fontSize:11)),Text(financeMoney(n),style:const TextStyle(fontWeight:FontWeight.w700,fontSize:13))])));
}

class QuickPayDialog extends StatefulWidget{
  const QuickPayDialog({super.key,required this.student,required this.snapshot,required this.repository});
  final StudentRecord student;
  final QuickPaySnapshot snapshot;
  final QuickPayRepository repository;
  @override State<QuickPayDialog> createState()=>_QuickPayDialogState();
}
class _QuickPayDialogState extends State<QuickPayDialog>{
  final _cash=TextEditingController(),_reference=TextEditingController(),_notes=TextEditingController();
  late final _payer=TextEditingController(text:widget.student.fullName);
  late final _bills=quickPayOrder(widget.snapshot.bills);
  late final _fields={for(final b in _bills)b.id:TextEditingController(text:'0.00')};
  late final _id=widget.repository.newPaymentId();
  bool _use=true,_saveAdvance=false,_busy=false;
  Map<String,dynamic>? _attempt;
  String _method='Cash';
  String? _error;
  int? _parse(String s){try{return financeOptionalAmount(s);}catch(_){return null;}}
  int get _cashMinor=>_parse(_cash.text)??0;
  int get _balance=>widget.snapshot.advanceMinor;
  Map<String,int> get _alloc=>{for(final b in _bills)if((_parse(_fields[b.id]!.text)??0)>0)b.id:_parse(_fields[b.id]!.text)!};
  QuickPayTotals get _totals=>QuickPayTotals(cash:_cashMinor,balance:_balance,useAdvance:_use,allocated:_alloc.values.fold<int>(0,(a,b)=>a+b));
  bool get _locked=>_busy||_attempt!=null;
  bool get _valid=>_parse(_cash.text)!=null&&_bills.every((b){final n=_parse(_fields[b.id]!.text);return n!=null&&n<=b.remainingMinor;})&&_alloc.length<=25&&_totals.valid&&(_totals.advanceAdded==0||_saveAdvance);
  @override void initState(){super.initState();_auto();}
  void _auto(){
    final plan=allocateQuickPay(_bills,_cashMinor+(_use?_balance:0));
    for(final b in _bills)_fields[b.id]!.text=quickPayAmount(plan[b.id]??0);
    _saveAdvance=false;
  }
  void _changed()=>setState(()=>_saveAdvance=false);
  @override void dispose(){for(final c in [_cash,_reference,_notes,_payer,..._fields.values])c.dispose();super.dispose();}
  Future<void> _submit()async{
    if(_busy||(_attempt==null&&!_valid))return;
    final allocations=_alloc;
    final request=_attempt??{
      'studentId':widget.student.id,'paymentId':_id,'cashMinor':_cashMinor,'expectedAdvanceMinor':_balance,'useAdvance':_use,'saveAdvance':_saveAdvance,'method':_method,'payerName':_payer.text.trim(),'reference':_reference.text.trim(),'notes':_notes.text.trim(),
      'allocations':[for(final b in _bills)if(allocations.containsKey(b.id)){'billId':b.id,'amountMinor':allocations[b.id],'expectedPaidMinor':b.paidMinor,'expectedTotalMinor':b.amountMinor}],
    };
    setState((){_busy=true;_attempt=request;_error=null;});
    try{
      final receipt=await widget.repository.pay(request);
      if(mounted)Navigator.pop(context,receipt);
    }catch(e){if(mounted)setState(()=>_error=schoolErrorMessage(e));}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  @override Widget build(BuildContext context){
    final t=_totals;
    return PopScope(canPop:!_busy,child:AlertDialog(scrollable:true,title:Text('Quick Pay · '+widget.student.fullName),content:SizedBox(width:580,child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,mainAxisSize:MainAxisSize.min,children:[
      TextField(key:const Key('quick_pay_amount'),controller:_cash,enabled:!_locked,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'New cash received',prefixText:'Rs '),onChanged:(_)=>setState(_auto)),
      CheckboxListTile(contentPadding:EdgeInsets.zero,dense:true,value:_use,title:Text('Use available advance ('+financeMoney(_balance)+')'),onChanged:_locked||_balance==0?null:(v)=>setState((){_use=v??false;_auto();})),
      Row(children:[const Expanded(child:Text('Suggested distribution',style:TextStyle(fontWeight:FontWeight.w700))),TextButton(onPressed:_locked?null:()=>setState(_auto),child:const Text('Auto allocate'))]),
      const Text('Oldest months first; tuition and transport share partial payments. One-time fees follow. Enter 0 to skip any bill.',style:TextStyle(fontSize:11)),
      for(final b in _bills)Padding(padding:const EdgeInsets.symmetric(vertical:4),child:Row(children:[
        Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(b.title.isEmpty?b.category:b.title,style:const TextStyle(fontSize:12,fontWeight:FontWeight.w600)),Text(financeMonthLabel(b.month)+' · Due '+financeMoney(b.remainingMinor),style:const TextStyle(fontSize:11))])),
        const SizedBox(width:8),
        SizedBox(width:110,child:TextField(controller:_fields[b.id],enabled:!_locked,key:ValueKey('quick_pay_bill_'+b.id),keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:InputDecoration(isDense:true,prefixText:'Rs ',errorText:_parse(_fields[b.id]!.text)==null||(_parse(_fields[b.id]!.text)??0)>b.remainingMinor?'Invalid':null),onChanged:(_)=>_changed())),
      ])),
      const Divider(),
      _line('Cash received',t.cash),_line('Advance used',t.advanceUsed),_line('Applied to fees',t.allocated),_line('New advance deposit',t.advanceAdded),_line('Advance balance after payment',t.newBalance),
      if(t.allocated>t.available)Text('Allocation exceeds available amount.',style:TextStyle(color:Theme.of(context).colorScheme.error)),
      if(_alloc.length>25)const Text('Maximum 25 selected bills per receipt. Reduce allocations and collect separately.'),
      if(t.advanceAdded>0)CheckboxListTile(contentPadding:EdgeInsets.zero,value:_saveAdvance,onChanged:_locked?null:(v)=>setState(()=>_saveAdvance=v??false),title:Text('Keep '+financeMoney(t.advanceAdded)+' as advance'),subtitle:const Text('Confirm before collecting excess cash.')),
      DropdownButtonFormField<String>(initialValue:_method,decoration:const InputDecoration(labelText:'Payment method'),items:[for(final m in financePaymentMethods)DropdownMenuItem(value:m,child:Text(m))],onChanged:_locked?null:(v)=>setState(()=>_method=v??'Cash')),
      TextField(controller:_payer,enabled:!_locked,decoration:const InputDecoration(labelText:'Payer name'),maxLength:200),
      TextField(controller:_reference,enabled:!_locked,decoration:const InputDecoration(labelText:'Reference (optional)'),maxLength:200),
      TextField(controller:_notes,enabled:!_locked,decoration:const InputDecoration(labelText:'Notes (optional)'),maxLength:500),
      if(_busy)const LinearProgressIndicator(),
      if(_error!=null)...[Text(_error!,style:TextStyle(color:Theme.of(context).colorScheme.error)),SelectableText('Payment ID: '+_id),const Text('Retry the same payment safely. If you close, check receipt history before accepting the cash again.')],
    ])),actions:[
      TextButton(onPressed:_busy?null:()=>Navigator.pop(context),child:Text(_attempt==null?'Cancel':'Close / check history')),
      FilledButton(onPressed:_busy||(_attempt==null&&!_valid)?null:_submit,child:Text(_busy?'Processing…':_attempt==null?'Confirm payment':'Retry same payment')),
    ]));
  }
  Widget _line(String name,int minor)=>Padding(padding:const EdgeInsets.symmetric(vertical:3),child:Row(children:[Expanded(child:Text(name,style:const TextStyle(fontSize:12))),Text(financeMoney(minor),style:const TextStyle(fontWeight:FontWeight.w700))]));
}
