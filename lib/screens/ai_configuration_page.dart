import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import '../data/ai_vault.dart';
import '../data/ai_model_catalog.dart';

class AiConfigurationPage extends StatefulWidget {
  const AiConfigurationPage({super.key});
  @override State<AiConfigurationPage> createState()=>_AiConfigurationPageState();
}
class _AiConfigurationPageState extends State<AiConfigurationPage>{
  final vault=AiVault.instance;
  final passphrase=TextEditingController(),confirmation=TextEditingController(),
    keyField=TextEditingController(),modelField=TextEditingController();
  bool busy=false,hideKey=true,exists=false,loaded=false,enabled=true,freeAccount=false;
  bool freeOnly=true,fallback=false;
  String primary='gemini',provider='gemini';
  String? message;
  List<String> models=[];
  List<Map<String,dynamic>> usage=[];
  @override void initState(){super.initState();_load();}
  @override void dispose(){passphrase.dispose();confirmation.dispose();keyField.dispose();modelField.dispose();super.dispose();}
  Future<void> _task(Future<void> Function() action)async{
    if(busy)return;
    setState((){busy=true;message=null;});
    try{await action();}
    catch(e){if(mounted)setState(()=>message=e is FormatException?e.message:
      e is StateError?e.message.toString():'Operation failed. Check your connection, Firestore rules or vault passphrase.');}
    finally{if(mounted)setState(()=>busy=false);}
  }
  Future<void> _load()=>_task(()async{
    exists=await vault.exists();
    if(!mounted)return;
    setState(()=>loaded=true);
    if(vault.unlocked)_hydrate();
  });
  void _hydrate(){
    final data=vault.data;
    setState((){
      freeOnly=data.freeOnly;fallback=data.fallback;primary=data.primary;
      _loadProvider(data);
    });
  }
  void _loadProvider(AiVaultData data){
    final config=data.providers[provider];
    keyField.clear();hideKey=true;models=[];
    modelField.text=config?.model??aiDefaultModels[provider]??'';
    enabled=config?.enabled??true;freeAccount=config?.freeAccount??false;
  }
  Future<void> _unlock()=>_task(()async{
    if(!exists&&passphrase.text!=confirmation.text)throw const FormatException('The two vault passphrases do not match.');
    try{await vault.unlock(passphrase.text);}
    finally{passphrase.clear();confirmation.clear();}
    if(!mounted)return;
    _hydrate();
  });
  String _key()=>keyField.text.trim().isEmpty?(vault.data.providers[provider]?.key??''):keyField.text.trim();
  Future<void> _paste()=>_task(()async{
    final value=(await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim();
    if(!mounted||!vault.unlocked)return;
    if(value==null||value.isEmpty||value.length>512||RegExp(r'\s').hasMatch(value)){
      throw const FormatException('Copy only the provider API key, without spaces.');
    }
    setState(()=>keyField.value=TextEditingValue(text:value,selection:TextSelection.collapsed(offset:value.length)));
  });
  Future<void> _refresh()=>_task(()async{
    final list=await refreshAiModels(provider,_key(),freeOnly:freeOnly);
    if(!mounted||!vault.unlocked)return;
    setState((){models=list;if(list.isNotEmpty&&!list.contains(modelField.text))modelField.text=list.first;message=list.isEmpty?'Connection succeeded, but no eligible models were returned.':'Catalog connection succeeded · '+list.length.toString()+' models. PDF compatibility and billing are not verified by this check.';});
  });
  Future<void> _save({bool remove=false,bool preferencesOnly=false})=>_task(()async{
    final configs=Map<String,AiProviderConfig>.of(vault.data.providers);
    if(remove){configs.remove(provider);}
    else if(!preferencesOnly){
      final config=AiProviderConfig(provider:provider,key:_key(),model:modelField.text.trim(),enabled:enabled,freeAccount:freeAccount);
      config.validate();
      configs[provider]=config;
    }
    await vault.save(AiVaultData(primary:primary,freeOnly:freeOnly,fallback:fallback,providers:configs));
    if(!mounted)return;
    setState((){
      exists=true;keyField.clear();hideKey=true;
      final reason=vault.data.blockedReason(provider);
      message=remove?'Provider removed from the encrypted cloud vault.':
        preferencesOnly?'Generation preferences saved.':
        reason==null?'Provider saved and ready for selection.':
        'Provider saved, but generation is blocked: '+reason+'.';
    });
    if(remove)_hydrate();
  });
  Future<void> _usage()=>_task(()async{
    final rows=await vault.recentUsage();
    if(mounted)setState(()=>usage=rows);
  });
  Future<void> _link()=>_task(()async{
    if(!await launchUrl(Uri.parse(aiKeyLinks[provider]!),mode:LaunchMode.externalApplication)){
      throw const FormatException('Open the provider website in your browser.');
    }
  });
  @override Widget build(BuildContext context){
    if(!AiVault.owner)return const Scaffold(body:Center(child:Text('Owner access required.')));
    final unlocked=vault.unlocked;
    final saved=unlocked?vault.data.providers[provider]:null;
    final success=usage.where((r)=>r['success']==true).length;
    return Scaffold(appBar:AppBar(title:const Text('AI configuration'),actions:[
      if(unlocked)TextButton.icon(onPressed:busy?null:(){vault.lock();keyField.clear();setState((){usage=[];models=[];message=null;});},
        icon:const Icon(Icons.lock_outline),label:const Text('Lock vault')),
    ]),body:SafeArea(child:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:760),child:
      ListView(padding:const EdgeInsets.all(16),children:[
        Text('AI provider management',style:Theme.of(context).textTheme.titleLarge),
        const Text('API keys are encrypted before saving to Firestore. No plaintext key or vault passphrase is saved on this device. Unlock once per running session. Use a strong unique passphrase; forgotten passphrases cannot be recovered. Direct client access is not a server-side secret vault.'),
        const SizedBox(height:12),
        if(!loaded&&!busy)OutlinedButton(onPressed:_load,child:const Text('Retry loading vault')),
        if(loaded&&!unlocked)...[
          Text(exists?'Unlock your cloud vault':'Create your cloud vault',style:Theme.of(context).textTheme.titleMedium),
          TextField(controller:passphrase,enabled:!busy,obscureText:true,autocorrect:false,enableSuggestions:false,
            decoration:const InputDecoration(labelText:'Vault passphrase (at least 12 characters)')),
          if(!exists)TextField(controller:confirmation,enabled:!busy,obscureText:true,autocorrect:false,enableSuggestions:false,
            decoration:const InputDecoration(labelText:'Confirm passphrase')),
          const SizedBox(height:8),
          FilledButton(onPressed:busy?null:_unlock,child:Text(exists?'Unlock vault':'Create and unlock vault')),
        ],
        if(unlocked)...[
          Text('Generation preferences',style:Theme.of(context).textTheme.titleMedium),
          SwitchListTile(contentPadding:EdgeInsets.zero,value:freeOnly,onChanged:busy?null:(v)=>setState(()=>freeOnly=v),
            title:const Text('Free-tier models only'),subtitle:const Text('When on, only confirmed free Gemini, Groq and OpenRouter free models may run. To use OpenAI, Mistral, DeepSeek or paid models, turn this off and save preferences. Charges may apply.')),
          SwitchListTile(contentPadding:EdgeInsets.zero,value:fallback,onChanged:busy?null:(v)=>setState(()=>fallback=v),
            title:const Text('Automatic fallback'),subtitle:const Text('Allow selected textbooks to be sent to other enabled, eligible providers after a failed request.')),
          DropdownButtonFormField<String>(initialValue:primary,decoration:const InputDecoration(labelText:'Preferred provider'),
            items:[for(final entry in aiProviders.entries)DropdownMenuItem(value:entry.key,child:Text(entry.value))],
            onChanged:busy?null:(v)=>setState(()=>primary=v??'gemini')),
          const SizedBox(height:8),
          OutlinedButton(onPressed:busy?null:()=>_save(preferencesOnly:true),child:const Text('Save generation preferences')),
          const SizedBox(height:12),
          Text('Saved provider status',style:Theme.of(context).textTheme.titleMedium),
          Text(vault.data.candidates().length.toString()+' available of '+vault.data.configured.length.toString()+' saved · '+(vault.data.freeOnly?'Free-only mode':'Paid models permitted')),
          for(final entry in aiProviders.entries)
            ListTile(
              dense:true,contentPadding:EdgeInsets.zero,
              leading:Icon(vault.data.blockedReason(entry.key)==null?Icons.check_circle_outline:Icons.info_outline,
                color:vault.data.blockedReason(entry.key)==null?Colors.green:null),
              title:Text(entry.value),
              subtitle:Text([if(vault.data.providers[entry.key]!=null)vault.data.providers[entry.key]!.model,
                vault.data.blockedReason(entry.key)??'Ready to select'].join(' · ')),
              trailing:const Icon(Icons.edit_outlined),
              onTap:busy?null:()=>setState((){provider=entry.key;_loadProvider(vault.data);message=null;}),
            ),
          const Divider(height:30),
          Text('Configure provider',style:Theme.of(context).textTheme.titleMedium),
          DropdownButtonFormField<String>(key:ValueKey(provider),initialValue:provider,decoration:const InputDecoration(labelText:'AI provider'),
            items:[for(final entry in aiProviders.entries)DropdownMenuItem(value:entry.key,
              child:Text(entry.value+(vault.data.providers.containsKey(entry.key)?' · Saved':'')))],
            onChanged:busy?null:(v){if(v!=null)setState((){provider=v;_loadProvider(vault.data);message=null;});}),
          const SizedBox(height:8),
          TextField(controller:keyField,enabled:!busy,obscureText:hideKey,enableInteractiveSelection:true,
            enableSuggestions:false,autocorrect:false,keyboardType:TextInputType.visiblePassword,
            decoration:InputDecoration(labelText:saved==null?'API key':'Replace saved API key (optional)',
              suffixIcon:IconButton(tooltip:hideKey?'Show API key':'Hide API key',onPressed:busy?null:()=>setState(()=>hideKey=!hideKey),
                icon:Icon(hideKey?Icons.visibility_outlined:Icons.visibility_off_outlined)))),
          Wrap(spacing:8,children:[
            TextButton.icon(onPressed:busy?null:_paste,icon:const Icon(Icons.content_paste),label:const Text('Paste API key')),
            TextButton(onPressed:busy?null:_link,child:const Text('Get API key')),
          ]),
          TextField(controller:modelField,enabled:!busy,decoration:const InputDecoration(labelText:'Model ID')),
          if(models.isNotEmpty)DropdownButtonFormField<String>(
            key:ValueKey(provider+'-'+models.length.toString()+'-'+modelField.text),
            initialValue:models.contains(modelField.text)?modelField.text:null,isExpanded:true,
            decoration:const InputDecoration(labelText:'Available models'),
            items:[for(final id in models)DropdownMenuItem(value:id,child:Text(id,overflow:TextOverflow.ellipsis))],
            onChanged:busy?null:(v){if(v!=null)setState(()=>modelField.text=v);}),
          SwitchListTile(contentPadding:EdgeInsets.zero,value:enabled,onChanged:busy?null:(v)=>setState(()=>enabled=v),
            title:const Text('Enable provider for generation')),
          if(['gemini','openrouter','groq'].contains(provider))
            CheckboxListTile(contentPadding:EdgeInsets.zero,value:freeAccount,onChanged:busy?null:(v)=>setState(()=>freeAccount=v==true),
              title:const Text('I verified this account and model use a free/unbilled plan'),subtitle:const Text('Free model availability can change.')),
          if(['openai','mistral','deepseek'].contains(provider))
            const Text('This provider is treated as potentially paid and is blocked in free-only mode.'),
          Wrap(spacing:8,runSpacing:8,children:[
            OutlinedButton.icon(onPressed:busy?null:_refresh,icon:const Icon(Icons.refresh),label:const Text('Test connection / refresh models')),
            FilledButton(onPressed:busy?null:()=>_save(),child:const Text('Save provider')),
            if(saved!=null)TextButton(onPressed:busy?null:()=>_save(remove:true),child:const Text('Remove provider')),
          ]),
          const Divider(height:30),
          Text('AI usage · latest 100 recorded attempts',style:Theme.of(context).textTheme.titleMedium),
          Text('Attempts: '+usage.length.toString()+' · Valid JSON: '+success.toString()+' · Cost: not verified'),
          const Text('Counts are best-effort generation attempts, not provider billing totals.'),
          for(final entry in aiProviders.entries)
            if(usage.any((u)=>u['provider']==entry.key))
              ListTile(dense:true,title:Text(entry.value),trailing:Text(usage.where((u)=>u['provider']==entry.key).length.toString())),
          OutlinedButton.icon(onPressed:busy?null:_usage,icon:const Icon(Icons.analytics_outlined),label:const Text('Refresh usage')),
        ],
        if(busy)const LinearProgressIndicator(),
        if(message!=null)Padding(padding:const EdgeInsets.symmetric(vertical:12),child:Text(message!)),
      ])))));
  }
}
