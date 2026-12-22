import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../data/admission_storage.dart';
import '../data/school_print_identity.dart';
import '../data/school_tenant_scope.dart';
import '../data/school_errors.dart';

class TenantBrandingPage extends StatefulWidget {
 const TenantBrandingPage({super.key,required this.tenant});
 final SchoolTenantScope tenant;
 @override State<TenantBrandingPage> createState()=>_TenantBrandingPageState();
}
class _TenantBrandingPageState extends State<TenantBrandingPage>{
 late final _storage=AdmissionStorage(tenant:widget.tenant);
 RegisteredPrintIdentity? _identity;
 Uint8List? _logo;
 String? _error,_logoError;
 bool _busy=true;
 @override void initState(){super.initState();_load();}
 @override void dispose(){final logo=_logo;if(logo!=null)MemoryImage(logo).evict();_storage.close();super.dispose();}
 Future<void> _load()async{
  if(!mounted)return;
  setState((){_busy=true;_error=null;_logoError=null;});
  try{
   final data=await widget.tenant.registeredIdentity();
   if(!mounted)return;
   final identity=RegisteredPrintIdentity.fromData(data);
   Uint8List? logo;String? logoError;
   if(_storage.configured){try{logo=await _storage.downloadSchoolLogo();}catch(e){logoError=schoolErrorMessage(e);}}
   if(!mounted)return;
   final previous=_logo;if(previous!=null)await MemoryImage(previous).evict();
   if(mounted)setState((){_identity=identity;_logo=logo;_logoError=logoError;});
  }catch(e){if(mounted)setState(()=>_error=schoolErrorMessage(e));}
  finally{if(mounted)setState(()=>_busy=false);}
 }
 Future<void> _upload()async{
  if(_busy||!_storage.configured)return;
  final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Upload school logo'),content:const Text('Use the official school logo. PNG only, up to 1 MB and 2048 × 2048 pixels. This replaces the current logo.'),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Choose PNG'))]));
  if(ok!=true||!mounted)return;
  setState((){_busy=true;_error=null;});
  try{if(await _storage.uploadSchoolLogo()&&mounted)await _load();}
  catch(e){if(mounted)setState(()=>_error=schoolErrorMessage(e));}
  finally{if(mounted)setState(()=>_busy=false);}
 }
 @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('School branding'),actions:[IconButton(onPressed:_busy?null:_load,icon:const Icon(Icons.refresh))]),body:ListView(padding:const EdgeInsets.all(16),children:[
  if(_busy)const LinearProgressIndicator(),
  if(_error!=null)Text(_error!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
  if(_identity!=null)...[
   Text(_identity!.name,style:Theme.of(context).textTheme.headlineSmall),
   if(_identity!.address.isNotEmpty)Text(_identity!.address),
   if(_identity!.phones.isNotEmpty)Text(_identity!.phones),
   if(_identity!.email.isNotEmpty)Text(_identity!.email),
   const Text('Identity from verified school registration.'),
  ],
  const SizedBox(height:16),
  if(_logo!=null)Image.memory(_logo!,height:140,fit:BoxFit.contain,errorBuilder:(_,_,_)=>const Text('Logo preview unavailable.')),
  if(_logoError!=null)Text('Logo unavailable: '+_logoError!),
  if(!_storage.configured)const Text('Private school storage has not been configured in this build.'),
  FilledButton.icon(onPressed:_busy||!_storage.configured||_identity==null?null:_upload,icon:const Icon(Icons.upload_file),label:const Text('Upload / replace logo')),
  const Text('The logo is stored privately. The exit clearance and discipline reports use the current logo. Other templates are connected separately.'),
 ]));
}
