import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../data/examination_repository.dart';
import '../data/school_repository.dart';
import '../data/class_subject_repository.dart';
import '../data/staff_repository.dart';
import '../data/school_errors.dart';
import 'paper_math_widgets.dart';
import 'math_question_wizard.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../data/exam_paper.dart';
import '../data/exam_authoring_repository.dart';
import '../data/exam_paper_pdf.dart';
import '../data/school_tenant_scope.dart';
import '../data/school_print_identity.dart';
import '../data/admission_storage.dart';
import 'school_print_wizard.dart';

class ExamPaperPanel extends StatefulWidget {
  const ExamPaperPanel({super.key,required this.role,this.staffId,this.tenant});
  final SchoolTenantScope? tenant;
  final String role;
  final String? staffId;
  @override
  State<ExamPaperPanel> createState()=>_ExamPaperPanelState();
}

class _ExamPaperPanelState extends State<ExamPaperPanel> with AutomaticKeepAliveClientMixin {
  final _uid=FirebaseAuth.instance.currentUser?.uid;
  final _title=TextEditingController(text:'Examination'),_class=TextEditingController(),
    _subject=TextEditingController(),_duration=TextEditingController(),_instructions=TextEditingController();
  final _bank=<PaperQuestion>[];
  String _language='English';
  String? _notice;
  bool _busy=false;
  double _fontSize=11;
  int _step=0;
  String? _selected;
  Map<String,dynamic>? _paper;
  DateTime? _date;
  Map<String,dynamic>? _manualSelection;
  bool _termReady=false,_manualMode=false;
  Set<String> _eligibleIds={};
  CollectionReference<Map<String,dynamic>> _collection(String name)=>widget.tenant?.collection(name)??FirebaseFirestore.instance.collection(name);
  late var _papers=_query().snapshots(includeMetadataChanges:true).asyncMap(_eligibleRows);
  void _refreshPapers(){
    if(!mounted)return;
    setState((){_termReady=false;_papers=_query().snapshots(includeMetadataChanges:true).asyncMap(_eligibleRows);});
  }
  Future<bool> _unmarked(DocumentSnapshot<Map<String,dynamic>> doc)async{
    final data=doc.data();
    if(data==null||!eligibleScheduledTermPaper(data,DateTime.now()))return false;
    if(widget.tenant!=null){if(!_valid||data['cycleId'] is! String)return false;final c=await _collection('exam_term_cycles').doc(data['cycleId'] as String).get(const GetOptions(source:Source.server));final cycle=c.data();if(c.metadata.isFromCache||cycle?['status']!='active'||!examStrings(cycle?['paperIds']).contains(doc.id)||(cycle?['excludedDates'] as Map?)?.containsKey(data['examDate'])==true)return false;}
    if(widget.tenant==null&&!paperNeedsLegacyMarksCheck(data))return true;
    final marks=await doc.reference.collection('marks').limit(1).get(const GetOptions(source:Source.server));
    return marks.docs.isEmpty;
  }
  Future<List<QueryDocumentSnapshot<Map<String,dynamic>>>?> _eligibleRows(QuerySnapshot<Map<String,dynamic>> snapshot)async{
    if(snapshot.metadata.isFromCache||snapshot.metadata.hasPendingWrites)return null;
    final candidates=snapshot.docs.where((d)=>eligibleScheduledTermPaper(d.data(),DateTime.now())&&
      _className(d.data()).isNotEmpty&&_v(d.data(),'subject').isNotEmpty).toList();
    final checked=<QueryDocumentSnapshot<Map<String,dynamic>>>[];
    for(var i=0;i<candidates.length;i+=12){
      final batch=candidates.skip(i).take(12).toList();
      final valid=await Future.wait(batch.map(_unmarked));
      for(var j=0;j<batch.length;j++){if(valid[j])checked.add(batch[j]);}
    }
    checked.sort((a,b)=>_v(a.data(),'examDate').compareTo(_v(b.data(),'examDate')));
    return checked;
  }
  Query<Map<String,dynamic>> _query(){
    final q=_collection('examinations');
    return widget.role=='teacher'?q.where('staffId',isEqualTo:widget.staffId??'').where('active',isEqualTo:true):q.where('kind',isEqualTo:'term').where('active',isEqualTo:true);
  }
  String _v(Map<String,dynamic> p,String k)=>(p[k]??'').toString();
  String _name(Map<String,dynamic> p)=>_v(p,'sessionTitle').isEmpty?_v(p,'title'):_v(p,'sessionTitle');
  String _className(Map<String,dynamic> p)=>_v(p,'className').isEmpty?_v(p,'classId'):_v(p,'className');
  void _clear(){
    _bank.clear();
  }
  void _reset(){
    _manualSelection=null;
    _fontSize=11;
    _clear();_selected=null;_paper=null;_date=null;_title.clear();_class.clear();_subject.clear();
    _duration.clear();_instructions.clear();_language='English';_step=0;
  }
  Future<bool> _choose(String id,Map<String,dynamic> p)async{
    if(_selected==id)return true;
    if(_bank.isNotEmpty){
      final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Change term paper?'),
        content:const Text('The current temporary questions will be discarded.'),
        actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Change'))]));
      if(ok!=true||!_valid)return false;
    }
    setState((){
      _clear();_selected=id;_paper=p;_title.text=_name(p);_class.text=_className(p);_subject.text=_v(p,'subject');
      _duration.text=p['durationMinutes'] is num?_v(p,'durationMinutes')+' minutes':'';
      _instructions.text=_v(p,'instructions');_date=null;
      _language=_subject.text.toLowerCase().contains('urdu')||_subject.text.contains('اردو')?'Urdu':'English';
    });
    return true;
  }
  Widget _choosePaper()=>StreamBuilder<List<QueryDocumentSnapshot<Map<String,dynamic>>>?>(
    stream:_papers,builder:(context,snapshot){
      _termReady=false;_manualMode=false;_eligibleIds={};
      if(snapshot.hasError)return Column(children:[Text(schoolErrorMessage(snapshot.error!)),TextButton.icon(onPressed:_refreshPapers,icon:const Icon(Icons.refresh),label:const Text('Retry'))]);
      if(!snapshot.hasData||snapshot.connectionState==ConnectionState.waiting)return Column(children:[
        const Center(child:CircularProgressIndicator()),const SizedBox(height:12),
        const Text('Checking active term papers and recorded marks…'),
        TextButton(onPressed:_refreshPapers,child:const Text('Retry connection')),
      ]);
      final rows=snapshot.data!.where((d)=>eligibleScheduledTermPaper(d.data(),DateTime.now())).toList();
      _termReady=true;_eligibleIds=rows.map((d)=>d.id).toSet();_manualMode=rows.isEmpty;
      if(rows.isEmpty)return _ManualTermForm(role:widget.role,staffId:widget.staffId,tenant:widget.tenant,onSelection:(data)=>_manualSelection=data,
        initial:_selected?.startsWith('local:')==true?_paper:null);
      return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        const Text('Choose an active term paper with no uploaded marks. Completed, overdue and marked papers are hidden.'),
        for(final row in rows)Card(child:ListTile(selected:_selected==row.id,
          leading:Icon(_selected==row.id?Icons.radio_button_checked:Icons.radio_button_off),
          title:Text(_name(row.data())),subtitle:Text(_className(row.data())+' · '+_v(row.data(),'subject')+' · '+_v(row.data(),'examDate')),
          onTap:_busy?null:()async{await _choose(row.id,row.data());})),
      ]);
    });
  void _formatInstruction(bool bold){
    final value=_instructions.value,sel=value.selection;
    final a=sel.isValid?sel.start:value.text.length,b=sel.isValid?sel.end:value.text.length;
    if(bold){
      final selected=value.text.substring(a,b),replacement='**'+(a==b?'Bold text':selected)+'**';
      _instructions.value=TextEditingValue(text:value.text.replaceRange(a,b,replacement),selection:TextSelection(baseOffset:a+2,extentOffset:a+replacement.length-2));
    }else{
      final start=a==0?0:value.text.lastIndexOf('\n',a-1)+1;
      final end=value.text.indexOf('\n',b),stop=end<0?value.text.length:end;
      final replacement=value.text.substring(start,stop).split('\n').map((s)=>s.startsWith('- ')?s:'- '+s).join('\n');
      _instructions.value=TextEditingValue(text:value.text.replaceRange(start,stop,replacement),selection:TextSelection.collapsed(offset:start+replacement.length));
    }
    setState((){});
  }
  Future<void> _pickDate()async{
    final value=await showDatePicker(context:context,initialDate:_date??DateTime.tryParse(_v(_paper??{},'examDate'))??DateTime.now(),firstDate:DateTime(2000),lastDate:DateTime(2100,12,31));
    if(value!=null&&_valid)setState(()=>_date=value);
  }
  Future<void> _next()async{
    if(_busy||!_valid)return;
    if(_step==0){
      if(!_termReady){_message('Active examination verification is not complete.');return;}
      if(_manualMode){
        final data=_manualSelection;
        if(data==null){_message('Enter the term name and select a class and subject.');return;}
        final id='local:'+jsonEncode([data['sessionTitle'],data['classId'],data['subject']]);
        if(!await _choose(id,data)||!_valid)return;
      }else{
        if(_selected==null||!_eligibleIds.contains(_selected)){_message('Select an eligible term paper first.');return;}
        setState(()=>_busy=true);
        try{
          final fresh=await _collection('examinations').doc(_selected!).get(const GetOptions(source:Source.server));
          if(!await _unmarked(fresh)){
            _message('This paper has ended or now has marks. Choose another paper.');_refreshPapers();return;
          }
          if(!_valid)return;
        }catch(e){_message(schoolErrorMessage(e));return;}
        finally{if(mounted)setState(()=>_busy=false);}
      }
    }
    if(_step==1&&_duration.text.trim().isEmpty){_message('Enter paper time or duration.');return;}
    if(_step==2&&_instructions.text.length>1800){_message('Instructions are limited to 1800 characters.');return;}
    if(_valid)setState((){_step++;_notice=null;});
  }
  Future<void> _currentQuestions()async{
    await showDialog<void>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,refresh)=>AlertDialog(
      title:Text('Current questions · '+_draft.totalMarks.toString()+' marks'),
      content:SizedBox(width:640,child:SingleChildScrollView(child:Column(children:[
        if(_bank.isEmpty)const Text('No confirmed questions yet.'),
        for(var i=0;i<_bank.length;i++)_question(_bank[i],index:i,refresh:refresh),
      ]))),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Close'))])));
  }
  @override
  bool get wantKeepAlive=>true;
  bool get _valid=>mounted&&_uid!=null&&FirebaseAuth.instance.currentUser?.uid==_uid&&canCreateExamPaper(widget.role)&&(widget.tenant==null||widget.role=='owner'&&widget.tenant!.uid==_uid&&SchoolTenantScope.examAuthoringEnabled&&SchoolTenantScope.examsEnabled);
  bool get _mathSubject=>RegExp(r'math|ریاضی',caseSensitive:false).hasMatch(_subject.text);
  bool get _urdu=>_language=='Urdu';
  PaperDraft get _draft=>PaperDraft(title:_title.text.trim(),className:_class.text.trim(),
    subject:_subject.text.trim(),duration:_duration.text.trim(),instructions:_instructions.text.trim(),
    date:_date==null?'':examDateKey(_date!),language:_language,questions:List.of(_bank));
  void _message(String text){if(mounted)setState(()=>_notice=text);}
  @override
  void dispose(){
    for(final c in [_title,_class,_subject,_duration,_instructions]){c.dispose();}
    super.dispose();
  }
  Future<void> _edit({PaperQuestion? question,int? index})async{
    if(!_valid||_busy)return;
    final result=(_mathSubject||question?.type=='Mathematics')
      ?await Navigator.of(context).push<PaperQuestion>(MaterialPageRoute(builder:(_)=>MathQuestionWizard(question:question,urdu:_urdu)))
      :await showDialog<PaperQuestion>(context:context,builder:(_)=>_QuestionEditor(question:question,urdu:_urdu));
    if(result==null||!_valid)return;
    if(index==null&&_bank.length>=200){_message('Question bank is limited to 200 questions.');return;}
    setState((){if(index==null){_bank.add(result);}else{_bank[index]=result;}});
  }
  String get _bankScope=>jsonEncode([_v(_paper??{},'classId'),_subject.text.trim()]);
  Future<void> _saveDraft()async{
    if(!_valid||_busy||_selected==null)return;
    setState(()=>_busy=true);
    try{
      final repo=ExamAuthoringRepository(tenant:widget.tenant),scope=_selected!;
      final previous=await repo.load('draft',scope);
      if(!_valid)return;
      if(previous.$1!=null){
        final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
          title:const Text('Replace saved draft?'),content:const Text('The previous saved draft will be replaced by the current paper.'),
          actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),
            FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Replace'))]));
        if(ok!=true||!_valid)return;
      }
      await repo.saveDraft(scope,_draft,previous.$2);
      if(_valid)_message('Private draft saved. It can be reopened on another signed-in device.');
    }catch(e){_message(schoolErrorMessage(e));}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  Future<void> _loadDraft()async{
    if(!_valid||_busy||_selected==null)return;
    setState(()=>_busy=true);
    try{
      final loaded=(await ExamAuthoringRepository(tenant:widget.tenant).load('draft',_selected!)).$1;
      if(!_valid)return;
      if(loaded==null){_message('No saved draft for this paper.');return;}
      if(loaded.className!=_class.text.trim()||loaded.subject!=_subject.text.trim()){
        _message('Saved draft no longer matches this paper.');return;
      }
      final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
        title:const Text('Load saved draft?'),content:Text('${loaded.questions.length} questions · ${loaded.totalMarks} marks. Replace the current temporary paper?'),
        actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),
          FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Load'))]));
      if(ok!=true||!_valid)return;
      setState((){
        _duration.text=loaded.duration;_instructions.text=loaded.instructions;
        _date=DateTime.tryParse(loaded.date);_language=loaded.language;
        _bank..clear()..addAll(loaded.questions);_notice='Saved draft restored.';
      });
    }catch(e){_message(schoolErrorMessage(e));}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  Future<void> _saveQuestions()async{
    if(!_valid||_busy||_bank.isEmpty)return;
    setState(()=>_busy=true);
    try{
      final added=await ExamAuthoringRepository(tenant:widget.tenant).addQuestions(_bankScope,List.of(_bank));
      if(_valid)_message('$added new question(s) saved in your private class and subject bank.');
    }catch(e){_message(schoolErrorMessage(e));}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  Future<void> _chooseBankQuestions()async{
    if(!_valid||_busy)return;
    setState(()=>_busy=true);
    try{
      final bank=(await ExamAuthoringRepository(tenant:widget.tenant).load('bank',_bankScope)).$1;
      if(!_valid)return;
      final questions=bank?.questions??[];
      if(questions.isEmpty){_message('No saved questions for this class and subject.');return;}
      final selected=<int>{};
      String search='';
      final result=await showDialog<List<PaperQuestion>>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,refresh)=>AlertDialog(
        title:const Text('Private question bank'),
        content:SizedBox(width:560,height:430,child:Column(children:[
          TextField(decoration:const InputDecoration(prefixIcon:Icon(Icons.search),hintText:'Search questions or type'),onChanged:(v)=>refresh(()=>search=v.toLowerCase())),
          Expanded(child:ListView(children:[for(var i=0;i<questions.length;i++)
            if((questions[i].type+' '+questions[i].text).toLowerCase().contains(search))
              CheckboxListTile(value:selected.contains(i),title:Text(questions[i].text,maxLines:3,overflow:TextOverflow.ellipsis),
                subtitle:Text('${questions[i].type} · ${questions[i].marks} marks'),
                onChanged:(v)=>refresh((){if(v==true){selected.add(i);}else{selected.remove(i);}}))])),
        ])),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),
          FilledButton(onPressed:selected.isEmpty?null:()=>Navigator.pop(ctx,[for(var i=0;i<questions.length;i++)if(selected.contains(i))questions[i]]),child:Text('Add ${selected.length}'))])));
      if(result==null||!_valid)return;
      if(_bank.length+result.length>200){_message('A paper can contain at most 200 questions.');return;}
      setState(()=>_bank.addAll(result));
    }catch(e){_message(schoolErrorMessage(e));}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  Future<void> _preview({bool finish=false,bool answerKey=false})async{
    if(!_valid||_busy)return;
    final sourceRoute=ModalRoute.of(context);
    final navigator=Navigator.of(context);
    setState(()=>_busy=true);
    try{
      final draft=PaperDraft.parse(jsonEncode(_draft.toJson()));
      if(_selected!=null&&!_selected!.startsWith('local:')){
        final fresh=await _collection('examinations').doc(_selected!).get(const GetOptions(source:Source.server));
        if(!await _unmarked(fresh))throw const FormatException('Paper is no longer eligible. Return to selection.');
      }
      RegisteredPrintIdentity? branding;Uint8List? logo;
      if(widget.tenant!=null){final verified=await SchoolTenantScope.verifyOwner(schoolId:widget.tenant!.schoolId);if(verified.uid!=_uid)throw StateError('School session changed.');branding=RegisteredPrintIdentity.fromData(await verified.registeredIdentity());final storage=AdmissionStorage(tenant:verified);try{logo=await storage.downloadSchoolLogoIfPresent();}finally{storage.close();}}
      final bytes=await ExamPaperPdf.build(draft,fontSize:_fontSize,answerKey:answerKey,branding:branding,registeredLogo:logo);
      if(!_valid||!navigator.mounted||sourceRoute?.isCurrent==false)return;
      final route=PageRouteBuilder<bool>(
        transitionDuration:Duration.zero,reverseTransitionDuration:Duration.zero,
        pageBuilder:(_,__,___)=>SchoolPrintWizard(bytes:bytes,name:draft.title+' - '+draft.subject+(answerKey?' - Answer key':''),finishPaper:finish,
          paperFontSize:_fontSize,rebuildPaper:(size)async{if(!_valid)throw StateError('School session changed.');if(widget.tenant!=null){final verified=await SchoolTenantScope.verifyOwner(schoolId:widget.tenant!.schoolId);if(verified.uid!=_uid)throw StateError('School session changed.');}return ExamPaperPdf.build(draft,fontSize:size,answerKey:answerKey,branding:branding,registeredLogo:logo);},
          onPaperFontSizeChanged:(size){if(_valid)_fontSize=size;}),
      );
      final done=await navigator.push<bool>(route);
      await route.completed;
      if(done==true&&finish&&_valid)setState((){_reset();_notice='Paper completed. Temporary questions cleared.';});
    }catch(e){_message(e is FormatException?e.message.toString():'Could not generate the PDF. Check the question lengths and characters.');}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  Widget _field(TextEditingController c,String label,{int lines=1,int max=100,bool secret=false})=>TextField(
    controller:c,enabled:!_busy,maxLength:max,maxLines:lines,obscureText:secret,
    decoration:InputDecoration(labelText:label,border:const OutlineInputBorder(),counterText:''));
  Widget _question(PaperQuestion q,{required int index,StateSetter? refresh})=>Card(child:InkWell(onTap:_busy?null:()=>_edit(question:q,index:index),child:Padding(padding:const EdgeInsets.all(10),
    child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      Text(q.type+' · '+q.marks.toString()+' marks',style:Theme.of(context).textTheme.labelMedium),
      PaperFormattedText(q.text,urdu:_urdu),
      for(final option in q.options)PaperFormattedText('• '+option,urdu:_urdu),
      if(q.answer.isNotEmpty)PaperFormattedText('Answer: '+q.answer,urdu:_urdu),
      Wrap(spacing:4,children:[
        ...[
          TextButton.icon(onPressed:_busy?null:()async{await _edit(question:q,index:index);if(mounted)refresh?.call((){});},icon:const Icon(Icons.edit),label:const Text('Edit')),
          IconButton(tooltip:'Move up',onPressed:_busy||index==0?null:(){setState((){_bank.removeAt(index);_bank.insert(index-1,q);});refresh?.call((){});},icon:const Icon(Icons.arrow_upward)),
          IconButton(tooltip:'Move down',onPressed:_busy||index==_bank.length-1?null:(){setState((){_bank.removeAt(index);_bank.insert(index+1,q);});refresh?.call((){});},icon:const Icon(Icons.arrow_downward)),
          IconButton(tooltip:'Duplicate question',onPressed:_busy||_bank.length>=200?null:(){setState(()=>_bank.insert(index+1,q));refresh?.call((){});},icon:const Icon(Icons.copy_outlined)),
          IconButton(tooltip:'Delete question',onPressed:_busy?null:(){setState(()=>_bank.removeAt(index));refresh?.call((){});},icon:const Icon(Icons.delete_outline)),
        ],
      ]),
    ]))));
  @override
  Widget build(BuildContext context){
    super.build(context);
    if(!_valid)return const Center(child:Text('Paper creator is not available for this account.'));
    final labels=['Select term paper','Paper timing','Instructions','Paper date','Add questions'];
    return Column(children:[
      if(_busy)const LinearProgressIndicator(),
      Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        Text('Step '+(_step+1).toString()+' of 5 · '+labels[_step],style:Theme.of(context).textTheme.titleMedium),
        const SizedBox(height:6),LinearProgressIndicator(value:(_step+1)/5),
        if(_paper!=null)Text(_title.text+' · '+_class.text+' · '+_subject.text),
      ])),
      if(_notice!=null)Padding(padding:const EdgeInsets.symmetric(horizontal:12),child:Text(_notice!)),
      Expanded(child:ListView(key:ValueKey(_step),padding:const EdgeInsets.all(12),children:[
        if(_step==0)_choosePaper(),
        if(_step==1)...[
          _field(_duration,'Paper duration / time (e.g. 90 minutes)'),
          const SizedBox(height:12),
          DropdownButtonFormField<String>(initialValue:_language,decoration:const InputDecoration(labelText:'Paper language'),
            items:paperLanguages.map((v)=>DropdownMenuItem(value:v,child:Text(v))).toList(),
            onChanged:_busy?null:(v){if(v!=null)setState(()=>_language=v);}),
          const Text('Timing is suggested from the schedule; changes affect the PDF only.'),
        ],
        if(_step==2)...[
          const Text('Optional instructions. Select text and press Bold, or add bullets to selected lines.'),
          Wrap(children:[
            IconButton(tooltip:'Bold',onPressed:()=>_formatInstruction(true),icon:const Icon(Icons.format_bold)),
            IconButton(tooltip:'Bullets',onPressed:()=>_formatInstruction(false),icon:const Icon(Icons.format_list_bulleted)),
          ]),
          TextField(controller:_instructions,textDirection:_urdu?TextDirection.rtl:TextDirection.ltr,style:_urdu?const TextStyle(fontFamily:'PaperNastaliq',height:2,locale:Locale('ur','PK')):null,maxLines:6,maxLength:1800,onChanged:(_)=>setState((){}),
            decoration:const InputDecoration(labelText:'Instructions',border:OutlineInputBorder())),
          if(_instructions.text.trim().isNotEmpty)...[const Text('Preview'),PaperInstructionPreview(_instructions.text,urdu:_urdu)],
        ],
        if(_step==3)...[
          const Text('Choose a date for the PDF or skip it.'),
          ListTile(title:Text(_date==null?'No date selected':examDateKey(_date!)),trailing:const Icon(Icons.calendar_month),onTap:_pickDate),
          if(DateTime.tryParse(_v(_paper??{},'examDate'))!=null)TextButton(onPressed:()=>setState(()=>_date=DateTime.parse(_v(_paper!,'examDate'))),child:const Text('Use scheduled date')),
        ],
        if(_step==4)...[
          Text(_bank.length.toString()+' confirmed questions · '+_draft.totalMarks.toString()+' marks',style:Theme.of(context).textTheme.titleMedium),
          if(_paper?['maxMarks'] is num)Text('Scheduled marks: '+_v(_paper!,'maxMarks')),
          const Text('Save a private draft or reuse questions for this class and subject. The saved library is separate from the published examination.'),
          Wrap(spacing:8,runSpacing:4,children:[
            OutlinedButton.icon(onPressed:_busy?null:_saveDraft,icon:const Icon(Icons.save_outlined),label:const Text('Save draft')),
            OutlinedButton.icon(onPressed:_busy?null:_loadDraft,icon:const Icon(Icons.folder_open),label:const Text('Load draft')),
            OutlinedButton.icon(onPressed:_busy||_bank.isEmpty?null:_saveQuestions,icon:const Icon(Icons.library_add_outlined),label:const Text('Save to bank')),
            OutlinedButton.icon(onPressed:_busy?null:_chooseBankQuestions,icon:const Icon(Icons.library_books_outlined),label:const Text('Question bank')),
            OutlinedButton.icon(onPressed:_busy||_bank.isEmpty?null:()=>_preview(answerKey:true),icon:const Icon(Icons.key),label:const Text('Answer key')),
          ]),
          Wrap(spacing:8,runSpacing:4,children:[
            FilledButton.icon(onPressed:_busy?null:()=>_edit(),icon:const Icon(Icons.add),label:Text(_mathSubject?'Add math question':'Add question')),
            OutlinedButton.icon(onPressed:_busy?null:_currentQuestions,icon:const Icon(Icons.list_alt),label:const Text('Current questions')),
            OutlinedButton.icon(onPressed:_busy||_bank.isEmpty?null:()=>_preview(),icon:const Icon(Icons.preview),label:const Text('Preview current PDF')),
          ]),
          const SizedBox(height:12),
          if(_bank.isEmpty)const Padding(padding:EdgeInsets.all(20),child:Center(child:Text('No questions yet. Select Add question to begin.'))),
          for(var i=0;i<_bank.length;i++)_question(_bank[i],index:i),
        ],
      ])),
      Padding(padding:const EdgeInsets.all(12),child:Wrap(alignment:WrapAlignment.end,spacing:8,runSpacing:8,children:[
        if(_step>0)OutlinedButton(onPressed:_busy?null:()=>setState((){_step--;_notice=null;}),child:const Text('Back')),
        if(_step==3)TextButton(onPressed:_busy?null:()=>setState((){_date=null;_step=4;_notice=null;}),child:const Text('Skip date')),
        if(_step<4)FilledButton(onPressed:_busy?null:_next,child:const Text('Next')),
        if(_step==4)FilledButton.icon(onPressed:_busy||_bank.isEmpty?null:()=>_preview(finish:true),icon:const Icon(Icons.picture_as_pdf),label:const Text('Finalize paper')),
      ])),
    ]);
  }

}

