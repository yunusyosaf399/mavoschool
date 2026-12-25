import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import '../data/finance_document_reports.dart';
import '../data/finance_models.dart';
import '../data/school_admin_client.dart';
import '../data/school_errors.dart';
import 'school_print_wizard.dart';
import '../data/school_tenant_scope.dart';
import '../data/school_print_identity.dart';
import '../data/admission_storage.dart';
import 'dart:typed_data';
import '../data/tenant_finance_member.dart';
import 'tenant_finance_session.dart';

/// Explicit online action, so unavailable notices cannot break the existing
/// parent fees screen or its offline view.
class FeeConcessionPage extends StatefulWidget{
  const FeeConcessionPage({super.key,required this.studentId,this.reviewer=false,this.tenant,this.member}):assert(tenant==null||member==null);
  final SchoolTenantScope? tenant;
  final TenantFinanceMember? member;
  final String studentId;final bool reviewer;
  @override State<FeeConcessionPage> createState()=>_FeeConcessionPageState();
}
class _FeeConcessionPageState extends State<FeeConcessionPage>{
  final _client=SchoolAdminClient();
  final _uid=FirebaseAuth.instance.currentUser?.uid;
  bool get _same=>mounted&&_uid!=null&&FirebaseAuth.instance.currentUser?.uid==_uid&&(widget.member?.isCurrent??true);
  late Future<List<Map<String,dynamic>>> _future=_load();
  bool _busy=false;String? _error;
  Future<List<Map<String,dynamic>>> _load()async{
    if(widget.tenant!=null&&(!SchoolTenantScope.financeEnabled||!SchoolTenantScope.feeAdjustmentsEnabled||widget.tenant!.uid!=_uid))throw StateError('School concession access unavailable.');
    final member=widget.member;
    final r=member==null?await _client.request('feeConcessionList',{'studentId':widget.studentId},widget.tenant?.schoolId):await member.concessions(widget.studentId);
    if(!_same)throw StateError('School account changed.');
    return (r['rows'] as List).map((v)=>Map<String,dynamic>.from(v as Map)).toList();
  }
  Future<void> _run(Future<void> Function() task)async{
    if(_busy||!_same)return;
    setState((){_busy=true;_error=null;});
    try{await task();}catch(e){if(_same)setState(()=>_error=schoolErrorMessage(e));}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  Future<void> _approve()async=>_run(()async{
    if(widget.tenant!=null||widget.member!=null)throw StateError('Use Fee Adjustments to approve and apply a reduction.');
    final statement=await FinanceDocumentRepository().student(widget.studentId);
    if(!_same)return;
    final bills=statement.bills.where((b)=>b.remainingMinor>0).toList();
    if(bills.isEmpty)throw StateError('No outstanding fee bills.');
    String? billId;String amount='',note='';
    final chosen=await showDialog<Map<String,dynamic>>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,refresh)=>AlertDialog(
      title:const Text('Approve fee concession notice'),
      content:SingleChildScrollView(child:SizedBox(width:470,child:Column(mainAxisSize:MainAxisSize.min,children:[
        DropdownButtonFormField<String>(initialValue:billId,isExpanded:true,decoration:const InputDecoration(labelText:'Fee bill'),
          items:[for(final b in bills)DropdownMenuItem(value:b.id,child:Text(b.title+' · '+b.month+' · '+financeMoney(b.remainingMinor),overflow:TextOverflow.ellipsis))],
          onChanged:(v)=>refresh(()=>billId=v)),
        TextField(key:const Key('concession_amount'),keyboardType:const TextInputType.numberWithOptions(decimal:true),
          decoration:const InputDecoration(labelText:'Approved amount (PKR)'),onChanged:(v)=>refresh(()=>amount=v)),
        TextField(maxLength:500,maxLines:3,decoration:const InputDecoration(labelText:'Parent-visible approval details'),onChanged:(v)=>refresh(()=>note=v)),
        const Text('Publishes an immutable approval letter for this bill. It does NOT reduce the payable balance or create a cash receipt. Verify with accounts before applying the concession.'),
      ]))),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),
        FilledButton(onPressed:billId==null||amount.trim().isEmpty||note.trim().length<5?null:()=>Navigator.pop(ctx,{'billId':billId,'amount':amount,'note':note}),child:const Text('Approve & publish'))])));
    if(chosen==null||!_same)return;
    await _client.request('feeConcessionApprove',{'studentId':widget.studentId,'billId':chosen['billId'],
      'amountMinor':financeMinorUnits(chosen['amount'] as String),'note':chosen['note']});
    if(_same)setState(()=>_future=_load());
  });
  Future<void> _print(Map<String,dynamic> row)async=>_run(()async{
    final member=widget.member;
    if(member!=null){
      final noticeId=row['id'] as String;
      final document=await member.concessionDocument(widget.studentId,noticeId);
      final logo=await member.concessionLogo(document);
      final bytes=await FinanceReportPdf.build(concessionPrint(document.row),branding:document.branding,registeredLogo:logo);
      if(!_same)return;
      Future<void> authorizeExport()async{
        final latest=await member.concessionDocument(widget.studentId,noticeId);
        if(!document.matches(latest)||!member.isCurrent)throw StateError('Approval letter or school branding changed. Reopen the letter.');
      }
      await Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>TenantFinanceSession(member:member,
        child:SchoolPrintWizard(bytes:bytes,name:'Fee concession - '+noticeId,beforeExport:authorizeExport))));
      return;
    }
    // Reauthorize the exact notice before exporting, including parent linkage.
    final latest=await _load();
    final selected=latest.firstWhere((r)=>r['id']==row['id'],orElse:()=>throw StateError('Approval notice is unavailable.'));
    RegisteredPrintIdentity? branding;Uint8List? logo;
    if(widget.tenant!=null){final verified=await SchoolTenantScope.verifyOwner(schoolId:widget.tenant!.schoolId);if(verified.uid!=_uid)throw StateError('School session changed.');branding=RegisteredPrintIdentity.fromData(await verified.registeredIdentity());final storage=AdmissionStorage(tenant:verified);try{logo=await storage.downloadSchoolLogoIfPresent();}finally{storage.close();}}
    final bytes=await FinanceReportPdf.build(concessionPrint(selected),branding:branding,registeredLogo:logo);
    if(_same)await Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>SchoolPrintWizard(bytes:bytes,name:'Fee concession - '+selected['id'].toString())));
  });
  @override Widget build(BuildContext context){
    final page=_buildPage(context),member=widget.member;
    return member==null?page:TenantFinanceSession(member:member,child:page);
  }
  Widget _buildPage(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Fee concession approvals'),actions:[
    IconButton(onPressed:_busy?null:()=>setState(()=>_future=_load()),icon:const Icon(Icons.refresh),tooltip:'Refresh approvals'),
  ]),body:Column(children:[
    if(widget.reviewer&&widget.tenant==null&&widget.member==null)Padding(padding:const EdgeInsets.all(10),child:FilledButton.icon(onPressed:_busy?null:_approve,icon:const Icon(Icons.add),label:const Text('Approve concession notice'))),
    if(_busy)const LinearProgressIndicator(),
    if(_error!=null)Text(_error!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
    Expanded(child:FutureBuilder<List<Map<String,dynamic>>>(future:_future,builder:(context,snapshot){
      if(snapshot.connectionState!=ConnectionState.done)return const Center(child:CircularProgressIndicator());
      if(snapshot.hasError)return Center(child:Text(schoolErrorMessage(snapshot.error!)));
      if(!_same)return const Center(child:Text('School session changed.'));
      final rows=snapshot.data!;
      return ListView(padding:const EdgeInsets.all(10),children:[
        const Text('Applied reductions and reversals are shown separately from older notice-only letters. Current fee balances remain authoritative.'),
        if(rows.isEmpty)const Padding(padding:EdgeInsets.all(12),child:Text('No approval notices.')),
        for(final row in rows)Card(child:ListTile(
          title:Text(financeMoney((row['amountMinor'] as num).toInt())+' · '+(row['scope']??'Fee').toString()),
          subtitle:Text('${row['month']} · ${row['noticeKind']=='applied'?'Applied':row['noticeKind']=='reversed'?'Reversed':'Notice only'} · ${row['date']}\n${row['note']}'),
          trailing:IconButton(onPressed:_busy?null:()=>_print(row),icon:const Icon(Icons.picture_as_pdf_outlined),tooltip:'View approval letter'),
        )),
      ]);
    })),
  ]));
}
