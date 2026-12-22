import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import '../data/academic_timetable_repository.dart';
import '../data/ai_vault.dart';
import '../data/school_syllabus_ai.dart';
import '../data/syllabus_repository.dart';
import '../data/timetable_generator.dart';
import 'ai_configuration_page.dart';

const _days=['Monday','Tuesday','Wednesday','Thursday','Friday','Saturday','Sunday'];
TimetableDraft _localGenerate(TimetableProblem problem)=>problem.generate();

class TimetableGenerationPage extends StatefulWidget {
  const TimetableGenerationPage({super.key,required this.repository,required this.yearId,
    required this.revision,required this.schedule,required this.existing,required this.demands,required this.teacherNames});
  final AcademicTimetableRepository repository;
  final String yearId;
  final int revision;
  final TimetableSchedule schedule;
  bool get daily=>schedule.daily;
  final List<SyllabusData> existing;
  final List<TimetableDemand> demands;
  final Map<String,String> teacherNames;
  @override State<TimetableGenerationPage> createState()=>_TimetableGenerationPageState();
}

class _TimetableGenerationPageState extends State<TimetableGenerationPage> {
  bool get daily=>widget.daily;
  late final _daysSelected=<int>{...widget.schedule.days};
  late final _targets={for(final d in widget.demands)d.key:d.weeklyPeriods.toString()};
  final _duration=TextEditingController(text:'40');
  final _breakDuration=TextEditingController(text:'20');
  int _start=480,_end=840,_breakStart=660,_fridayEnd=720;
  bool _fridayHalfDay=true;
  bool _breakEnabled=true,_useAi=false,_consent=false,_busy=false,_stale=false;
  String? _provider,_error,_stage;
  TimetableDraft? _draft;
  TimetableProblem? _problem;
  final _selected=<int>{};
  SchoolSyllabusAi? _ai;
  int _saved=0;
  static const _allClasses='';
  String _previewClass=_allClasses;

  @override void dispose(){_duration.dispose();_breakDuration.dispose();_ai?.close();super.dispose();}
  String _teacher(String id)=>widget.teacherNames[id]??id;
  String _message(Object e)=>e is FormatException?e.message:e is StateError?e.message.toString():e is ArgumentError?e.message.toString():'Unable to complete timetable operation. Check your connection and permissions.';
  void _changed(VoidCallback change)=>setState((){
    change();_draft=null;_problem=null;_selected.clear();_error=null;_stage=null;
  });
  int _existingCount(TimetableDemand d)=>widget.existing.where((r)=>r['classId']==d.classId&&r['subjectId']==d.subjectId).length;

  Future<void> _time(String which)async{
    final initial=which=='start'?_start:which=='end'?_end:which=='friday'?_fridayEnd:_breakStart;
    final value=await showTimePicker(context:context,initialTime:TimeOfDay(hour:initial~/60,minute:initial%60));
    if(value!=null&&mounted)_changed((){
      final minute=value.hour*60+value.minute;
      if(which=='start')_start=minute;else if(which=='end')_end=minute;else if(which=='friday')_fridayEnd=minute;else _breakStart=minute;
    });
  }

  TimetableProblem _makeProblem(){
    final duration=int.tryParse(_duration.text.trim());
    final pause=_breakEnabled?int.tryParse(_breakDuration.text.trim()):0;
    if(duration==null||pause==null)throw const FormatException('Enter whole-minute durations.');
    final demands=<TimetableDemand>[];
    for(final d in widget.demands){
      final target=int.tryParse(_targets[d.key]??'');
      if(target==null||target<0||target>30)throw FormatException('Enter 0–30 weekly periods for '+d.className+' / '+d.subject+'.');
      demands.add(d.withTarget(target));
    }
    final slots=daily?dailyTimetableSlots(schedule:widget.schedule,start:_start,end:_end,duration:duration,breakStart:_breakStart,breakDuration:pause):
      timetableSlots(days:_daysSelected,start:_start,end:_end,duration:duration,breakStart:_breakStart,breakDuration:pause,fridayEnd:_fridayHalfDay?_fridayEnd:null);
    return TimetableProblem(demands:demands,slots:slots,existing:widget.existing,daily:daily);
  }