class _QuestionEditor extends StatefulWidget {
  const _QuestionEditor({this.question,required this.urdu});
  final bool urdu;
  final PaperQuestion? question;
  @override
  State<_QuestionEditor> createState()=>_QuestionEditorState();
}
class _QuestionEditorState extends State<_QuestionEditor>{
  late String _type=widget.question?.type??'Short question';
  late final _text=TextEditingController(text:widget.question?.text??''),
    _marks=TextEditingController(text:(widget.question?.marks??1).toString()),
    _options=TextEditingController(text:widget.question?.options.join('\n')??''),
    _answer=TextEditingController(text:widget.question?.answer??'');
  String? _error;
  @override
  void dispose(){for(final c in [_text,_marks,_options,_answer]){c.dispose();}super.dispose();}
  void _confirm(){
    try{
      final q=PaperQuestion.fromJson({'type':_type,'text':_text.text,'marks':int.tryParse(_marks.text),
        'options':_options.text.split('\n').map((v)=>v.trim()).where((v)=>v.isNotEmpty).toList(),'answer':_answer.text});
      Navigator.pop(context,q);
    }catch(e){setState(()=>_error=e is FormatException?e.message.toString():'Invalid question.');}
  }
  @override
  Widget build(BuildContext context)=>AlertDialog(title:const Text('Review question'),
    content:SizedBox(width:520,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
      DropdownButtonFormField<String>(initialValue:_type,isExpanded:true,
        items:paperQuestionTypes.map((v)=>DropdownMenuItem(value:v,child:Text(v))).toList(),
        onChanged:(v){if(v!=null)setState(()=>_type=v);}),
      TextField(controller:_text,textDirection:widget.urdu?TextDirection.rtl:TextDirection.ltr,style:widget.urdu?const TextStyle(fontFamily:'PaperNastaliq',height:2,locale:Locale('ur','PK')):null,maxLines:5,maxLength:1800,onChanged:(_)=>setState((){}),decoration:const InputDecoration(labelText:'Question')),
      const Align(alignment:Alignment.centerLeft,child:Text('Preview')),
      Container(width:double.infinity,padding:const EdgeInsets.all(10),decoration:BoxDecoration(border:Border.all(color:Theme.of(context).dividerColor)),child:PaperFormattedText(_text.text,urdu:widget.urdu)),
      TextField(controller:_marks,keyboardType:TextInputType.number,inputFormatters:[FilteringTextInputFormatter.digitsOnly],
        decoration:const InputDecoration(labelText:'Marks (1–100)')),
      TextField(controller:_options,textDirection:widget.urdu?TextDirection.rtl:TextDirection.ltr,style:widget.urdu?const TextStyle(fontFamily:'PaperNastaliq',height:2,locale:Locale('ur','PK')):null,maxLines:4,decoration:const InputDecoration(labelText:'Options, one per line (if needed)')),
      TextField(controller:_answer,textDirection:widget.urdu?TextDirection.rtl:TextDirection.ltr,style:widget.urdu?const TextStyle(fontFamily:'PaperNastaliq',height:2,locale:Locale('ur','PK')):null,maxLines:3,maxLength:1200,decoration:const InputDecoration(labelText:'Answer (optional, separate answer key)')),
      if(_error!=null)Text(_error!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
    ]))),
    actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancel')),
      FilledButton(onPressed:_confirm,child:const Text('Confirm question'))]);
}

