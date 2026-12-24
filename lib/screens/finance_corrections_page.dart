import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../data/school_admin_client.dart';
import '../data/school_errors.dart';
import '../data/finance_models.dart';
import '../data/finance_document_reports.dart';
import 'school_print_wizard.dart';
import '../data/school_tenant_scope.dart';
import '../data/school_print_identity.dart';
import '../data/admission_storage.dart';
import 'dart:typed_data';

bool canRequestFinanceCorrection(CashbookEntry row)=>
  row.quickPaymentId.isNotEmpty||const ['fee','salary','recurring_expense','direct_expense'].contains(row.entry.sourceType);

Future<bool> requestFinanceCorrection(BuildContext context,CashbookEntry row,{SchoolTenantScope? tenant})async{
  if(!canRequestFinanceCorrection(row))return false;
  final result=await showDialog<bool>(context:context,barrierDismissible:false,
    builder:(_)=>_CorrectionRequestDialog(row:row,tenant:tenant));
  return result??false;
}
Future<bool> requestQuickPayCorrection(BuildContext context,Map<String,dynamic> receipt,{SchoolTenantScope? tenant})async{
  final id=receipt['receiptId'].toString();
  final row=CashbookEntry(FinanceEntry(id:id,direction:'credit',category:'fee',amountMinor:(receipt['cashMinor'] as num).toInt(),
    postedMonth:receipt['postedMonth'].toString(),sourceId:id,sourceType:'quick_pay',displayName:receipt['studentName'].toString(),
    createdBy:'',method:receipt['method'].toString()),quickPaymentId:id);
  return requestFinanceCorrection(context,row,tenant:tenant);
}
class _CorrectionRequestDialog extends StatefulWidget{
  const _CorrectionRequestDialog({required this.row,this.tenant});
  final SchoolTenantScope? tenant;
  final CashbookEntry row;
  @override State<_CorrectionRequestDialog> createState()=>_CorrectionRequestDialogState();
}
class _CorrectionRequestDialogState extends State<_CorrectionRequestDialog>{
  final _reason=TextEditingController();
  String _kind='recording_error';
  String? _error;
  bool _busy=false;
  @override void dispose(){_reason.dispose();super.dispose();}
  Future<void> _submit()async{
    if(_busy||_reason.text.trim().isEmpty)return;
    final uid=FirebaseAuth.instance.currentUser?.uid;
    if(uid==null||widget.tenant!=null&&(widget.tenant!.uid!=uid||!SchoolTenantScope.financeAuditEnabled||!SchoolTenantScope.financeEnabled))return;
    setState((){_busy=true;_error=null;});
    try{
      await SchoolAdminClient().request('financeCorrectionSubmit',{if(widget.row.quickPaymentId.isNotEmpty)'quickPaymentId':widget.row.quickPaymentId else 'entryId':widget.row.entry.id,'kind':_kind,'reason':_reason.text.trim()},widget.tenant?.schoolId);
      if(mounted&&FirebaseAuth.instance.currentUser?.uid==uid){setState(()=>_busy=false);Navigator.pop(context,true);}
    }catch(e){if(mounted)setState(()=>_error=schoolErrorMessage(e));}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  @override Widget build(BuildContext context)=>PopScope(canPop:!_busy,child:AlertDialog(
    title:const Text('Request financial correction'),
    content:SizedBox(width:460,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      Text(widget.row.entry.displayName,style:Theme.of(context).textTheme.titleMedium),
      Text(widget.row.type+' · '+financeMoney(widget.row.entry.amountMinor)),
      SelectableText('Original reference: '+widget.row.entry.id),
      if(widget.row.quickPaymentId.isNotEmpty)const Text('The entire Quick Pay receipt will be reviewed, including fee allocations and advance changes. The selected entry amount is not necessarily the complete receipt total.'),
      if(widget.row.salaryPaymentId.isNotEmpty)const Text('This request covers the entire linked salary receipt, not just the selected month.'),
      const SizedBox(height:10),
      DropdownButtonFormField<String>(initialValue:_kind,decoration:const InputDecoration(labelText:'Correction type'),items:const [
        DropdownMenuItem(value:'recording_error',child:Text('Incorrect / duplicate recording')),
        DropdownMenuItem(value:'funds_returned',child:Text('Funds actually returned')),
      ],onChanged:_busy?null:(v){if(v!=null)setState(()=>_kind=v);}),
      const SizedBox(height:10),
      TextField(controller:_reason,enabled:!_busy,maxLength:1000,maxLines:3,decoration:const InputDecoration(labelText:'Reason and supporting reference'),onChanged:(_)=>setState((){})),
      const Text('The original record is retained. A full compensating transaction and any affected bill balances are updated only when the owner approves. No money is transferred by this application.'),
      if(_error!=null)Text(_error!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
      if(_busy)const LinearProgressIndicator(),
    ]))),
    actions:[TextButton(onPressed:_busy?null:()=>Navigator.pop(context,false),child:const Text('Cancel')),
      FilledButton(onPressed:_busy||_reason.text.trim().isEmpty?null:_submit,child:const Text('Submit for approval'))],
  ));
}
class FinanceCorrectionsPage extends StatefulWidget{
  const FinanceCorrectionsPage({super.key,required this.role,this.tenant});
  final SchoolTenantScope? tenant;
  final String role;
  @override State<FinanceCorrectionsPage> createState()=>_FinanceCorrectionsPageState();
}
class _FinanceCorrectionsPageState extends State<FinanceCorrectionsPage>{
  final _client=SchoolAdminClient();
  late final _uid=FirebaseAuth.instance.currentUser?.uid;
  final _rows=<Map<String,dynamic>>[];
  String _cursor='',_error='',_query='';
  bool _busy=false,_loaded=false;
  bool get _same=>mounted&&_uid!=null&&FirebaseAuth.instance.currentUser?.uid==_uid&&(widget.tenant==null||widget.role=='owner'&&widget.tenant!.uid==_uid&&SchoolTenantScope.financeEnabled&&SchoolTenantScope.financeAuditEnabled);
  @override void initState(){super.initState();_load(reset:true);}
  Future<void> _load({bool reset=false})async{
    if(_busy||!_same)return;
    setState((){_busy=true;_error='';});
    try{
      final data=await _client.request('financeCorrectionList',{'cursor':reset?'':_cursor},widget.tenant?.schoolId);
      if(!_same)return;
      final rows=(data['rows'] as List).map((r)=>Map<String,dynamic>.from(r as Map)).toList();
      setState((){
        if(reset)_rows.clear();
        _rows.addAll(rows);_cursor=(data['cursor']??'').toString();_loaded=true;
      });
    }catch(e){if(_same)setState((){if(widget.tenant!=null){_rows.clear();_cursor='';_loaded=false;}_error=schoolErrorMessage(e);});}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  Future<void> _review(Map<String,dynamic> r,bool approve)async{
    if(_busy||!_same||widget.role!='owner')return;
    final result=await showDialog<String>(context:context,barrierDismissible:false,
      builder:(_)=>_CorrectionReviewDialog(row:r,approve:approve,tenant:widget.tenant));
    if(result!=null&&_same)await _load(reset:true);
  }
  Future<void> _print(Map<String,dynamic> r)async{
    if(_busy||!_same||r['status']!='approved')return;
    setState(()=>_busy=true);
    try{
      final tenant=widget.tenant;
      RegisteredPrintIdentity? branding;Uint8List? logo;
      if(tenant!=null){final verified=await SchoolTenantScope.verifyOwner(schoolId:tenant.schoolId);if(verified.uid!=_uid)throw StateError('School session changed.');branding=RegisteredPrintIdentity.fromData(await verified.registeredIdentity());final storage=AdmissionStorage(tenant:verified);try{logo=await storage.downloadSchoolLogoIfPresent();}finally{storage.close();}}
      final bytes=await FinanceReportPdf.build(FinancePrintData(
        title:'Financial correction receipt',subtitle:'Correction reference: '+r['id'].toString(),
        intro:'Approved correction. The original transaction remains in the school ledger. This receipt records the compensating entry, not a new payment instruction.',
        metrics:[('Party',(r['displayName']??'').toString()),('Cash reversal amount',financeMoney((r['amountMinor'] as num).toInt())),('Type',(r['kind']??'').toString().replaceAll('_',' ')),('Method',(r['method']??'').toString())],
        headers:const ['Field','Recorded information'],
        rows:[for(final field in ['originalIds','correctionIds','allocatedMinor','advanceUsedMinor','advanceAddedMinor','requestedBy','requestedAt','reason','reviewedBy','reviewedAt','reviewNote'])[field,(r[field] is List?(r[field] as List).join('\n'):field.endsWith('Minor')&&r[field] is num?financeMoney((r[field] as num).toInt()):r[field]?.toString()??'')]],
        note:'Confidential accounts record. Original and compensating entries must be retained for reconciliation. This document does not itself transfer funds.'),branding:branding,registeredLogo:logo);
      if(tenant!=null){final current=await SchoolTenantScope.verifyOwner(schoolId:tenant.schoolId);if(current.uid!=_uid)throw StateError('School session changed.');}
    if(_same)await Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>SchoolPrintWizard(bytes:bytes,name:'Correction receipt - '+r['id'].toString())));
    }catch(e){if(_same)setState(()=>_error=schoolErrorMessage(e));}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  @override Widget build(BuildContext context){
    if(!_same||!['owner','principal'].contains(widget.role))return const Center(child:Text('Finance access required.'));
    final rows=_rows.where((r)=>r.values.join(' ').toLowerCase().contains(_query)).toList()
      ..sort((a,b){final p=(a['status']=='pending'?0:1).compareTo(b['status']=='pending'?0:1);return p==0?(b['requestedAt']??'').toString().compareTo((a['requestedAt']??'').toString()):p;});
    return Column(children:[
      Padding(padding:const EdgeInsets.all(10),child:Row(children:[
        Expanded(child:TextField(decoration:const InputDecoration(prefixIcon:Icon(Icons.search),hintText:'Search loaded corrections'),onChanged:(v)=>setState(()=>_query=v.trim().toLowerCase()))),
        IconButton(tooltip:'Refresh correction register',onPressed:_busy?null:()=>_load(reset:true),icon:const Icon(Icons.refresh)),
      ])),
      const Padding(padding:EdgeInsets.symmetric(horizontal:12),child:Text('Open a transaction in Cashbook to request a correction. Only the owner can approve. Quick Pay receipts can also be selected from their receipt history.')),
      if(_busy)const LinearProgressIndicator(),
      if(_error.isNotEmpty)Text(_error,style:TextStyle(color:Theme.of(context).colorScheme.error)),
      Expanded(child:ListView(children:[
        if(_loaded&&rows.isEmpty)const Padding(padding:EdgeInsets.all(16),child:Text('No matching correction requests.')),
        for(final r in rows)Card(child:ExpansionTile(
          title:Text((r['displayName']??r['id']).toString()+' · '+financeMoney((r['amountMinor'] as num).toInt())+' cash'),
          subtitle:Text((r['sourceType']??'').toString()+' · '+(r['status']??'').toString().toUpperCase()),
          children:[Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
            for(final key in ['id','kind','originalIds','correctionIds','allocatedMinor','advanceUsedMinor','advanceAddedMinor','reason','method','requestedBy','requestedAt','reviewedBy','reviewedAt','reviewNote'])
              if(r[key]!=null)SelectableText(key+': '+(r[key] is List?(r[key] as List).join(', '):key.endsWith('Minor')&&r[key] is num?financeMoney((r[key] as num).toInt()):r[key].toString())),
            const SizedBox(height:8),
            if(r['status']=='pending'&&widget.role=='owner')Wrap(spacing:8,children:[
              OutlinedButton(onPressed:_busy?null:()=>_review(r,false),child:const Text('Reject')),
              FilledButton(onPressed:_busy?null:()=>_review(r,true),child:const Text('Review & approve')),
            ]),
            if(r['status']=='approved')OutlinedButton.icon(onPressed:_busy?null:()=>_print(r),icon:const Icon(Icons.print_outlined),label:const Text('Print correction receipt')),
          ]))],
        )),
        if(_cursor.isNotEmpty)TextButton(onPressed:_busy?null:()=>_load(),child:const Text('Load more records')),
      ])),
    ]);
  }
}
class _CorrectionReviewDialog extends StatefulWidget{
  const _CorrectionReviewDialog({required this.row,required this.approve,this.tenant});
  final SchoolTenantScope? tenant;
  final Map<String,dynamic> row;
  final bool approve;
  @override State<_CorrectionReviewDialog> createState()=>_CorrectionReviewDialogState();
}
class _CorrectionReviewDialogState extends State<_CorrectionReviewDialog>{
  final _note=TextEditingController();
  bool _confirmed=false,_busy=false;
  String? _error;
  @override void dispose(){_note.dispose();super.dispose();}
  Future<void> _save()async{
    if(_busy||_note.text.trim().isEmpty||(widget.approve&&!_confirmed))return;
    setState((){_busy=true;_error=null;});
    final uid=FirebaseAuth.instance.currentUser?.uid;
    try{
      await SchoolAdminClient().request('financeCorrectionReview',{'id':widget.row['id'],'decision':widget.approve?'approve':'reject','note':_note.text.trim(),'confirmed':_confirmed},widget.tenant?.schoolId);
      if(mounted&&FirebaseAuth.instance.currentUser?.uid==uid){setState(()=>_busy=false);Navigator.pop(context,'saved');}
    }catch(e){if(mounted)setState(()=>_error=schoolErrorMessage(e));}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  @override Widget build(BuildContext context)=>PopScope(canPop:!_busy,child:AlertDialog(
    title:Text(widget.approve?'Approve full financial correction':'Reject correction request'),
    content:SizedBox(width:460,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      Text('Amount: '+financeMoney((widget.row['amountMinor'] as num).toInt()),style:Theme.of(context).textTheme.titleMedium),
      Text('Reason: '+widget.row['reason'].toString()),
      if(widget.row['sourceType']=='quick_pay')...[
        Text('Fee allocations to restore: '+financeMoney((widget.row['allocatedMinor'] as num).toInt())),
        Text('Advance to restore: '+financeMoney((widget.row['advanceUsedMinor'] as num).toInt())),
        Text('Advance deposit to undo: '+financeMoney((widget.row['advanceAddedMinor'] as num).toInt())),
        const Text('Only new cash is reversed in the cashbook. Advance-only changes do not create cash movements.'),
      ],
      if(widget.approve)Text('The original '+widget.row['originalDirection'].toString()+' will receive an opposite ledger entry using the original method ('+widget.row['method'].toString()+'). Any related bill will be reopened.'),
      TextField(controller:_note,enabled:!_busy,maxLength:1000,maxLines:3,decoration:const InputDecoration(labelText:'Review note / evidence reference'),onChanged:(_)=>setState((){})),
      if(widget.approve)CheckboxListTile(contentPadding:EdgeInsets.zero,value:_confirmed,onChanged:_busy?null:(v)=>setState(()=>_confirmed=v??false),title:const Text('I verified the original error or actual return of funds by the recorded payment method.')),
      if(_error!=null)Text(_error!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
      if(_busy)const LinearProgressIndicator(),
    ]))),
    actions:[TextButton(onPressed:_busy?null:()=>Navigator.pop(context),child:const Text('Cancel')),
      FilledButton(onPressed:_busy||_note.text.trim().isEmpty||(widget.approve&&!_confirmed)?null:_save,child:Text(widget.approve?'Approve correction':'Reject request'))],
  ));
}
