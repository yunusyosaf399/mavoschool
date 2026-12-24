import 'dart:async';
import 'dart:typed_data';
import 'package:firebase_auth/firebase_auth.dart';
import '../data/cashbook_session_cache.dart';
import 'package:flutter/material.dart';
import '../data/finance_document_reports.dart';
import '../data/finance_models.dart';
import '../data/school_errors.dart';
import 'school_print_wizard.dart';
import 'finance_corrections_page.dart';
import 'authorization_settings_page.dart';
import '../data/authorization_storage.dart';
import '../data/school_tenant_scope.dart';
import '../data/school_print_identity.dart';
import '../data/admission_storage.dart';

class CashbookPage extends StatefulWidget{
  const CashbookPage({super.key,required this.role,this.salaryOnly=false,this.embedded=false,this.tenant});
  final SchoolTenantScope? tenant;
  final String role;final bool salaryOnly,embedded;
  @override State<CashbookPage> createState()=>_CashbookPageState();
}
class _CashbookPageState extends State<CashbookPage> with WidgetsBindingObserver{
  late final _repo=FinanceDocumentRepository(tenant:widget.tenant);
  late final _uid=FirebaseAuth.instance.currentUser?.uid;
  late final _cache=widget.tenant==null?CashbookSessionCache.instance:CashbookSessionCache.registered(widget.tenant!);
  Timer? _timer;
  bool _foreground=true;
  String _query='',_error='';bool _printing=false;
  bool get _same=>mounted&&_uid!=null&&FirebaseAuth.instance.currentUser?.uid==_uid;
  bool get _allowed=>widget.tenant==null?['owner','principal'].contains(widget.role):widget.role=='owner'&&widget.tenant!.uid==_uid&&SchoolTenantScope.financeEnabled&&SchoolTenantScope.cashbookEnabled&&(!widget.salaryOnly||SchoolTenantScope.salaryEnabled);
  @override void initState(){
    super.initState();
    if(!_allowed)return;
    WidgetsBinding.instance.addObserver(this);
    _foreground=WidgetsBinding.instance.lifecycleState==null||WidgetsBinding.instance.lifecycleState==AppLifecycleState.resumed;
    _cache.addListener(_changed);
    WidgetsBinding.instance.addPostFrameCallback((_){if(_same&&_allowed){unawaited(_cache.open(_uid!));}});
    _timer=Timer.periodic(const Duration(seconds:30),(_){
      if(_same&&_foreground&&TickerMode.of(context)&&(ModalRoute.of(context)?.isCurrent??true)&&!_cache.syncing&&_cache.automaticCheckDue){
        if(!_cache.belongsTo(_uid)){unawaited(_cache.open(_uid!));}
        else{unawaited(_cache.sync(_uid!));}
      }
    });
  }
  void _changed(){if(mounted)setState((){});}
  @override void didChangeAppLifecycleState(AppLifecycleState state){
    _foreground=state==AppLifecycleState.resumed;
    if(_foreground&&_same&&_allowed&&(ModalRoute.of(context)?.isCurrent??true)){
      unawaited(_cache.open(_uid!));
    }
  }
  @override void dispose(){
    _timer?.cancel();
    _cache.removeListener(_changed);
    if(widget.tenant!=null)_cache.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
  void _reload({bool rebuild=false}){
    if(!_same||!_allowed)return;
    setState(()=>_error='');
    if(_cache.belongsTo(_uid)){unawaited(_cache.sync(_uid!,rebuild:rebuild));}
    else{unawaited(_cache.open(_uid!));}
  }
  Future<SchoolTenantScope?> _verifySchool()async{if(widget.tenant==null)return null;final verified=await SchoolTenantScope.verifyOwner(schoolId:widget.tenant!.schoolId);if(verified.uid!=_uid||!_same)throw StateError('School session changed.');return verified;}
  Future<({RegisteredPrintIdentity? branding,Uint8List? logo})> _branding(SchoolTenantScope? verified)async{if(verified==null)return (branding:null,logo:null);final branding=RegisteredPrintIdentity.fromData(await verified.registeredIdentity());final storage=AdmissionStorage(tenant:verified);try{return (branding:branding,logo:await storage.downloadSchoolLogoIfPresent());}finally{storage.close();}}
  Future<void> _print(List<CashbookEntry> rows,{CashbookEntry? payment})async{
    if(_printing||!_same||!_cache.belongsTo(_uid)||_cache.error!=null)return;
    final query=_query;
    setState((){_printing=true;_error='';});
    try{
      if(payment==null&&rows.length>5000)throw StateError('Filter to at most 5,000 transactions per PDF.');
      final verified=await _verifySchool();if(!mounted)return;
      bool two=true;
      AppliedAuthorization authorization=const AppliedAuthorization();
      if(payment!=null){
        final layout=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Salary slip layout'),content:const Text('Office and staff copies are printed side by side.'),actions:[
          TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),
          OutlinedButton(onPressed:()=>Navigator.pop(ctx,'separate'),child:const Text('One employee per page')),
          FilledButton(onPressed:()=>Navigator.pop(ctx,'two'),child:const Text('Compact A4 layout'))]));
        if(layout==null||!_same)return;
        two=layout=='two';
        final selected=await chooseDocumentAuthorization(context,title:'Authorize salary slip',tenant:verified);
        if(selected==null||!_same)return;
        authorization=selected;
      }
      final identity=await _branding(verified);
      final bytes=payment==null?await FinanceReportPdf.build(cashbookPrint(rows,query,recorders:_cache.recorders),branding:identity.branding,registeredLogo:identity.logo):
        await FinanceReportPdf.salaryBatch([await _repo.employeeReceipt(payment.entry.id)],twoPerPage:two,authorization:authorization,branding:identity.branding,registeredLogo:identity.logo);
      if(widget.tenant==null&&!authorization.isEmpty&&!AuthorizationStorage.canApply)return;
      await _verifySchool();
      if(!_same)return;
      await Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>SchoolPrintWizard(bytes:bytes,
        name:payment==null?'Cashbook and transaction ledger':'Salary slip - '+payment.entry.id)));
    }catch(e){if(_same)setState(()=>_error=schoolErrorMessage(e));}
    finally{if(mounted)setState(()=>_printing=false);}
  }
  Future<void> _batchSalary(List<CashbookEntry> rows)async{
    if(_printing||!_same||_cache.error!=null)return;
    final reversed=_cache.rows.where((r)=>r.entry.sourceType.endsWith('_reversal')).map((r)=>r.entry.reference).toSet();
    final unique=<String,CashbookEntry>{};
    for(final row in rows.where((r)=>r.entry.sourceType=='salary'&&r.staffId.isNotEmpty&&!reversed.contains(r.entry.id))){
      unique.putIfAbsent(row.receiptId,()=>row);
    }
    final choices=unique.values.toList();
    final selected=<String,CashbookEntry>{};
    var query='';
    final picked=await showDialog<List<CashbookEntry>>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,change)=>AlertDialog(
      title:const Text('Print employee salary slips'),
      content:SizedBox(width:620,height:440,child:Column(children:[
        const Text('Select one recorded receipt per employee. Office and staff copies are side by side; two employees per A4 page where the monthly history fits.'),
        TextField(decoration:const InputDecoration(prefixIcon:Icon(Icons.search),hintText:'Find employee or receipt'),onChanged:(v)=>change(()=>query=v.trim().toLowerCase())),
        Text(selected.length.toString()+' employees selected'),
        Expanded(child:ListView(children:[
          for(final row in choices.where((r)=>r.searchText.contains(query)))CheckboxListTile(
            dense:true,value:selected[row.staffId]?.receiptId==row.receiptId,
            title:Text(row.entry.displayName),
            subtitle:Text(ledgerTime(row.entry.createdAt)+' · '+row.receiptId),
            onChanged:(v)=>change((){
              if(v==true&&selected.length<100||v==true&&selected.containsKey(row.staffId)){selected[row.staffId]=row;}
              else if(v==false&&selected[row.staffId]?.receiptId==row.receiptId){selected.remove(row.staffId);}
            })),
        ])),
      ])),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),
        FilledButton(onPressed:selected.isEmpty?null:()=>Navigator.pop(ctx,selected.values.toList()),child:const Text('Prepare slips'))])));
    if(picked==null||!_same)return;
    setState(()=>_printing=true);
    try{
      final verified=await _verifySchool();if(!mounted)return;
      final authorization=await chooseDocumentAuthorization(context,title:'Authorize salary slips',tenant:verified);
      if(authorization==null||!_same)return;
      final receipts=<SalaryReceipt>[];
      for(final row in picked){
        if(!_same)return;
        receipts.add(await _repo.employeeReceipt(row.entry.id));
      }
      final identity=await _branding(verified);
      final bytes=await FinanceReportPdf.salaryBatch(receipts,authorization:authorization,branding:identity.branding,registeredLogo:identity.logo);
      await _verifySchool();
      if(!_same||(widget.tenant==null&&!authorization.isEmpty&&!AuthorizationStorage.canApply))return;
      await Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>SchoolPrintWizard(bytes:bytes,name:'Employee salary slips')));
    }catch(e){if(_same)setState(()=>_error=schoolErrorMessage(e));}
    finally{if(mounted)setState(()=>_printing=false);}
  }
  Widget _metric(String label,String amount,Color c)=>Expanded(child:Card(margin:const EdgeInsets.all(3),child:Padding(padding:EdgeInsets.all(MediaQuery.sizeOf(context).width>=1100?6:9),
    child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Text(label,style:Theme.of(context).textTheme.labelSmall),
      const SizedBox(height:2),FittedBox(fit:BoxFit.scaleDown,alignment:Alignment.centerLeft,child:Text(amount,style:TextStyle(fontSize:MediaQuery.sizeOf(context).width>=1100?14:16,fontWeight:FontWeight.w700,color:c))),
    ]))));
  Widget _entry(CashbookEntry r,{required bool reversed}){
    final e=r.entry,c=Theme.of(context).colorScheme,incoming=e.direction=='credit';
    final color=incoming?(Theme.of(context).brightness==Brightness.dark?Colors.green.shade300:Colors.green.shade700):c.error;
    final name=e.displayName.isEmpty?r.type:e.displayName;
    return Card(key:ValueKey(e.id),margin:const EdgeInsets.symmetric(horizontal:10,vertical:3),child:ExpansionTile(key:PageStorageKey(e.id),
      leading:CircleAvatar(radius:17,backgroundColor:color.withValues(alpha:.12),child:Icon(incoming?Icons.south_west:Icons.north_east,color:color,size:18)),
      title:Text(name,style:const TextStyle(fontWeight:FontWeight.w600)),
      subtitle:Text(r.type+(reversed?' · REVERSED':'')+' · '+ledgerTime(e.createdAt)+' · '+e.method,style:Theme.of(context).textTheme.bodySmall),
      trailing:Text((incoming?'+':'−')+financeMoney(e.amountMinor),style:TextStyle(color:color,fontWeight:FontWeight.w700)),
      children:[Padding(padding:const EdgeInsets.fromLTRB(14,0,14,12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        for(final v in [('Transaction ID',e.id),('Direction',e.direction),('Category',e.category+' '+e.subcategory+' '+r.expenseCategory),
          ('Amount',financeMoney(e.amountMinor)),('Payment method',e.method),('Posted month',e.postedMonth),('Billing month',r.billMonth),('Payer',e.payerName),('Recipient',e.recipientName),
          ('Class',r.className),('Student reference',r.studentId),('Employee reference',r.staffId),('Source ID',e.sourceId),
          ('Quick Pay reference',r.quickPaymentId),('Salary payment reference',r.salaryPaymentId),('Payment reference',e.reference),('Recorded by',_cache.recorder(e.createdBy)),('Description',e.description)])
          if(v.$2.trim().isNotEmpty)Padding(padding:const EdgeInsets.symmetric(vertical:3),child:Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
            SizedBox(width:115,child:Text(v.$1,style:Theme.of(context).textTheme.bodySmall)),Expanded(child:Text(v.$2,softWrap:true)),
          ])),
        if(reversed)const Text('Reversed — original retained for audit. See the Corrections register.'),
        if((widget.tenant==null||SchoolTenantScope.financeAuditEnabled)&&!reversed&&!widget.salaryOnly&&canRequestFinanceCorrection(r))OutlinedButton.icon(onPressed:_printing||_cache.error!=null?null:()async{
          final requested=await requestFinanceCorrection(context,r,tenant:widget.tenant);
          if(requested&&_same)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Correction requested. Review in Fees & Finance → Corrections.')));
        },icon:const Icon(Icons.undo),label:const Text('Request financial correction')),
        if(!reversed&&e.sourceType=='salary'&&(widget.tenant==null||SchoolTenantScope.salaryEnabled))OutlinedButton.icon(onPressed:_printing||_cache.error!=null?null:()=>_print([],payment:r),icon:const Icon(Icons.picture_as_pdf_outlined),label:const Text('Salary slip · two copies')),
      ]))],
    ));
  }
  @override Widget build(BuildContext context){
    if(!_allowed)return const Center(child:Text('Finance access required.'));
    final c=Theme.of(context).colorScheme;
    final body=Builder(builder:(context){
      if(!_same)return const Center(child:Text('Sign in again.'));
      final own=_cache.belongsTo(_uid);
      if(!own||!_cache.loaded){
        if(own&&_cache.error!=null)return Center(child:Column(mainAxisSize:MainAxisSize.min,children:[Text(schoolErrorMessage(_cache.error!)),TextButton(onPressed:()=>_reload(),child:const Text('Retry'))]));
        return const Center(child:CircularProgressIndicator());
      }
      final reversedIds=_cache.rows.where((r)=>r.entry.sourceType.endsWith('_reversal')).map((r)=>r.entry.reference).toSet();
      final all=_cache.rows.where((r)=>!widget.salaryOnly||r.entry.sourceType=='salary'||r.entry.sourceType=='salary_reversal').toList();
      final rows=all.where((r)=>cashbookMatches(r,_query,recorder:_cache.recorder(r.entry.createdBy))).toList(),total=CashbookTotals.of(rows);
      return Column(children:[
        Padding(padding:const EdgeInsets.fromLTRB(10,8,10,4),child:Row(children:[
          Expanded(child:TextField(onChanged:(v)=>setState(()=>_query=v),decoration:InputDecoration(isDense:true,contentPadding:EdgeInsets.symmetric(vertical:MediaQuery.sizeOf(context).width>=1100?8:14,horizontal:12),prefixIconConstraints:BoxConstraints(minWidth:40,minHeight:MediaQuery.sizeOf(context).width>=1100?36:48),prefixIcon:const Icon(Icons.search,size:20),hintText:'Name, type, Dec 2026, reference…'))),
          IconButton(onPressed:_printing||_cache.syncing?null:()=>_reload(),tooltip:'Check new transactions',icon:const Icon(Icons.refresh)),
          PopupMenuButton<String>(tooltip:'Cashbook cache options',onSelected:(_)=>_reload(rebuild:true),itemBuilder:(_)=>[PopupMenuItem(value:'rebuild',enabled:!_printing&&!_cache.syncing,child:Text(widget.tenant==null?'Rebuild local cache':'Reload school ledger'))]),
          if(widget.salaryOnly)IconButton(onPressed:_printing||rows.isEmpty||_cache.error!=null?null:()=>_batchSalary(rows),tooltip:'Print salary slips for multiple employees',icon:const Icon(Icons.print_outlined)),
          IconButton(onPressed:_printing||rows.isEmpty||_cache.error!=null?null:()=>_print(rows),tooltip:'Export matching transactions PDF',icon:const Icon(Icons.picture_as_pdf_outlined)),
        ])),
        Row(children:[_metric('Credit / cash in',financeMoney(total.credit),Theme.of(context).brightness==Brightness.dark?Colors.green.shade300:Colors.green.shade700),
          _metric('Debit / cash out',financeMoney(total.debit),c.error),_metric('Net movement',financeMoney(total.net),c.primary)]),
        Padding(padding:const EdgeInsets.symmetric(horizontal:12,vertical:5),child:Text('${rows.length} of ${all.length} recorded transactions · Finance ledger only · Net is not cash on hand',style:Theme.of(context).textTheme.bodySmall)),
        Padding(padding:const EdgeInsets.symmetric(horizontal:12,vertical:3),child:Row(children:[
          Icon(_cache.error!=null?Icons.cloud_off_outlined:Icons.cloud_done_outlined,size:16,color:c.onSurfaceVariant),const SizedBox(width:5),
          Expanded(child:Text(_cache.error!=null?'Cached data · sync unavailable':_cache.syncing?'Cached data · checking for new transactions':'Cached data · checked '+ledgerTime(_cache.lastChecked),style:Theme.of(context).textTheme.labelSmall)),
        ])),
        if(_cache.error!=null)Padding(padding:const EdgeInsets.symmetric(horizontal:12),child:Text(schoolErrorMessage(_cache.error!),style:TextStyle(color:c.error,fontSize:12))),
        if(_printing)const LinearProgressIndicator(),
        if(_error.isNotEmpty)Text(_error,style:TextStyle(color:c.error)),
        Expanded(child:rows.isEmpty?const Center(child:Text('No matching transactions.')):ListView.builder(itemCount:rows.length,itemBuilder:(_,i)=>_entry(rows[i],reversed:reversedIds.contains(rows[i].entry.id)))),
      ]);
    });
    return widget.embedded?body:Scaffold(appBar:AppBar(title:Text(widget.salaryOnly?'Salary payment slips':'Cashbook & transaction ledger')),body:body);
  }
}