/// PDF-only term. The teacher path reads only active assigned subjects.
class _ManualTermForm extends StatefulWidget {
  const _ManualTermForm({required this.role,this.staffId,this.initial,required this.onSelection,this.tenant});
  final SchoolTenantScope? tenant;
  final ValueChanged<Map<String,dynamic>?> onSelection;
  final String role;
  final String? staffId;
  final Map<String,dynamic>? initial;
  @override
  State<_ManualTermForm> createState()=>_ManualTermFormState();
}
class _ManualTermFormState extends State<_ManualTermForm>{
  late final _title=TextEditingController(text:(widget.initial?['sessionTitle']??'').toString());
  late String? _classId=widget.initial?['classId']?.toString();
  late String? _subject=widget.initial?['subject']?.toString();
  Map<String,String> _classNames={};
  Map<String,List<String>> _assignedSubjects={};
  List<String> _availableSubjects=[];
  late final Future<Map<String,String>> _classes=_loadClasses();
  Future<List<String>>? _subjects;
  bool get _teacher=>widget.role=='teacher';
  Future<Map<String,String>> _loadClasses()async{
    final names=<String,String>{};
    if(_teacher){
      final staffId=widget.staffId;
      if(staffId==null||staffId.isEmpty)return names;
      final assignments=await StaffRepository().watchAssignmentsForStaff(staffId).first.timeout(const Duration(seconds:20));
      final grouped=<String,Set<String>>{};
      for(final a in assignments.where((a)=>a.active&&a.classId.isNotEmpty&&a.subject.trim().isNotEmpty)){
        names[a.classId]=a.className.trim().isEmpty?studentClassLabel(a.classId):a.className;
        grouped.putIfAbsent(a.classId,()=> <String>{}).add(a.subject.trim());
      }
      _assignedSubjects={for(final item in grouped.entries)item.key:(item.value.toList()..sort())};
    }else{
      final snap=await (widget.tenant?.collection('classes')??FirebaseFirestore.instance.collection('classes')).get(const GetOptions(source:Source.server));
      for(final c in snap.docs.map(SchoolClass.fromSnapshot).where((c)=>c.active&&c.name.isNotEmpty)){names[c.id]=c.label;}
    }
    _classNames=names;
    return names;
  }
  Future<List<String>> _loadSubjects(String classId)async{
    if(_teacher)return _assignedSubjects[classId]??[];
    final snap=await (widget.tenant?.collection('classes')??FirebaseFirestore.instance.collection('classes')).doc(classId).collection('subjects').get(const GetOptions(source:Source.server));
    return snap.docs.map(ClassSubject.fromSnapshot).where((s)=>s.active&&s.name.trim().isNotEmpty)
      .map((s)=>s.name.trim()).toSet().toList()..sort();
  }
  void _changeClass(String? id){
    setState((){_classId=id;_subject=null;_availableSubjects=[];_subjects=id==null?null:_loadSubjects(id);});
    widget.onSelection(null);
  }
  Map<String,dynamic>? selection(){
    final title=_title.text.trim(),classId=_classId,subject=_subject;
    if(title.isEmpty||title.length>100||classId==null||!_classNames.containsKey(classId)||
      subject==null||!_availableSubjects.contains(subject)){
      return null;
    }
    return {'sessionTitle':title,'title':title,'classId':classId,'className':_classNames[classId]!,
      'subject':subject,'kind':'term','localOnly':true};
  }
  @override
  void dispose(){_title.dispose();super.dispose();}
  @override
  Widget build(BuildContext context)=>Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:680),child:Card(
    child:Padding(padding:const EdgeInsets.all(18),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      Row(children:[Icon(Icons.edit_calendar_outlined,color:Theme.of(context).colorScheme.primary),
        const SizedBox(width:10),Expanded(child:Text('Create an unscheduled term paper',style:Theme.of(context).textTheme.titleLarge))]),
      const SizedBox(height:8),
      const Text('No active, unmarked term papers are available. Enter a term name and choose the class and subject. This prepares a PDF only; no examination schedule or record will be created.'),
      const SizedBox(height:16),
      TextField(controller:_title,maxLength:100,onChanged:(_)=>widget.onSelection(selection()),
        decoration:const InputDecoration(labelText:'Term name',hintText:'e.g. First Term 2027',border:OutlineInputBorder())),
      FutureBuilder<Map<String,String>>(future:_classes,builder:(context,snapshot){
        if(snapshot.hasError)return Text(schoolErrorMessage(snapshot.error!));
        if(!snapshot.hasData)return const LinearProgressIndicator();
        final names=snapshot.data!;
        if(names.isEmpty)return Text(_teacher?'No active teaching assignments are available.':'No active classes are available.');
        final ids=names.keys.toList()..sort((a,b)=>names[a]!.compareTo(names[b]!));
        final selected=names.containsKey(_classId)?_classId:null;
        if(selected!=null){_subjects??=_loadSubjects(selected);}
        return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          DropdownButtonFormField<String>(key:ValueKey(selected),initialValue:selected,isExpanded:true,
            decoration:const InputDecoration(labelText:'Class / section',border:OutlineInputBorder()),
            items:[for(final id in ids)DropdownMenuItem(value:id,child:Text(names[id]!,overflow:TextOverflow.ellipsis))],
            onChanged:_changeClass),
          const SizedBox(height:12),
          if(selected!=null)FutureBuilder<List<String>>(future:_subjects,builder:(context,subjectSnapshot){
            _availableSubjects=[];
            if(subjectSnapshot.hasError)return Text(schoolErrorMessage(subjectSnapshot.error!));
            if(subjectSnapshot.connectionState!=ConnectionState.done||!subjectSnapshot.hasData)return const LinearProgressIndicator();
            _availableSubjects=subjectSnapshot.data!;
            widget.onSelection(selection());
            if(_availableSubjects.isEmpty)return const Text('No active subjects for this class.');
            return DropdownButtonFormField<String>(key:ValueKey('subject:'+selected+':'+(_subject??'')),
              initialValue:_availableSubjects.contains(_subject)?_subject:null,isExpanded:true,
              decoration:const InputDecoration(labelText:'Subject',border:OutlineInputBorder()),
              items:[for(final subject in _availableSubjects)DropdownMenuItem(value:subject,child:Text(subject,overflow:TextOverflow.ellipsis))],
              onChanged:(v){setState(()=>_subject=v);widget.onSelection(selection());});
          }),
        ]);
      }),
    ])))));
}