  Future<void> _openAiSettings()async{
    if(_busy||!AiVault.owner)return;
    await Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>const AiConfigurationPage()));
    if(!mounted)return;
    _changed((){
      _consent=false;
      final vault=AiVault.instance;
      if(!vault.unlocked){_provider=null;return;}
      final eligible=vault.data.candidates();
      if(_provider!=null&&!eligible.any((c)=>c.provider==_provider))_provider=null;
    });
  }

  Future<void> _generate()async{
    if(_busy||_stale)return;
    setState((){_busy=true;_draft=null;_problem=null;_selected.clear();_error=null;_stage='Preparing timetable…';});
    try{
      final problem=_makeProblem();
      TimetableDraft result;
      if(_useAi){
        if(widget.repository.repo.tenant!=null)throw StateError('AI generation is not connected for registered schools. Use the local generator.');
        if(!AiVault.owner)throw StateError('AI generation is owner-only. Use the local generator.');
        if(!AiVault.instance.unlocked)throw StateError('Open AI settings above and unlock the vault.');
        final data=AiVault.instance.data;
        if(_provider!=null&&data.blockedReason(_provider!)!=null)throw StateError(data.blockedReason(_provider!)!);
        if(data.candidates(_provider).isEmpty)throw StateError('No eligible configured model. Open AI settings to enable a model or change free-only preferences.');
        if(!_consent)throw StateError('Confirm the anonymized data transfer before generating.');
        final service=SchoolSyllabusAi();
        _ai=service;
        try{
          final raw=await service.generateTimetableJson(problem.aiPrompt(),provider:_provider,
            validate:(value){problem.parseAi(value);},onStage:(s){if(mounted)setState(()=>_stage=s);});
          result=problem.parseAi(raw);
        }finally{service.close();_ai=null;}
      }else{
        result=await compute(_localGenerate,problem,debugLabel:'weekly-timetable');
      }
      if(!mounted)return;
      setState((){
        _problem=problem;_draft=result;_previewClass=_allClasses;
        _selected.addAll(List.generate(result.entries.length,(i)=>i));
        _stage=result.entries.isEmpty?'No additional periods could be generated. Check remaining targets.':'Draft ready for review.';
      });
    }catch(e){if(mounted)setState(()=>_error=_message(e));}
    finally{if(mounted)setState(()=>_busy=false);}
  }

  Future<void> _publish()async{
    final problem=_problem,draft=_draft;
    if(problem==null||draft==null||_selected.isEmpty||_busy||_stale)return;
    final selected=problem.validate([for(var i=0;i<draft.entries.length;i++)if(_selected.contains(i))draft.entries[i]]);
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('Publish selected periods?'),
      content:Text('Add '+selected.entries.length.toString()+' teaching periods to the active timetable. Existing periods remain unchanged. '+selected.remaining.toString()+' requested periods will remain unscheduled. Saving uses versioned writes; registered schools publish in atomic batches of up to 200 periods. If another user changes the timetable, publishing stops.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Review')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Publish'))]));
    if(ok!=true||!mounted)return;
    setState((){_busy=true;_saved=0;_error=null;_stage='Publishing…';});
    try{
      final count=await widget.repository.addDraft(widget.yearId,selected.entries,expectedRevision:widget.revision,schedule:widget.schedule,
        onSaved:(n){if(mounted)setState(()=>_saved=n);});
      if(!mounted)return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Published '+count.toString()+' periods.')));
      Navigator.pop(context);
    }catch(e){
      if(mounted)setState((){
        _stale=true;_draft=null;_selected.clear();
        _error='Saved '+_saved.toString()+' confirmed periods before publishing stopped. '+_message(e)+' Return to the timetable and refresh before retrying.';
      });
    }finally{if(mounted)setState(()=>_busy=false);}
  }

  Widget _number(String label,TextEditingController controller)=>SizedBox(width:145,child:TextField(
    controller:controller,enabled:!_busy&&!_stale,keyboardType:TextInputType.number,
    style:const TextStyle(fontSize:13),decoration:InputDecoration(labelText:label,isDense:true),
    onChanged:(_)=>_changed((){})));
  Widget _timeButton(String label,int minute,String field)=>OutlinedButton.icon(
    onPressed:_busy||_stale?null:()=>_time(field),icon:const Icon(Icons.schedule,size:16),label:Text(label+' '+timetableClock(minute),style:const TextStyle(fontSize:12)));

  @override Widget build(BuildContext context){
    final vault=AiVault.instance;
    final configured=AiVault.owner&&vault.unlocked?vault.data.configured:<AiProviderConfig>[];
    final eligible=AiVault.owner&&vault.unlocked?vault.data.candidates():<AiProviderConfig>[];
    final canAi=eligible.isNotEmpty&&(_provider==null||eligible.any((c)=>c.provider==_provider));
    final compact=MediaQuery.sizeOf(context).width<600;
    final classes=<String,List<TimetableDemand>>{};
    for(final d in widget.demands)classes.putIfAbsent(d.classId,()=>[]).add(d);
    final draft=_draft,problem=_problem;
    final previewClasses=<String,String>{if(draft!=null)for(final row in draft.entries)syllabusText(row['classId']):syllabusText(row['className'])};
    final enabled=!_busy&&!_stale;
    return PopScope(canPop:!_busy,child:Scaffold(
      appBar:AppBar(title:Text('Generate '+(daily?'daily':'weekly')+' timetable',style:TextStyle(fontSize:compact?17:21))),
      body:ListView(padding:EdgeInsets.all(compact?10:16),children:[
        Text('Choose generation method',style:Theme.of(context).textTheme.titleMedium),
        RadioGroup<bool>(groupValue:_useAi,onChanged:(v){if(enabled&&v!=null&&(widget.repository.repo.tenant==null||!v))_changed(()=>_useAi=v);},child:Column(children:[
          const RadioListTile<bool>(value:false,dense:true,title:Text('Automatic local generator'),subtitle:Text('No AI key, API charge or internet generation required.')),
          if(widget.repository.repo.tenant==null)const RadioListTile<bool>(value:true,dense:true,title:Text('AI-assisted generator'),subtitle:Text('Uses the configured AI provider and validates the returned timetable.')),
        ])),
        if(_useAi)...[
          if(!AiVault.owner)const Text('AI credentials are owner-only. Use the local generator.'),
          if(AiVault.owner)OutlinedButton.icon(onPressed:enabled?_openAiSettings:null,icon:const Icon(Icons.settings_outlined,size:18),label:Text(vault.unlocked?'Manage configured AI models':'Unlock saved AI models')),
          if(AiVault.owner&&!vault.unlocked)const Text('Saved credentials are encrypted. Unlock your vault using the button above, then return to this timetable.'),
          if(AiVault.owner&&vault.unlocked)...[
            Text(eligible.length.toString()+' ready of '+configured.length.toString()+' configured · '+(vault.data.freeOnly?'Free-only mode':'Paid models permitted'),style:const TextStyle(fontSize:12)),
            if(configured.isEmpty)const Text('No models configured. Open AI settings and save an enabled model.'),
            for(final c in configured)if(vault.data.blockedReason(c.provider)!=null)
              Text(aiProviders[c.provider]!+' · '+vault.data.blockedReason(c.provider)!,style:TextStyle(fontSize:12,color:Theme.of(context).colorScheme.error)),
            DropdownButtonFormField<String>(key:ValueKey((_provider??'')+configured.map((c)=>c.provider+c.model+(vault.data.blockedReason(c.provider)??'')).join('|')),initialValue:configured.any((c)=>c.provider==_provider)?_provider??'':'',
              isExpanded:true,style:Theme.of(context).textTheme.bodySmall,
              decoration:const InputDecoration(labelText:'Configured AI model',isDense:true),
              items:[DropdownMenuItem(value:'',enabled:eligible.isNotEmpty,child:Text(eligible.isEmpty?'Automatic · no available provider':'Automatic · '+aiProviders[eligible.first.provider]!+' · '+eligible.first.model,overflow:TextOverflow.ellipsis)),
                for(final c in configured)DropdownMenuItem(value:c.provider,enabled:eligible.any((a)=>a.provider==c.provider),child:Text(aiProviders[c.provider]!+' · '+c.model+(eligible.any((a)=>a.provider==c.provider)?'':' · Blocked'),overflow:TextOverflow.ellipsis))],
              onChanged:enabled?(v)=>_changed((){_provider=v==''?null:v;_consent=false;}):null),
            if(vault.data.fallback)const Text('Enabled fallback providers may also receive the anonymous constraints.'),
            CheckboxListTile(dense:true,contentPadding:EdgeInsets.zero,value:_consent,onChanged:enabled?(v)=>_changed(()=>_consent=v==true):null,
              title:const Text('Allow AI to receive anonymous scheduling constraints.',style:TextStyle(fontSize:13)),
              subtitle:const Text('Only temporary class, subject and teacher aliases, time slots and period counts are sent. No employee names, student records or API keys in the prompt.',style:TextStyle(fontSize:12))),
          ],
        ],
        const Divider(),
        Text('School schedule',style:Theme.of(context).textTheme.titleMedium),
        if(daily)Text('Repeating template · '+widget.schedule.recurrence),
        if(!daily)Wrap(spacing:6,runSpacing:4,children:[
          for(var day=1;day<=7;day++)FilterChip(label:Text(_days[day-1].substring(0,3),style:const TextStyle(fontSize:12)),
            selected:_daysSelected.contains(day),onSelected:enabled?(v)=>_changed((){if(v){_daysSelected.add(day);}else{_daysSelected.remove(day);}}):null),
        ]),
        Wrap(spacing:8,runSpacing:8,crossAxisAlignment:WrapCrossAlignment.center,children:[
          _timeButton('Starts',_start,'start'),_timeButton('Ends',_end,'end'),_number('Period minutes',_duration),
        ]),
        if(!daily&&_daysSelected.contains(5))...[
          SwitchListTile(dense:true,contentPadding:EdgeInsets.zero,title:const Text('Friday half day'),subtitle:const Text('Use a separate Friday closing time.',style:TextStyle(fontSize:12)),value:_fridayHalfDay,onChanged:enabled?(v)=>_changed(()=>_fridayHalfDay=v):null),
          if(_fridayHalfDay)_timeButton('Friday ends',_fridayEnd,'friday'),
          if(_fridayHalfDay&&widget.existing.any((r)=>r['weekday']==5&&(r['endMinute'] as int)>_fridayEnd))
            Text('Existing Friday periods after closing time are preserved. Edit or remove them from the published timetable if needed.',style:TextStyle(fontSize:12,color:Theme.of(context).colorScheme.error)),
        ],
        SwitchListTile(dense:true,contentPadding:EdgeInsets.zero,title:const Text('Include break'),value:_breakEnabled,
          onChanged:enabled?(v)=>_changed(()=>_breakEnabled=v):null),
        if(_breakEnabled)Wrap(spacing:8,runSpacing:8,children:[_timeButton('Break starts',_breakStart,'break'),_number('Break minutes',_breakDuration)]),
        const Divider(),
        Text(daily?'Daily subject targets':'Weekly subject targets',style:Theme.of(context).textTheme.titleMedium),
        Text(daily?'Daily suggestions are weekly catalog targets divided by working days and rounded up. Adjust them for the repeating day. Existing template periods count toward each target.':'Defaults come from the class subject catalog. Adjust the totals for this draft. Existing periods count toward each target.',style:const TextStyle(fontSize:12)),
        for(final group in classes.values)Card(child:ExpansionTile(
          title:Text(group.first.className,style:const TextStyle(fontSize:14,fontWeight:FontWeight.w600)),
          subtitle:Text(group.length.toString()+' subjects',style:const TextStyle(fontSize:11)),
          children:[for(final d in group)Padding(padding:const EdgeInsets.fromLTRB(12,5,12,5),child:Row(crossAxisAlignment:CrossAxisAlignment.center,children:[
            Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
              Text(d.subject,style:const TextStyle(fontSize:13,fontWeight:FontWeight.w600)),
              Text(d.assignments.isEmpty?'No active teacher assigned':d.assignments.map((a)=>_teacher(a.staffId)).join(' / '),style:const TextStyle(fontSize:11),maxLines:3,overflow:TextOverflow.ellipsis),
              Text(_existingCount(d).toString()+' existing periods',style:const TextStyle(fontSize:11)),
            ])),
            const SizedBox(width:8),
            SizedBox(width:76,child:TextFormField(key:ValueKey(d.key),initialValue:_targets[d.key],enabled:enabled,
              style:const TextStyle(fontSize:13),keyboardType:TextInputType.number,
              decoration:InputDecoration(labelText:daily?'Daily':'Weekly',isDense:true),
              onChanged:(v)=>_changed(()=>_targets[d.key]=v))),
          ]))],
        )),
        const SizedBox(height:8),
        if(_useAi&&(!canAi||!_consent))Text(!AiVault.owner?'AI requires the owner account.':!vault.unlocked?'Unlock saved models to generate.':!canAi?'No ready model selected. Check the model status above.':'Confirm the anonymous data transfer to continue.',style:TextStyle(fontSize:12,color:Theme.of(context).colorScheme.onSurfaceVariant)),
        FilledButton.icon(onPressed:enabled&&(!_useAi||AiVault.owner)?_generate:null,
          icon:Icon(_useAi?Icons.auto_awesome:Icons.calendar_month,size:18),label:Text(_useAi?'Generate with AI':'Generate automatically')),
        if(_busy)const LinearProgressIndicator(),
        if(_stage!=null)Padding(padding:const EdgeInsets.symmetric(vertical:6),child:Text(_stage!+(_saved>0?' · '+_saved.toString()+' saved':''))),
        if(_error!=null)Text(_error!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
        if(draft!=null&&problem!=null)...[
          const Divider(),
          Text('Review timetable draft',style:Theme.of(context).textTheme.titleLarge),
          Text(draft.entries.length.toString()+' new periods · '+draft.remaining.toString()+' unscheduled',style:const TextStyle(fontWeight:FontWeight.bold)),
          if(draft.remaining>0)Card(child:Padding(padding:const EdgeInsets.all(10),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            const Text('Unscheduled targets',style:TextStyle(fontWeight:FontWeight.w600)),
            const Text('Adjust working hours or teacher assignments, or try the other generator. A partial draft does not mean scheduling is mathematically impossible.',style:TextStyle(fontSize:12)),
            for(final d in problem.demands)if(draft.missing.containsKey(d.key))
              Text(d.className+' · '+d.subject+': '+draft.missing[d.key].toString()+(d.assignments.isEmpty?' (no teacher)':''),style:const TextStyle(fontSize:12)),
          ]))),
          if(draft.entries.isNotEmpty)...[
            DropdownButtonFormField<String>(key:ValueKey('preview-'+_previewClass),initialValue:_previewClass,isExpanded:true,
              decoration:const InputDecoration(labelText:'Preview class',isDense:true),style:Theme.of(context).textTheme.bodySmall,
              items:[const DropdownMenuItem(value:'',child:Text('All classes')),for(final e in previewClasses.entries)DropdownMenuItem(value:e.key,child:Text(e.value,overflow:TextOverflow.ellipsis))],
              onChanged:enabled?(v)=>setState(()=>_previewClass=v??''):null),
            CheckboxListTile(dense:true,value:_selected.length==draft.entries.length,onChanged:enabled?(v)=>setState((){
              _selected.clear();if(v==true)_selected.addAll(List.generate(draft.entries.length,(i)=>i));
            }):null,title:Text('Select all ('+_selected.length.toString()+'/'+draft.entries.length.toString()+')')),
            for(var day=1;day<=7;day++)if(draft.entries.any((r)=>r['weekday']==day&&(_previewClass.isEmpty||r['classId']==_previewClass)))Card(child:ExpansionTile(initiallyExpanded:true,
              title:Text(daily?'Repeating day':_days[day-1],style:const TextStyle(fontSize:14,fontWeight:FontWeight.w600)),children:[
                for(var i=0;i<draft.entries.length;i++)if(draft.entries[i]['weekday']==day&&(_previewClass.isEmpty||draft.entries[i]['classId']==_previewClass))
                  CheckboxListTile(dense:true,controlAffinity:ListTileControlAffinity.leading,value:_selected.contains(i),onChanged:enabled?(v)=>setState((){if(v==true){_selected.add(i);}else{_selected.remove(i);}}):null,
                    title:Text(syllabusText(draft.entries[i]['className'])+' · '+syllabusText(draft.entries[i]['subject']),style:TextStyle(fontSize:compact?13:15)),
                    subtitle:Text(timetableClock(draft.entries[i]['startMinute'] as int)+'–'+timetableClock(draft.entries[i]['endMinute'] as int)+' · '+_teacher(syllabusText(draft.entries[i]['staffId'])),style:TextStyle(fontSize:compact?11:13))),
              ])),
            FilledButton.icon(onPressed:enabled&&_selected.isNotEmpty?_publish:null,icon:const Icon(Icons.check,size:18),label:Text('Publish '+_selected.length.toString()+' selected periods')),
          ],
        ],
        if(_stale)OutlinedButton(onPressed:_busy?null:()=>Navigator.pop(context),child:const Text('Return and refresh')),
      ]),
    ));
  }
}
