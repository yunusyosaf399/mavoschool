import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import '../data/tenant_teacher_documents.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import '../data/admission_storage.dart';
import '../data/school_errors.dart';
import '../data/school_user_service.dart';
import 'school_letter_editor.dart';
import 'school_print_wizard.dart';

const employeeDocumentRoles={'teacher','principal','examiner','accountant','clerk','canteen_seller','inventory_manager'};
bool employeeDocumentsAllowed(SchoolUserAccount account)=>account.active&&!account.removed&&
  employeeDocumentRoles.contains(account.role)&&account.staffId.isNotEmpty&&
  (account.role!='teacher'||schoolPermission(account.permissions,'teacher_profile'));

class EmployeeDocumentsPage extends StatefulWidget {
  const EmployeeDocumentsPage({super.key,this.member});
  final TenantTeacherDocuments? member;
  @override State<EmployeeDocumentsPage> createState()=>_EmployeeDocumentsPageState();
}
class _EmployeeDocumentsPageState extends State<EmployeeDocumentsPage>{
  final _uid=FirebaseAuth.instance.currentUser?.uid;
  bool _busy=false;
  String? _error;
  late Future<({String name,String staffNo})> _account=_load();
  bool get _same=>mounted&&_uid!=null&&FirebaseAuth.instance.currentUser?.uid==_uid&&(widget.member?.isCurrent??true);
  Future<({String name,String staffNo})> _load()async{
    final member=widget.member;
    if(member!=null){
      final info=await member.load();
      if(!_same)throw StateError('School account changed.');
      return (name:info.name,staffNo:info.staffId);
    }
    final account=await _loadLegacy();
    return (name:account.name,staffNo:account.staffNo);
  }
  Future<SchoolUserAccount> _loadLegacy()async{
    if(_uid==null)throw StateError('Sign in again.');
    final doc=await FirebaseFirestore.instance.collection('users').doc(_uid).get(const GetOptions(source:Source.server));
    final account=SchoolUserAccount.fromSnapshot(doc);
    if(!employeeDocumentsAllowed(account)||!_same)throw StateError('An active linked employee account with profile access is required.');
    return account;
  }
  Future<void> _act({required bool download})async{
    if(_busy||!_same)return;
    setState((){_busy=true;_error=null;});
    final member=widget.member;
    if(member!=null){
      try{await _tenantAct(member,download:download);}
      catch(e){if(_same)setState(()=>_error=schoolErrorMessage(e));}
      finally{if(mounted)setState(()=>_busy=false);}
      return;
    }
    final storage=AdmissionStorage();
    try{
      final account=await _loadLegacy();
      if(!_same)return;
      if(download){
        final saved=await storage.saveSignedContract(account.staffId);
        if(saved&&_same)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Signed employment contract saved.')));
      }else{
        final bytes=await Navigator.of(context).push<Uint8List>(MaterialPageRoute(builder:(_)=>SchoolLetterEditor(
          title:'Employee resignation letter',urduTitle:'استعفیٰ',employeeSigned:true,
          fields:{'Employee name':account.name,'Employee number':account.staffNo,'Designation':'','Last working day':'','Reference':''})));
        if(bytes!=null&&_same)await Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>SchoolPrintWizard(bytes:bytes,name:'Employee resignation letter')));
      }
    }catch(e){if(_same)setState(()=>_error=schoolErrorMessage(e));}
    finally{storage.close();if(mounted)setState(()=>_busy=false);}
  }
  Future<void> _tenantAct(TenantTeacherDocuments member,{required bool download})async{
    final identity=await member.load();
    if(!_same)return;
    if(download){
      final bytes=await member.signedContract(identity);
      await member.verify(identity,contract:true);
      if(!_same)return;
      final saved=await FilePicker.platform.saveFile(dialogTitle:'Save signed employment contract',fileName:'signed-employment-contract.pdf',bytes:bytes);
      if(saved!=null&&_same)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Signed employment contract saved.')));
      return;
    }
    final logo=await member.logo(identity);
    if(!_same)return;
    Future<void> verify()=>member.verify(identity,contract:false);
    final bytes=await Navigator.of(context).push<Uint8List>(MaterialPageRoute(builder:(_)=>_TeacherDocumentSession(member:member,child:SchoolLetterEditor(
      title:'Employee resignation letter',urduTitle:'استعفیٰ',employeeSigned:true,branding:identity.branding,registeredLogo:logo,beforeGenerate:verify,
      fields:{'Employee name':identity.name,'Employee number':identity.staffId,'Designation':identity.designation,'Last working day':'','Reference':''}))));
    if(bytes==null||!_same)return;
    await verify();
    if(_same)await Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>_TeacherDocumentSession(member:member,
      child:SchoolPrintWizard(bytes:bytes,name:'Employee resignation letter',beforeExport:verify))));
  }
  @override Widget build(BuildContext context){
    final member=widget.member;
    final page=_buildPage(context);
    return member==null?page:_TeacherDocumentSession(member:member,child:page);
  }
  Widget _buildPage(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('My employment documents')),
    body:FutureBuilder<({String name,String staffNo})>(future:_account,builder:(context,snapshot){
      if(snapshot.connectionState==ConnectionState.waiting)return const Center(child:CircularProgressIndicator());
      if(snapshot.hasError)return Center(child:Padding(padding:const EdgeInsets.all(20),child:Column(mainAxisSize:MainAxisSize.min,children:[
        Text(schoolErrorMessage(snapshot.error!)),TextButton(onPressed:()=>setState(()=>_account=_load()),child:const Text('Retry')),
      ])));
      return ListView(padding:const EdgeInsets.all(16),children:[
        ListTile(title:Text(snapshot.data!.name),subtitle:Text(snapshot.data!.staffNo),leading:const Icon(Icons.person_outline)),
        if(_busy)const LinearProgressIndicator(),
        if(_error!=null)Text(_error!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
        Card(child:ListTile(leading:const Icon(Icons.download),title:const Text('Download my signed employment contract'),
          subtitle:const Text('Save the PDF uploaded by the school owner.'),onTap:_busy?null:()=>_act(download:true))),
        Card(child:ListTile(leading:const Icon(Icons.edit_outlined),title:const Text('Write my resignation letter'),
          subtitle:const Text('Prepare, download, print and sign for submission to the school office. This does not resign or change your account automatically.'),onTap:_busy?null:()=>_act(download:false))),
      ]);
    }));
}

class _TeacherDocumentSession extends StatefulWidget {
  const _TeacherDocumentSession({required this.member,required this.child});
  final TenantTeacherDocuments member;
  final Widget child;
  @override State<_TeacherDocumentSession> createState()=>_TeacherDocumentSessionState();
}
class _TeacherDocumentSessionState extends State<_TeacherDocumentSession>{
  late final _auth=FirebaseAuth.instance.authStateChanges();
  @override Widget build(BuildContext context)=>StreamBuilder<User?>(stream:_auth,builder:(context,snapshot){
    if(snapshot.connectionState==ConnectionState.waiting)return const Scaffold(body:Center(child:CircularProgressIndicator()));
    if(snapshot.hasError||snapshot.data?.uid!=widget.member.accountUid||!widget.member.isCurrent)return const Scaffold(body:Center(child:Text('School account changed.')));
    return widget.child;
  });
}
