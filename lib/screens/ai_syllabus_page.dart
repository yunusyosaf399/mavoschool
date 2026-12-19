import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import '../data/ai_vault.dart';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:file_picker/file_picker.dart';
import '../data/syllabus_repository.dart';
import '../data/school_syllabus_ai.dart';

class AiSyllabusPage extends StatefulWidget{
  const AiSyllabusPage({super.key,required this.base,required this.year,required this.existing});
  final SyllabusData base,year;
  final List<SyllabusData> existing;
  @override State<AiSyllabusPage> createState()=>_AiSyllabusPageState();
}
class _AiSyllabusPageState extends State<AiSyllabusPage>{
  final first=TextEditingController(),last=TextEditingController(),jsonField=TextEditingController();
  String method=AiVault.owner?'automatic':'manual';
  String? provider;
  String rawResult='';Map<String,dynamic>? validated;
  final uid=FirebaseAuth.instance.currentUser?.uid;
  String? path,name,error;int fileSize=0,duplicates=0;
  String providerWarning='';double? uploadProgress;
  String language='source',term='',stage='';
  bool busy=false,cancelled=false,consent=false,reviewed=false;
  List<SyllabusData> suggestions=[];
  final selected=<int>{};
  SchoolSyllabusAi? api;
  bool get same=>mounted&&uid!=null&&FirebaseAuth.instance.currentUser?.uid==uid;
  int get capacity=>100-widget.existing.length;
  @override void dispose(){cancelled=true;api?.close();first.dispose();last.dispose();jsonField.dispose();super.dispose();}
  void _check(){if(cancelled||!same)throw StateError('Generation cancelled.');}
  String _message(Object e)=>e is FormatException?e.message:e is StateError?e.message.toString():'Unable to read the PDF or contact the AI service. Check the file, Internet connection and AI provider configuration.';
  Future<void> _pick()async{
    if(busy)return;
    setState((){busy=true;error=null;stage='Checking local PDF…';});
    try{
      final pick=await FilePicker.platform.pickFiles(type:FileType.custom,allowedExtensions:['pdf'],withData:false);
      if(!same||pick==null)return;
      final file=pick.files.single,p=file.path;
      if(p==null)throw StateError('Choose a PDF stored on this device.');
      final size=await validateLocalAiPdf(File(p));
      if(!same)return;
      setState((){
        path=p;name=file.name;fileSize=size;first.clear();last.clear();
        suggestions=[];selected.clear();reviewed=false;consent=false;duplicates=0;providerWarning='';rawResult='';validated=null;jsonField.clear();
      });
    }catch(e){if(same)setState(()=>error=_message(e));}
    finally{if(mounted)setState(()=>busy=false);}
  }
  Future<void> _generate()async{
    if(busy||!consent||path==null||capacity<=0||!AiVault.owner)return;
    if(!AiVault.instance.unlocked){setState(()=>error='Unlock the AI vault in Settings first.');return;}
    final settings=AiVault.instance.data;
    if(provider!=null&&settings.blockedReason(provider!)!=null){setState(()=>error=settings.blockedReason(provider!));return;}
    final from=first.text.trim(),to=last.text.trim(),a=int.tryParse(from),b=int.tryParse(to);
    final range=from.isNotEmpty||to.isNotEmpty;
    if(range&&(a==null||b==null||a<1||b<a||b>aiMaxPages)){
      setState(()=>error='Enter both PDF page numbers within 1–1000, or leave both blank for the full book.');return;
    }
    final file=File(path!),selectedTerm=term,selectedLanguage=language;
    setState((){busy=true;cancelled=false;error=null;stage='Preparing AI generation…';uploadProgress=0;suggestions=[];selected.clear();reviewed=false;duplicates=0;providerWarning='';rawResult='';validated=null;jsonField.clear();});
    SchoolSyllabusAi? service;
    try{
      _check();
      service=SchoolSyllabusAi();api=service;
      final result=await service.generatePdf(base:widget.base,year:widget.year,language:selectedLanguage,term:selectedTerm,file:file,textbook:name??'',first:a,last:b,provider:provider,
        onStage:(value){if(same&&!cancelled)setState((){stage=value;uploadProgress=null;});},
        onUpload:(sent,total){
          if(!same||cancelled)return;
          final progress=(sent/total).clamp(0.0,1.0).toDouble();
          if(progress==1||progress-(uploadProgress??0)>=.02)setState((){
            uploadProgress=progress==1?null:progress;
            stage=progress==1?'Gemini is reading textbook pages and generating the syllabus…':'Uploading PDF · '+(progress*100).round().toString()+'%';
          });
        });
      _check();
      _reviewJson(result);
    }catch(e){if(same)setState(()=>error=cancelled?'Generation cancelled locally. Gemini may have already received the PDF or used quota. No topics were added.':_message(e));}
    finally{service?.close();if(identical(api,service))api=null;if(mounted)setState(()=>busy=false);}
  }
  void _reviewJson(String raw){
    if(!same)return;
    setState((){rawResult=raw;validated=null;suggestions=[];selected.clear();reviewed=false;error=null;providerWarning='';duplicates=0;});
    // Raw response remains downloadable even if parsing fails.
    final document=parseSyllabusJson(raw,widget.base,widget.year);
    final rows=(document['topics'] as List).cast<SyllabusData>();
    final unique=aiUniqueTopics(rows,widget.existing);
    setState((){
      validated=document;suggestions=unique;duplicates=rows.length-unique.length;
      providerWarning=syllabusText(document['warning']);
      selected.addAll(List.generate(unique.length<capacity?unique.length:capacity,(i)=>i));reviewed=true;
    });
  }
  String _prompt(){
    final from=first.text.trim(),to=last.text.trim(),a=int.tryParse(from),b=int.tryParse(to);
    if((from.isNotEmpty||to.isNotEmpty)&&(a==null||b==null||a<1||b<a||b>aiMaxPages))throw const FormatException('Enter a valid PDF page range or leave both blank.');
    return syllabusAiPrompt(widget.base,widget.year,language:language,term:term,first:a,last:b,textbook:name??syllabusText(widget.base['book']));
  }
  Future<void> _copyPrompt()async{
    try{await Clipboard.setData(ClipboardData(text:_prompt()));if(same)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Academic prompt copied. Attach the textbook in your chosen AI service.')));}
    catch(e){if(same)setState(()=>error=_message(e));}
  }
  Future<void> _open(String url)async{
    try{if(!await launchUrl(Uri.parse(url),mode:LaunchMode.externalApplication))throw StateError('Unable to open browser. Visit '+url);}
    catch(e){if(same)setState(()=>error=_message(e));}
  }
  void _pasteReview(){
    if(busy)return;
    try{_reviewJson(jsonField.text);}catch(e){if(same)setState(()=>error=_message(e));}
  }
  Future<void> _importFile()async{
    if(busy)return;
    setState((){busy=true;stage='Reading JSON file…';uploadProgress=null;});
    try{
      final pick=await FilePicker.platform.pickFiles(type:FileType.custom,allowedExtensions:['json','txt'],withData:false);
      if(pick==null||!same)return;
      final p=pick.files.single.path;
      if(p==null)throw StateError('Select a local JSON file.');
      final file=File(p);
      if(await file.length()>maxSyllabusJsonChars)throw const FormatException('JSON file exceeds 1 MB.');
      final raw=await file.readAsString();
      if(!same)return;
      jsonField.text=raw;_reviewJson(raw);
    }catch(e){if(same)setState(()=>error=_message(e));}
    finally{if(mounted)setState(()=>busy=false);}
  }
  Future<void> _saveJson({bool raw=false})async{
    if(busy||!same)return;
    final value=raw?rawResult:validated==null?'':const JsonEncoder.withIndent('  ').convert(validated);
    if(value.isEmpty)return;
    setState((){busy=true;stage='Saving JSON locally…';uploadProgress=null;});
    try{
      final saved=await FilePicker.platform.saveFile(dialogTitle:'Save syllabus JSON',fileName:raw?'syllabus-raw-response.json':'syllabus.json',
        type:FileType.custom,allowedExtensions:['json'],bytes:Uint8List.fromList(utf8.encode(value)));
      if(saved!=null&&same)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('JSON saved locally.')));
    }catch(e){if(same)setState(()=>error=_message(e));}
    finally{if(mounted)setState(()=>busy=false);}
  }
  void _cancel(){setState((){cancelled=true;stage='Cancelling…';});api?.close();}
  void _add(){
    if(!same||busy||selected.isEmpty||selected.length>capacity)return;
    Navigator.pop(context,<SyllabusData>[for(var i=0;i<suggestions.length;i++)if(selected.contains(i))suggestions[i]]);
  }
  @override Widget build(BuildContext context){
    final theme=Theme.of(context);
    final vault=AiVault.instance;
    final eligible=vault.unlocked?vault.data.candidates():<AiProviderConfig>[];
    final configured=vault.unlocked?vault.data.configured:<AiProviderConfig>[];
    final selectedProvider=configured.any((c)=>c.provider==provider)?provider:null;
    final selectedBlocked=selectedProvider!=null&&vault.unlocked?vault.data.blockedReason(selectedProvider):null;
    final canGenerate=eligible.isNotEmpty&&selectedBlocked==null;
    if(!same)return const Scaffold(body:Center(child:Text('Sign in again to review the syllabus.')));
    return PopScope(canPop:!busy,child:Scaffold(appBar:AppBar(title:const Text('AI syllabus from ebook')),body:SafeArea(child:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:1000),child:ListView(padding:const EdgeInsets.all(16),children:[
      Text(syllabusText(widget.base['subject'])+' · '+syllabusText(widget.base['className'])+' · '+syllabusText(widget.year['title']),style:theme.textTheme.titleLarge),
      const SizedBox(height:8),
      const Text('Generate with your configured AI provider, use any external document-capable AI, or import a JSON response. Only reviewed syllabus topics are saved. No PDF is stored in Firestore or R2.'),
      const SizedBox(height:12),
      Wrap(spacing:8,runSpacing:8,children:[for(final entry in {'automatic':'Automatic AI','manual':'Manual AI','import':'Import JSON'}.entries)ChoiceChip(label:Text(entry.value),selected:method==entry.key,onSelected:busy?null:(_)=>setState(()=>method=entry.key))]),
      const SizedBox(height:12),
      if(method=='automatic'&&!AiVault.owner)const Text('Automatic AI is owner-only. Authorized principals can use Manual AI or Import JSON.'),
      if(method=='automatic'&&AiVault.owner&&!vault.unlocked)const Text('AI vault is locked. Unlock it in the main Settings → AI configuration page, then return here.'),
      if(method=='automatic'&&AiVault.owner&&vault.unlocked&&configured.isEmpty)const Text('No API providers saved. Save each API key and model in main Settings.'),
      if(method=='automatic'&&vault.unlocked&&configured.isNotEmpty)...[
        Text(eligible.length.toString()+' available · '+configured.length.toString()+' saved · '+(vault.data.freeOnly?'Free-only mode':'Paid models permitted')),
        for(final config in configured)if(vault.data.blockedReason(config.provider)!=null)
          Text(aiProviders[config.provider]!+': '+vault.data.blockedReason(config.provider)!+'. Change this in main Settings.'),
      ],
      if(method=='automatic'&&configured.isNotEmpty)DropdownButtonFormField<String>(
        key:ValueKey((selectedProvider??'')+configured.map((c)=>c.provider+c.model+(vault.data.blockedReason(c.provider)??'')).join('|')),
        initialValue:selectedProvider??'',isExpanded:true,
        decoration:const InputDecoration(labelText:'AI provider for this textbook'),
        items:[DropdownMenuItem(value:'',enabled:eligible.isNotEmpty,child:Text(eligible.isEmpty?'Automatic · no available provider':'Automatic · '+aiProviders[eligible.first.provider]!)),
          for(final config in configured)DropdownMenuItem(value:config.provider,enabled:vault.data.blockedReason(config.provider)==null,
            child:Text(aiProviders[config.provider]!+' · '+config.model+(vault.data.blockedReason(config.provider)!=null?' · Blocked':''),overflow:TextOverflow.ellipsis))],
        onChanged:busy?null:(value)=>setState((){provider=value==''?null:value;consent=false;}),
      ),
      if(method=='automatic'&&vault.unlocked&&vault.data.fallback&&eligible.isNotEmpty)
        Text('Fallback enabled: '+eligible.map((c)=>aiProviders[c.provider]!).join(', ')+'. The textbook may be sent to these providers.'),

      if(method=='automatic')Card(child:ListTile(leading:const Icon(Icons.picture_as_pdf_outlined),title:Text(name??'Select textbook PDF'),subtitle:Text(name==null?'Scanned or searchable PDF · provider limits apply':(fileSize/1000000).toStringAsFixed(1)+' MB · local PDF'),trailing:OutlinedButton.icon(onPressed:busy?null:_pick,icon:const Icon(Icons.folder_open),label:const Text('Choose file')))),
      if(method=='manual'||method=='automatic'&&path!=null)...[
        const SizedBox(height:8),
        Row(children:[
          Expanded(child:TextField(controller:first,enabled:!busy,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'First PDF page (optional)',isDense:true))),
          const SizedBox(width:10),
          Expanded(child:TextField(controller:last,enabled:!busy,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Last PDF page (optional)',isDense:true))),
        ]),
        const SizedBox(height:6),const Text('Leave both fields blank for the entire book. Gemini, OpenAI and OpenRouter send the full PDF even with a selected range. Groq vision requires at most five pages; DeepSeek requires searchable text; Mistral OCR supports selected ranges. Split large books when necessary.'),
        const SizedBox(height:10),
        Wrap(spacing:12,runSpacing:10,children:[
          SizedBox(width:240,child:DropdownButtonFormField<String>(initialValue:language,isExpanded:true,decoration:const InputDecoration(labelText:'Syllabus language',isDense:true),items:const [
            DropdownMenuItem(value:'source',child:Text('Original textbook language')),DropdownMenuItem(value:'English',child:Text('English')),DropdownMenuItem(value:'Urdu',child:Text('Urdu')),
          ],onChanged:busy?null:(v)=>setState(()=>language=v??'source'))),
          SizedBox(width:240,child:DropdownButtonFormField<String>(initialValue:term,isExpanded:true,decoration:const InputDecoration(labelText:'Assign topics to term',isDense:true),items:[
            const DropdownMenuItem(value:'',child:Text('Not assigned')),for(final t in (widget.year['terms'] as List? ?? []).whereType<String>().toSet())DropdownMenuItem(value:t,child:Text(t,overflow:TextOverflow.ellipsis)),
          ],onChanged:busy?null:(v)=>setState(()=>term=v??''))),
        ]),
        if(method=='automatic')CheckboxListTile(contentPadding:EdgeInsets.zero,value:consent,onChanged:busy?null:(v)=>setState(()=>consent=v==true),title:const Text('I agree to send the selected textbook content to the chosen AI provider and any enabled fallback providers.'),subtitle:const Text('Provider retention and data-use policies apply. Gemini temporary-file deletion is requested after processing. Only upload books you may share; never upload private student records.')),
        if(method=='automatic')Wrap(spacing:10,runSpacing:8,children:[
          FilledButton.icon(onPressed:busy||!consent||capacity<=0||!AiVault.owner||!canGenerate||path==null?null:_generate,icon:const Icon(Icons.auto_awesome),label:const Text('Scan book & generate syllabus')),
          if(busy&&api!=null)OutlinedButton(onPressed:cancelled?null:_cancel,child:const Text('Cancel')),
        ]),
      ],
      if(method=='manual')...[
        const SizedBox(height:10),
        const Text('Copy the academic prompt, open your AI service and attach the textbook yourself. Ask for a JSON file or copy the complete JSON response. The prompt includes the selected class, subject, year and configured term. Do not upload private student records.'),
        Wrap(spacing:8,runSpacing:8,children:[
          FilledButton.icon(onPressed:busy?null:_copyPrompt,icon:const Icon(Icons.copy),label:const Text('Copy academic prompt')),
          OutlinedButton(onPressed:busy?null:()=>_open('https://gemini.google.com/'),child:const Text('Open Gemini')),
          OutlinedButton(onPressed:busy?null:()=>_open('https://aistudio.google.com/'),child:const Text('Open AI Studio')),
          OutlinedButton(onPressed:busy?null:()=>setState(()=>method='import'),child:const Text('Import generated result')),
        ]),
      ],
      if(method=='import')...[
        OutlinedButton.icon(onPressed:busy?null:_importFile,icon:const Icon(Icons.upload_file),label:const Text('Choose JSON file')),
        const SizedBox(height:8),
        TextField(controller:jsonField,enabled:!busy,minLines:5,maxLines:12,decoration:const InputDecoration(labelText:'Paste or edit JSON response',alignLabelWithHint:true)),
        Wrap(spacing:8,children:[
          FilledButton.icon(onPressed:busy?null:_pasteReview,icon:const Icon(Icons.fact_check_outlined),label:const Text('Validate & preview')),
          if(rawResult.isNotEmpty)TextButton(onPressed:busy?null:()=>setState(()=>jsonField.text=rawResult),child:const Text('Load last AI response')),
        ]),
      ],
      if(busy)...[const SizedBox(height:12),LinearProgressIndicator(value:uploadProgress),Text(stage)],
      if(rawResult.isNotEmpty)Wrap(spacing:8,runSpacing:8,children:[
        if(validated!=null)OutlinedButton.icon(onPressed:busy?null:()=>_saveJson(),icon:const Icon(Icons.download),label:const Text('Save validated JSON')),
        TextButton.icon(onPressed:busy?null:()=>_saveJson(raw:true),icon:const Icon(Icons.download),label:const Text('Save raw AI response')),
        TextButton(onPressed:busy?null:()=>setState((){jsonField.text=rawResult;method='import';}),child:const Text('Inspect or repair JSON')),
      ]),
      if(error!=null)Padding(padding:const EdgeInsets.symmetric(vertical:10),child:Text(error!,style:TextStyle(color:theme.colorScheme.error))),
      if(reviewed)...[
        const Divider(),Text('Review suggested topics',style:theme.textTheme.titleLarge),
        Text(suggestions.length.toString()+' unique suggestions · '+duplicates.toString()+' exact duplicates removed'),
        if(providerWarning.isNotEmpty)Card(child:ListTile(leading:const Icon(Icons.warning_amber_outlined),title:const Text('AI review note'),subtitle:Text(providerWarning))),
        const Text('Check chapter names, page references, learning objectives and estimated teaching periods against your textbook. Dates are not assigned. AI can miss topics or make errors.'),
        if(suggestions.isEmpty)const Text('No new topics were generated for this range. Try pages containing chapter content.'),
        if(suggestions.isNotEmpty)...[
          Text(selected.length.toString()+' selected · '+capacity.toString()+' available slots in the current draft'),
          Wrap(spacing:8,children:[
            TextButton(onPressed:busy?null:()=>setState(()=>selected.clear()),child:const Text('Clear selection')),
            TextButton(onPressed:busy?null:()=>setState((){selected.clear();selected.addAll(List.generate(suggestions.length<capacity?suggestions.length:capacity,(i)=>i));}),child:const Text('Select up to capacity')),
          ]),
          for(var i=0;i<suggestions.length;i++)Card(child:CheckboxListTile(
            value:selected.contains(i),onChanged:busy?null:(v)=>setState((){if(v==true&&selected.length<capacity){selected.add(i);}else if(v==false){selected.remove(i);}}),
            title:Text(syllabusText(suggestions[i]['chapter'])+' — '+syllabusText(suggestions[i]['topic'])),
            subtitle:Text(syllabusText(suggestions[i]['objective'])+'\n'+syllabusText(suggestions[i]['pages'])+' · '+syllabusText(suggestions[i]['periods'])+' estimated periods'+(syllabusText(suggestions[i]['term']).isEmpty?'':' · '+syllabusText(suggestions[i]['term']))),
          )),
          FilledButton.icon(onPressed:busy||selected.isEmpty||selected.length>capacity?null:_add,icon:const Icon(Icons.playlist_add),label:Text('Add '+selected.length.toString()+' selected topics to draft')),
          const Text('You can edit every topic in the normal syllabus editor before saving or publishing.'),
        ],
      ],
    ]))))));
  }
}
