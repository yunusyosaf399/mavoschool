import 'dart:typed_data';
import 'dart:async';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import '../data/authorization_storage.dart';
import '../data/school_tenant_scope.dart';

class AuthorizationSettingsPage extends StatefulWidget {
  const AuthorizationSettingsPage({super.key,this.tenant});
  final SchoolTenantScope? tenant;
  @override State<AuthorizationSettingsPage> createState()=>_AuthorizationSettingsPageState();
}
class _AuthorizationSettingsPageState extends State<AuthorizationSettingsPage>{
  late final _storage=AuthorizationStorage(tenant:widget.tenant);
  List<AuthorizationImage> _items=[];
  bool _busy=true;
  String? _error;
  @override void initState(){super.initState();_reload();}
  @override void dispose(){_storage.close();super.dispose();}
  Future<void> _reload()async{
    if(!mounted)return;
    setState((){_busy=true;_error=null;});
    try{final items=await _storage.list();if(mounted)setState(()=>_items=items);}
    catch(e){if(mounted)setState(()=>_error=e.toString());}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  Future<void> _edit(String kind,int slot,AuthorizationImage? old)async{
    final name=TextEditingController(text:old?.name??'');
    String role=old?.role??(kind=='badge'?'School seal':slot==4?'Controller of Examination':'Principal');
    bool approved=false;
    final result=await showDialog<({String name,String role})>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,change)=>AlertDialog(
      title:Text(old==null?'Add '+kind:'Replace '+kind),
      content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
        TextField(controller:name,maxLength:80,decoration:const InputDecoration(labelText:'Authorized name / seal title'),onChanged:(_)=>change((){})),
        DropdownButtonFormField<String>(initialValue:role,decoration:const InputDecoration(labelText:'Designation / type'),
          items:[for(final item in authorizationRoles.where((r)=>kind=='badge'||r!='School seal'))DropdownMenuItem(value:item,child:Text(item))],
          onChanged:(v){if(v!=null)change(()=>role=v);}),
        CheckboxListTile(contentPadding:EdgeInsets.zero,value:approved,onChanged:(v)=>change(()=>approved=v??false),
          title:const Text('I have permission to store and apply this authorized image.')),
        const Text('PNG only, up to 10 MB and 4096 × 4096 pixels. Large images are optimized for printing. A transparent background is recommended.'),
      ])),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),
        FilledButton(onPressed:approved&&name.text.trim().isNotEmpty?()=>Navigator.pop(ctx,(name:name.text.trim(),role:role)):null,child:const Text('Choose PNG'))],
    )));
    name.dispose();
    if(result==null||!mounted)return;
    setState((){_busy=true;_error=null;});
    try{
      final png=await _storage.pickPng();
      if(png!=null&&mounted)await _storage.upload(kind,slot,result.name,result.role,png,expectedVersion:old?.version??'');
      if(mounted)await _reload();
    }catch(e){if(mounted)setState(()=>_error=e.toString());}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  Future<void> _delete(AuthorizationImage item)async{
    final yes=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Delete authorization image?'),content:Text(item.label+'\nPreviously exported PDFs will not change.'+(widget.tenant==null?'':' The private object is retained pending secure cleanup.')),actions:[
      TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Delete'))]));
    if(yes!=true||!mounted)return;
    setState((){_busy=true;_error=null;});
    try{await _storage.remove(item);if(mounted)await _reload();}
    catch(e){if(mounted)setState(()=>_error=e.toString());}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  Future<void> _view(AuthorizationImage item)async{
    try{
      final image=await _storage.download(item);
      if(!mounted||!_storage.allowed)return;
      await showDialog<void>(context:context,builder:(ctx)=>AlertDialog(title:Text(item.label),content:Image.memory(image,width:240,height:120,fit:BoxFit.contain),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Close'))]));
      await MemoryImage(image).evict();
    }catch(e){if(mounted)setState(()=>_error=e.toString());}
  }
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Authorized signatures & seals'),actions:[IconButton(onPressed:_busy?null:_reload,icon:const Icon(Icons.refresh))]),
    body:!_storage.allowed?const Center(child:Text('Owner access required.')):ListView(padding:const EdgeInsets.all(16),children:[
      const Text('Private school authorization library. Up to four signatures and three badges / stamps. Only the owner can apply these images. They are visual electronic signatures, not cryptographic PDF signatures.'),
      if(_busy)const LinearProgressIndicator(),
      if(_error!=null)Text(_error!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
      for(final kind in ['signature','badge'])...[
        Padding(padding:const EdgeInsets.only(top:16,bottom:6),child:Text(kind=='signature'?'Authorized signatures':'School badges / seals',style:Theme.of(context).textTheme.titleMedium)),
        for(var slot=1;slot<=(kind=='signature'?4:3);slot++)_slot(kind,slot),
      ],
    ]));
  Widget _slot(String kind,int slot){
    final item=_items.where((e)=>e.kind==kind&&e.slot==slot).firstOrNull;
    return Card(child:ListTile(
      leading:Icon(kind=='signature'?Icons.draw_outlined:Icons.verified_outlined),
      title:Text(item?.label??'Slot '+slot.toString()+' — empty'),
      subtitle:Text(item==null?'Add an authorized PNG':'Stored privately in R2'),
      onTap:_busy||item==null?null:()=>_view(item),
      trailing:Wrap(children:[
        IconButton(tooltip:item==null?'Add':'Replace',onPressed:_busy?null:()=>_edit(kind,slot,item),icon:Icon(item==null?Icons.add:Icons.edit_outlined)),
        if(item!=null)IconButton(tooltip:'Delete',onPressed:_busy?null:()=>_delete(item),icon:const Icon(Icons.delete_outline)),
      ]),
    ));
  }
}
/// Returns null when cancelled. Empty authorization means manual signature.
/// Never implicitly select a stored signature or seal.
Future<AppliedAuthorization?> chooseDocumentAuthorization(BuildContext context,{String title='Sign document',bool allowBadge=true,String? signatureRole,SchoolTenantScope? tenant})async{
  bool allowed()=>tenant==null?AuthorizationStorage.canApply:FirebaseAuth.instance.currentUser?.uid==tenant.uid;
  if(!allowed())return const AppliedAuthorization();
  final mode=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
    title:Text(title),content:Text(allowBadge?'Leave the signature and stamp blank for handwritten signing, or explicitly apply owner-authorized images.':'Choose a handwritten or owner-authorized electronic signature. Existing DMC certificate and winner badges remain unchanged.'),
    actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),
      OutlinedButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Sign manually')),
      FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Sign electronically'))]));
  if(mode==null)return null;
  if(!mode)return const AppliedAuthorization();
  if(!context.mounted||!allowed())return null;
  final storage=AuthorizationStorage(tenant:tenant);
  try{
    return await showDialog<AppliedAuthorization>(context:context,builder:(_)=>_AuthorizationPicker(storage:storage,allowBadge:allowBadge,signatureRole:signatureRole));
  }finally{storage.close();}
}

class _AuthorizationPicker extends StatefulWidget{
  const _AuthorizationPicker({required this.storage,required this.allowBadge,this.signatureRole});
  final AuthorizationStorage storage;
  final bool allowBadge;
  final String? signatureRole;
  @override State<_AuthorizationPicker> createState()=>_AuthorizationPickerState();
}
class _AuthorizationPickerState extends State<_AuthorizationPicker>{
  late Future<List<AuthorizationImage>> _future;
  final _images=<AuthorizationImage,Uint8List>{};
  final _failures=<AuthorizationImage,String>{};
  late final StreamSubscription<User?> _session;
  AuthorizationImage? _signature,_badge;
  bool _approved=false,_busy=false;
  String? _error;
  @override void initState(){
    super.initState();
    _session=FirebaseAuth.instance.authStateChanges().listen((user){
      if(mounted&&!widget.storage.allowed)Navigator.of(context).pop();
    });
    _future=_load();
  }
  void _evict(){
    for(final bytes in _images.values)unawaited(MemoryImage(bytes).evict());
    _images.clear();
  }
  @override void dispose(){
    unawaited(_session.cancel());
    _evict();
    super.dispose();
  }
  Future<List<AuthorizationImage>> _load()async{
    final items=(await widget.storage.list()).where((i)=>(i.kind=='signature'&&(widget.signatureRole==null||i.role==widget.signatureRole))||(widget.allowBadge&&i.kind=='badge')).toList();
    // Fetch only the images eligible for this document; never persist them to disk.
    // Sequential fetching limits memory and simultaneous private R2 requests.
    for(final item in items){
      if(!mounted)break;
      try{
        final bytes=await widget.storage.download(item);
        if(!mounted||!widget.storage.allowed)break;
        setState(()=>_images[item]=bytes);
      }catch(e){if(mounted)setState(()=>_failures[item]=e.toString());}
    }
    return items;
  }
  void _retry(){
    if(_busy)return;
    setState((){
      _evict();_failures.clear();_signature=null;_badge=null;_approved=false;_error=null;
      _future=_load();
    });
  }
  bool get _ready=>!_busy&&_approved&&(_signature!=null||_badge!=null)&&widget.storage.allowed;
  Future<void> _apply()async{
    if(!_ready)return;
    setState((){_busy=true;_error=null;});
    try{
      final signature=_signature,badge=widget.allowBadge?_badge:null;
      // Recheck the exact selected R2 version on apply. A replaced or deleted
      // image must be selected again, rather than using a stale preview.
      final sign=signature==null?null:await widget.storage.download(signature);
      final seal=badge==null?null:await widget.storage.download(badge);
      if(!mounted||!widget.storage.allowed)return;
      Navigator.pop(context,AppliedAuthorization(signature:signature,signatureBytes:sign,badge:badge,badgeBytes:seal));
    }catch(e){if(mounted)setState(()=>_error=e.toString());}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  Widget _section(String kind,List<AuthorizationImage> items){
    final selected=kind=='signature'?_signature:_badge;
    void choose(AuthorizationImage? item){
      setState((){if(kind=='signature'){_signature=item;}else{_badge=item;}_approved=false;});
    }
    final options=items.where((i)=>i.kind==kind).toList();
    return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      Text(kind=='signature'?'Select signature':'Select badge / school seal',style:Theme.of(context).textTheme.titleSmall),
      ListTile(dense:true,selected:selected==null,leading:Icon(selected==null?Icons.radio_button_checked:Icons.radio_button_unchecked),
        title:Text(kind=='signature'?'None / handwritten':'None / manual stamp'),onTap:_busy?null:()=>choose(null)),
      if(options.isEmpty)const Padding(padding:EdgeInsets.all(8),child:Text('No saved images in this category.')),
      for(final item in options)Card(
        color:selected==item?Theme.of(context).colorScheme.secondaryContainer:null,
        child:ListTile(
          enabled:!_busy&&_images.containsKey(item),
          selected:selected==item,
          contentPadding:const EdgeInsets.all(8),
          leading:Icon(selected==item?Icons.radio_button_checked:Icons.radio_button_unchecked),
          title:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Container(height:76,width:double.infinity,padding:const EdgeInsets.all(5),
              decoration:BoxDecoration(color:Colors.white,border:Border.all(color:Colors.grey.shade300),borderRadius:BorderRadius.circular(6)),
              child:_images[item]==null?Center(child:Text(_failures.containsKey(item)?'Preview unavailable':'Loading…',style:const TextStyle(color:Colors.black87))):
                Image.memory(_images[item]!,fit:BoxFit.contain,errorBuilder:(_,error,stack)=>const Center(child:Text('Invalid image',style:TextStyle(color:Colors.black87))))),
            const SizedBox(height:5),
            Text(item.name,style:const TextStyle(fontWeight:FontWeight.w600)),
          ]),
          subtitle:Text(item.role),
          onTap:_busy||!_images.containsKey(item)?null:()=>choose(item),
        ),
      ),
    ]);
  }
  @override Widget build(BuildContext context)=>AlertDialog(
    title:Text(widget.allowBadge?'Select authorized images':'Select '+(widget.signatureRole??'DMC')+' signature'),
    content:SizedBox(width:460,child:FutureBuilder<List<AuthorizationImage>>(
      future:_future,builder:(context,snapshot){
        if(!widget.storage.allowed)return const Text('Owner authorization is no longer available.');
        if(snapshot.connectionState!=ConnectionState.done)return const SizedBox(height:100,child:Center(child:CircularProgressIndicator()));
        if(snapshot.hasError)return Column(mainAxisSize:MainAxisSize.min,children:[Text(snapshot.error.toString()),TextButton(onPressed:_retry,child:const Text('Retry'))]);
        final items=snapshot.data??[];
        if(items.isEmpty)return Text('No eligible '+(widget.signatureRole??'authorization')+' images saved. Add them from Settings first, or go back to sign manually.');
        return SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          _section('signature',items),
          if(widget.allowBadge)...[const Divider(),_section('badge',items)],
          if(!widget.allowBadge)const Padding(padding:EdgeInsets.symmetric(vertical:8),child:Text('Existing certificate and winner badges will be preserved.')),
          if(_failures.isNotEmpty||_error!=null)TextButton.icon(onPressed:_busy?null:_retry,icon:const Icon(Icons.refresh),label:const Text('Reload images')),
          CheckboxListTile(contentPadding:EdgeInsets.zero,value:_approved,onChanged:_busy?null:(v)=>setState(()=>_approved=v??false),title:const Text('I authorize applying these images to this document.')),
          if(_busy)const LinearProgressIndicator(),if(_error!=null)Text(_error!),
        ]));
      })),
    actions:[TextButton(onPressed:_busy?null:()=>Navigator.pop(context),child:const Text('Cancel')),
      FilledButton(onPressed:_ready?_apply:null,child:Text(widget.allowBadge?'Apply selected images':'Apply signature'))]);
}
