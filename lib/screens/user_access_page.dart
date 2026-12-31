import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import '../data/school_user_service.dart';
import '../data/school_tenant_scope.dart';
import '../data/school_errors.dart';
import '../data/school_admin_client.dart';

class UserAccessPage extends StatefulWidget {
  const UserAccessPage({super.key,required this.account,this.tenant});
  final SchoolTenantScope? tenant;
  final SchoolUserAccount account;
  @override
  State<UserAccessPage> createState()=>_UserAccessPageState();
}
class _UserAccessPageState extends State<UserAccessPage> {
  late final _account=widget.account;
  late final _permissions={..._account.permissions};
  late final _children=_account.linkedStudentIds.toSet();
  late final _service=SchoolUserService(tenant:widget.tenant);
  bool _busy=false;
  String? _error;
  Future<void> _run(Future<void> Function() work,{bool close=true}) async {
    if(_busy)return;
    setState((){_busy=true;_error=null;});
    try {
      await work();
      if(mounted && close){
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Account updated.')));
        Navigator.pop(context);
      }
    }catch(error){if(mounted)setState(()=>_error=schoolErrorMessage(error));}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  Future<void> _selectChildren() async {
    await _run(()async{
      final docs=await (widget.tenant?.collection('students')??FirebaseFirestore.instance.collection('students')).get(const GetOptions(source:Source.server));
      if(!mounted)return;
      final options=docs.docs.where((d)=>d.data()['status']!='draft').map((d)=>
        (id:d.id,name:(d.data()['fullName']??d.id).toString(),classId:(d.data()['classId']??'').toString())).toList()
        ..sort((a,b)=>a.name.compareTo(b.name));
      final selected=await showDialog<Set<String>>(context:context,builder:(_)=>_ChildPicker(
        options:options,initial:_children));
      if(selected!=null && mounted)setState(()=>_children..clear()..addAll(selected));
    },close:false);
  }
  Future<void> _linkStaff()async{
    await _run(()async{
      final rows=await FirebaseFirestore.instance.collection('staff').where('active',isEqualTo:true).get(const GetOptions(source:Source.server));
      final email=_account.email.trim().toLowerCase();
      final matches=rows.docs.where((row)=>row.data()['roleType']!='teacher'&&email.isNotEmpty&&
        [row.data()['email'],row.data()['alternateEmail']].any((v)=>v is String&&v.trim().toLowerCase()==email)).toList();
      if(!mounted)return;
      if(matches.isEmpty)throw StateError('No active non-teaching staff profile has this account email. Update the staff record first.');
      final selected=await showDialog<String>(useRootNavigator:widget.tenant==null,context:context,builder:(ctx)=>AlertDialog(title:const Text('Link staff profile'),
        content:SizedBox(width:460,child:Column(mainAxisSize:MainAxisSize.min,children:[
          const Text('Verify the staff identity. This enables private leave requests. Existing links cannot be silently replaced.'),
          for(final row in matches)ListTile(title:Text((row.data()['fullName']??row.id).toString()),
            subtitle:Text((row.data()['staffNo']??'').toString()),onTap:()=>Navigator.pop(ctx,row.id)),
        ])),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel'))]));
      if(selected==null||!mounted)return;
      await SchoolAdminClient().request('staffLinkAccount',{'userId':_account.uid,'staffId':selected});
      if(mounted){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Staff profile linked. Staff can now request leave.')));Navigator.pop(context);}
    },close:false);
  }
  Future<void> _remove(bool deleteAuth)async{
    final ok=await showDialog<bool>(useRootNavigator:widget.tenant==null,context:context,builder:(context)=>AlertDialog(
      title:Text(deleteAuth?'Delete sign-in account permanently?':'Remove school access?'),
      content:Text(deleteAuth?'School access is removed first. Firebase Authentication deletion requires the deployed backend. Student, staff, financial and historical records are preserved.':'This account can no longer access the school portal. Its historical records are retained. Use Suspend for a temporary restriction.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(context,false),child:const Text('Cancel')),
        FilledButton(onPressed:()=>Navigator.pop(context,true),child:Text(deleteAuth?'Delete sign-in':'Remove access'))]));
    if(ok==true && mounted)await _run(()=>_service.removeAccount(_account,deleteAuthentication:deleteAuth));
  }
  Future<void> _contract() async {
    await _run(()async{
      final tenant=widget.tenant;
      if(tenant!=null){
        void checkSession(){
          if(FirebaseAuth.instance.currentUser?.uid!=tenant.uid)throw StateError('School account changed.');
        }
        checkSession();
        final client=SchoolAdminClient(),target={'userId':_account.uid,'staffId':_account.staffId};
        final record=await client.request('directoryReadStaffContract',target,tenant.schoolId);
        checkSession();
        if(!mounted)return;
        final revision=record['revision'],raw=record['contract'];
        if(record['staffId']!=_account.staffId||!record.containsKey('revision')||
            revision!=null&&(revision is! String||!RegExp(r'^[a-f0-9]{64}$').hasMatch(revision))||raw is! Map){
          throw StateError('Invalid employment contract response. Refresh and retry.');
        }
        final data=Map<String,dynamic>.from(raw);
        final result=await showDialog<Map<String,String>>(useRootNavigator:false,context:context,builder:(_)=>_ContractEditor(data:data));
        if(result==null||!mounted)return;
        checkSession();
        final saved=await client.request('directorySaveStaffContract',{...target,'expectedRevision':revision,'fields':result},tenant.schoolId);
        checkSession();
        if(saved['staffId']!=_account.staffId||saved['revision'] is! String)throw StateError('Contract save could not be confirmed. Reopen the editor.');
        if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Employment contract saved.')));
        return;
      }
      final ref=FirebaseFirestore.instance.collection('staff_contracts').doc(_account.staffId);
      final data=(await ref.get(const GetOptions(source:Source.server))).data()??{};
      if(!mounted)return;
      final result=await showDialog<Map<String,String>>(context:context,builder:(_)=>_ContractEditor(data:data));
      if(result!=null)await ref.set({...result,'updatedAt':FieldValue.serverTimestamp()});
    },close:false);
  }
  @override
  Widget build(BuildContext context) {
    final labels=<String,String>{...?schoolPermissionLabels[_account.role],
      if(widget.tenant!=null&&['canteen_seller','inventory_manager'].contains(_account.role))'inventory_access':'Canteen and stationery inventory access',
    };
    return Scaffold(appBar:AppBar(title:const Text('Account & permissions')),
      body:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:760),child:ListView(
        padding:const EdgeInsets.all(16),children:[
          ListTile(leading:const CircleAvatar(child:Icon(Icons.person_outline)),
            title:Text(_account.name),subtitle:Text('${schoolRoles[_account.role]??_account.role} • ${_account.email}')),
          Text(_account.removed?'Removed':_account.active?'Active':'Suspended',
            style:Theme.of(context).textTheme.titleMedium),
          if(_busy)const LinearProgressIndicator(),
          if(!_account.removed)...[
            SwitchListTile(title:const Text('Account active'),subtitle:const Text('Turn off to suspend access temporarily.'),
              value:_account.active,onChanged:_busy?null:(v)=>_run(()=>_service.setActive(_account,v))),
            const Divider(),
            Text('Feature permissions',style:Theme.of(context).textTheme.titleLarge),
            const Text('Permissions can restrict this role; they cannot grant owner or unrelated account access.'),
            if(_account.role=='it_admin') const Text('Development mode allows testing. Production mode permanently disables bulk reset and direct operational access; active IT accounts can browse permitted data and request approved corrections. Bulk reset is off unless explicitly granted.'),
            if(labels.isEmpty)const Text('This role has a fixed permission set.'),
            for(final entry in labels.entries) SwitchListTile(
              title:Text(entry.value),value:entry.key=='it_reset'||entry.key=='inventory_access'||(widget.tenant!=null&&['teacher_profile','teacher_analytics','teacher_academics','teacher_syllabus'].contains(entry.key))?_permissions[entry.key]==true:schoolPermission(_permissions,entry.key),
              onChanged:_busy?null:(v)=>setState(()=>_permissions[entry.key]=v)),
            if(_account.role=='parent')...[
              const Divider(),
              Text('Linked children (${_children.length})',style:Theme.of(context).textTheme.titleMedium),
              const Text('Only link children whose guardian identity has been verified by the school.'),
              for(final id in _children)ListTile(title:Text(id),trailing:IconButton(tooltip:'Unlink child',
                onPressed:_busy?null:()=>setState(()=>_children.remove(id)),icon:const Icon(Icons.link_off))),
              OutlinedButton.icon(onPressed:_busy?null:_selectChildren,icon:const Icon(Icons.family_restroom),label:const Text('Select linked children')),
            ],
            if(widget.tenant==null&&_account.role!='parent'&&_account.role!='teacher'&&_account.role!='owner'&&_account.active&&_account.staffId.isEmpty)
              OutlinedButton.icon(onPressed:_busy?null:_linkStaff,icon:const Icon(Icons.link),label:const Text('Link staff profile for leave')),
            if(_account.staffId.isNotEmpty)Text('Linked staff: ${_account.staffNo.isEmpty?_account.staffId:_account.staffNo}'),
            if(_account.role=='teacher' && _account.staffId.isNotEmpty)
              OutlinedButton.icon(onPressed:_busy?null:_contract,icon:const Icon(Icons.description_outlined),label:const Text('Edit employment contract')),
            FilledButton(onPressed:_busy?null:()=>_run(()=>_service.saveAccess(_account,_permissions,_children.toList())),
              child:const Text('Save permissions & links')),
            const Divider(),
            OutlinedButton(onPressed:_busy?null:()=>_remove(false),child:const Text('Remove school access')),
          ],
          if(widget.tenant==null)OutlinedButton(onPressed:_busy?null:()=>_remove(true),child:const Text('Delete Firebase sign-in account')),
          if(_error!=null)Text(_error!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
        ]))));
  }
}
typedef _ChildOption=({String id,String name,String classId});
class _ChildPicker extends StatefulWidget {
  const _ChildPicker({required this.options,required this.initial});
  final List<_ChildOption> options;
  final Set<String> initial;
  @override
  State<_ChildPicker> createState()=>_ChildPickerState();
}
class _ChildPickerState extends State<_ChildPicker>{
  late final _selected={...widget.initial};
  String _query='';
  @override
  Widget build(BuildContext context)=>AlertDialog(title:const Text('Select children'),
    content:SizedBox(width:560,height:400,child:Column(children:[
      TextField(decoration:const InputDecoration(prefixIcon:Icon(Icons.search),hintText:'Search name or admission number'),
        onChanged:(v)=>setState(()=>_query=v.toLowerCase())),
      Expanded(child:ListView(children:[
        for(final c in widget.options.where((c)=>'${c.name} ${c.id}'.toLowerCase().contains(_query)))
          CheckboxListTile(value:_selected.contains(c.id),title:Text(c.name),subtitle:Text('${c.id} • ${c.classId}'),
            onChanged:(v)=>setState((){if(v==true){_selected.add(c.id);}else{_selected.remove(c.id);}})),
      ])),
    ])),actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancel')),
      FilledButton(onPressed:_selected.length>50?null:()=>Navigator.pop(context,_selected),child:Text('Link ${_selected.length} children'))]);
}
class _ContractEditor extends StatefulWidget {
  const _ContractEditor({required this.data});
  final Map<String,dynamic> data;
  @override
  State<_ContractEditor> createState()=>_ContractEditorState();
}
class _ContractEditorState extends State<_ContractEditor>{
  final _form=GlobalKey<FormState>();
  late final _fields={for(final k in ['type','startDate','endDate','details'])
    k:TextEditingController(text:widget.data[k]?.toString()??'')};
  @override
  void dispose(){for(final c in _fields.values){c.dispose();}super.dispose();}
  @override
  Widget build(BuildContext context)=>AlertDialog(scrollable:true,title:const Text('Employment contract'),
    content:SizedBox(width:500,child:Form(key:_form,child:Column(mainAxisSize:MainAxisSize.min,children:[
      TextFormField(controller:_fields['type'],maxLength:80,decoration:const InputDecoration(labelText:'Contract type')),
      for(final field in ['startDate','endDate']) Padding(padding:const EdgeInsets.only(top:10),child:TextFormField(
        controller:_fields[field],decoration:InputDecoration(labelText:field=='startDate'?'Start date (YYYY-MM-DD)':'End date (YYYY-MM-DD, optional)'),
        validator:(v)=>v!=null&&v.trim().isNotEmpty&&DateTime.tryParse(v.trim())==null?'Enter a valid date':null)),
      TextFormField(controller:_fields['details'],maxLength:2000,maxLines:5,decoration:const InputDecoration(labelText:'Contract terms / details')),
    ]))),actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancel')),
      FilledButton(onPressed:(){if(_form.currentState!.validate())Navigator.pop(context,{for(final e in _fields.entries)e.key:e.value.text.trim()});},
        child:const Text('Save contract'))]);
}
