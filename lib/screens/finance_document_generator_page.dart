import 'dart:typed_data';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import '../data/finance_document_reports.dart';
import '../data/student_documents_repository.dart';
import '../data/school_errors.dart';
import 'cashbook_page.dart';
import 'fee_adjustments_page.dart';
import 'school_print_wizard.dart';
import 'school_letter_editor.dart';
import '../data/school_tenant_scope.dart';

class FinanceDocumentGeneratorPage extends StatefulWidget{
  const FinanceDocumentGeneratorPage({super.key,required this.role,required this.folders,this.initialGenerator='',this.tenant});
  final SchoolTenantScope? tenant;
  final String role,initialGenerator;
  final Future<List<StudentDocumentFolder>> folders;
  @override State<FinanceDocumentGeneratorPage> createState()=>_FinanceDocumentGeneratorPageState();
}
class _FinanceDocumentGeneratorPageState extends State<FinanceDocumentGeneratorPage>{
  final _uid=FirebaseAuth.instance.currentUser?.uid;
  bool _busy=false;String? _error;
  late String _selected=widget.initialGenerator;
  bool get _same=>mounted&&_uid!=null&&FirebaseAuth.instance.currentUser?.uid==_uid;
  Future<StudentDocumentFolder?> _pick()async{
    final all=(await widget.folders).where((s)=>s.status!='draft').toList();
    if(!_same)return null;
    String q='';
    return showDialog<StudentDocumentFolder>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,refresh)=>AlertDialog(
      title:const Text('Choose student'),content:SizedBox(width:480,height:360,child:Column(children:[
        TextField(decoration:const InputDecoration(prefixIcon:Icon(Icons.search),hintText:'Name, admission or class'),onChanged:(v)=>refresh(()=>q=v)),
        Expanded(child:ListView(children:[for(final s in all.where((s)=>s.matches(q)))ListTile(dense:true,title:Text(s.name),subtitle:Text(s.registrationNo+' · '+s.classLabel),onTap:()=>Navigator.pop(ctx,s))])),
      ])),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel'))])));
  }
  Future<void> _open(String kind)async{
    if(_busy||!_same||!canManageStudentDocuments(widget.role))return;
    setState((){_busy=true;_error=null;});
    try{
      if(widget.tenant!=null&&!['cashbook','salary','concession'].contains(kind))throw StateError('This document is not connected yet.');
      if(kind=='cashbook'||kind=='salary'){
        await Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>CashbookPage(role:widget.role,salaryOnly:kind=='salary',tenant:widget.tenant)));
        return;
      }
      FinancePrintData report;
      if(kind=='annual'){
        final now=DateTime.now().toUtc().add(const Duration(hours:5)).year;
        final year=await showDialog<int>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Financial year (calendar year)'),
          content:SizedBox(width:360,height:300,child:ListView(children:[for(var y=now;y>=2000;y--)ListTile(title:Text('$y'),onTap:()=>Navigator.pop(ctx,y))])),
          actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel'))]));
        if(year==null||!_same)return;
        report=annualPrint(await FinanceDocumentRepository().ledger(year:year),year);
      }else{
        final student=await _pick();if(student==null||!_same)return;
        if(kind=='concession'){
          await Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>Scaffold(appBar:AppBar(title:const Text('Fee adjustments & approval letters')),body:FeeAdjustmentsPage(role:widget.role,studentId:student.id,tenant:widget.tenant))));
          return;
        }
        final statement=await FinanceDocumentRepository().student(student.id);
        if(kind=='reminder'&&statement.due<=0)throw StateError('No outstanding fees or inventory purchase dues in the selected records.');
        report=studentFinancePrint(statement,reminder:kind=='reminder');
      }
      if(!_same)return;
      final bytes=await Navigator.of(context).push<Uint8List>(MaterialPageRoute(builder:(_)=>SchoolLetterEditor(title:report.title,urduTitle:switch(kind){'annual'=>'سالانہ مالیاتی گوشوارہ','reminder'=>'بقایا فیس کی یاد دہانی',_=>'مالی واجبات کا گوشوارہ'},finance:report)));
      if(bytes!=null&&_same)await Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>SchoolPrintWizard(bytes:bytes,name:report.title)));
    }catch(e){if(_same)setState(()=>_error=schoolErrorMessage(e));}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  @override Widget build(BuildContext context)=>ListView(padding:const EdgeInsets.all(12),children:[
    Text('Finance & accounts',style:Theme.of(context).textTheme.titleSmall),
    const Text('Generate documents from saved financial records. No new payment is recorded.'),
    if(_busy)const LinearProgressIndicator(),
    if(_error!=null)Text(_error!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
    for(final item in const [
      ('salary','Salary payment slips','Office and staff copies · actual salary payment',Icons.payments_outlined),
      ('reminder','Outstanding fee reminder','Professional parent letter with outstanding fee details',Icons.mail_outline),
      ('clearance','Student financial clearance statement','Fees, payments, inventory purchase dues and advance balance',Icons.fact_check_outlined),
      ('annual','Annual financial statement','Calendar-year cash receipts and payments',Icons.analytics_outlined),
      ('cashbook','Cashbook & transaction ledger','Search transactions and print matching entries',Icons.account_balance_wallet_outlined),
      ('concession','Fee concession approval letters','Request fee reductions and print approved letters for linked parents',Icons.description_outlined),
    ])if(widget.tenant==null||item.$1=='cashbook'&&SchoolTenantScope.cashbookEnabled||item.$1=='salary'&&SchoolTenantScope.cashbookEnabled&&SchoolTenantScope.salaryEnabled||item.$1=='concession'&&SchoolTenantScope.feeAdjustmentsEnabled)Card(child:Column(children:[
      ListTile(dense:true,leading:Icon(item.$4),title:Text(item.$2,style:const TextStyle(fontWeight:FontWeight.w700)),subtitle:Text(item.$3),
        trailing:Icon(_selected==item.$1?Icons.expand_less:Icons.expand_more),onTap:_busy?null:()=>setState(()=>_selected=_selected==item.$1?'':item.$1)),
      if(_selected==item.$1)Padding(padding:const EdgeInsets.fromLTRB(12,0,12,8),child:Align(alignment:Alignment.centerLeft,
        child:FilledButton.tonalIcon(onPressed:_busy?null:()=>_open(item.$1),icon:const Icon(Icons.picture_as_pdf_outlined,size:18),
          label:Text(item.$1=='annual'?'Select year':item.$1=='salary'||item.$1=='cashbook'?'Open register':'Select student')))),
    ])),
  ]);
}
