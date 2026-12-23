import 'package:flutter/material.dart';
import '../data/school_tenant_scope.dart';
import '../data/tenant_exam_member.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

import '../data/class_subject_repository.dart';
import '../data/examination_repository.dart';
import '../data/school_errors.dart';
import '../data/staff_repository.dart';
import 'syllabus_coverage_picker.dart';
import 'school_responsive_layout.dart';
import '../data/syllabus_repository.dart';

class ExamCreationWizard extends StatefulWidget {
  const ExamCreationWizard({super.key, required this.role, required this.assignments,
    this.teacherNames = const {}, this.classSubjects = const {}, this.classNames = const {}, this.initialKind = 'term', this.initialDateRange, this.activeCycle, this.initialDraft, this.initialTerm, this.initialYear,this.tenant,this.member});
  final TenantExamMember? member;
  final SchoolTenantScope? tenant;
  final String role;
  final List<TeacherAssignment> assignments;
  final Map<String, String> teacherNames;
  final Map<String, List<ClassSubject>> classSubjects;
  final Map<String,String> classNames;
  final String initialKind;
  final DateTimeRange? initialDateRange;
  final Map<String,dynamic>? activeCycle,initialDraft;
  final String? initialTerm;
  final int? initialYear;

  @override
  State<ExamCreationWizard> createState() => _ExamCreationWizardState();
}

class _ExamCreationWizardState extends State<ExamCreationWizard> {
  late final _title = TextEditingController(text: widget.activeCycle?['title']?.toString() ?? widget.initialDraft?['title']?.toString() ?? '');
  final _instructions = TextEditingController();
  final _marksDefault = TextEditingController(text:'100');
  int _startMinute = 540;
  int _endMinute = 600;
  late int _academicYear = (widget.activeCycle?['academicYear'] as int?) ?? (widget.initialDraft?['academicYear'] as int?) ?? widget.initialYear ?? _start.year;
  late final Map<String,String> _excluded = examStringMap(widget.activeCycle?['excludedDates']??widget.initialDraft?['excludedDates']);
  final _notesDefault = TextEditingController();
  String _typeDefault = 'Theory';
  late bool _skipSunday = (widget.activeCycle?['skipSunday']??widget.initialDraft?['skipSunday']) == true;
  String? _generationError;
  late String _kind = widget.initialKind;
  late String _term = (widget.activeCycle?['category'] as String?) ?? (widget.initialDraft?['category'] as String?) ?? widget.initialTerm ?? 'First Term';
  String _testType = 'Monthly Test';
  String? _classId;
  late DateTime _start = DateUtils.dateOnly(DateTime.tryParse(widget.initialDraft?['startDate']?.toString() ?? '') ?? widget.initialDateRange?.start ?? DateTime.tryParse(widget.activeCycle?['startDate']?.toString() ?? '') ?? schoolExamNow());
  late DateTime _end = DateUtils.dateOnly(DateTime.tryParse(widget.initialDraft?['endDate']?.toString() ?? '') ?? widget.initialDateRange?.end ?? DateTime.tryParse(widget.activeCycle?['endDate']?.toString() ?? '') ?? _start);
  final _papers = <ExamPaperDraft>[];
  int _step = 0;
  bool _saving = false;
  String? _error;
  bool get _assignment => ['assignment','homework','activity'].contains(_kind);
  bool get _formal => _kind == 'term';
  Timestamp? _draftUpdate;
  final _pendingDates=<String>{};
  bool get _fixedTerm=>widget.activeCycle!=null||widget.initialTerm!=null||widget.initialDraft!=null||_draftUpdate!=null||(_formal&&(_papers.isNotEmpty||_sheets.isNotEmpty));
  String _paperKey(ExamPaperDraft p)=>p.assignment.subject+'|'+p.type;

  final _sheets=<String,Map<String,dynamic>>{};
  Map<String,dynamic> _captureSheet()=>{'papers':[for(final p in _papers){
    'assignmentId':p.assignment.id,'date':examDateKey(p.date),'type':p.type,'maxMarks':p.maxMarks,
    'durationMinutes':p.durationMinutes,'startMinute':p.startMinute,'instructions':p.instructions,'syllabusCoverage':p.syllabusCoverage}],
    'pendingDates':_pendingDates.toList()};
  void _rememberSheet(){if(_formal&&_classId!=null&&_papers.isNotEmpty)_sheets[_classId!]=_captureSheet();}
  List<ExamPaperDraft> _decode(String classId,Map<String,dynamic> sheet){
    final result=<ExamPaperDraft>[];
    for(final raw in (sheet['papers'] as List? ?? []).whereType<Map>()){
      final assignment=widget.assignments.where((a)=>a.id==raw['assignmentId']&&a.active&&a.classId==classId).firstOrNull;
      final date=DateTime.tryParse(raw['date']?.toString()??'');
      if(assignment==null||date==null)throw StateError('A saved teacher assignment or paper date is no longer valid for '+_classLabel(classId)+'. Regenerate its schedule.');
      result.add(ExamPaperDraft(assignment:assignment,date:date,type:raw['type'] as String? ?? 'Theory',
        maxMarks:(raw['maxMarks'] as num? ?? 100).toDouble(),durationMinutes:raw['durationMinutes'] as int? ?? 60,
        startMinute:raw['startMinute'] as int? ?? 540,instructions:raw['instructions'] as String? ?? '',syllabusCoverage:raw['syllabusCoverage'] as String? ?? ''));
    }
    return result;
  }
  void _restoreSheet(String id){
    _papers.clear();_pendingDates.clear();_generationError=null;
    final sheet=_sheets[id];
    if(sheet==null)return;
    try{_papers.addAll(_decode(id,sheet));_pendingDates.addAll(examStrings(sheet['pendingDates']));}
    catch(e){_generationError=schoolErrorMessage(e);}
  }
  @override void initState(){
    super.initState();
    final draft=widget.initialDraft;
    if(draft==null)return;
    _draftUpdate=draft['updatedAt'] as Timestamp?;
    _sheets.addAll(examDraftSheets(draft));
    final scheduled=examStrings(widget.activeCycle?['classIds']);
    _sheets.removeWhere((id,_)=>scheduled.contains(id));
    final preferred=draft['classId']?.toString();
    final id=_sheets.containsKey(preferred)?preferred:_sheets.keys.firstOrNull;
    if(id!=null&&widget.classNames.containsKey(id)){_classId=id;_restoreSheet(id);}
  }
  Future<Map<String,dynamic>> _persistDraft(ExaminationRepository repo)async{
    _rememberSheet();
    final result=await repo.saveTermDraft(year:_academicYear,term:_term,expectedUpdate:_draftUpdate,data:{
      'title':_title.text.trim().isEmpty?_term:_title.text.trim(),
      'startDate':examDateKey(_start),'endDate':examDateKey(_end),'classId':'',
      'papers':<dynamic>[],'pendingDates':<String>[],'classSchedules':_sheets,
      'excludedDates':_excluded,'skipSunday':_skipSunday,
    });
    _draftUpdate=result['updatedAt'] as Timestamp?;
    return result;
  }
  Future<void> _saveDraft()async{
    if(_saving||!_formal)return;
    setState((){_saving=true;_error=null;});
    try{
      await _persistDraft(ExaminationRepository(tenant:widget.tenant));
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Saved '+_sheets.length.toString()+' class date sheets. Resume from either section.')));
    }catch(e){if(mounted)setState(()=>_error=schoolErrorMessage(e));}
    finally{if(mounted)setState(()=>_saving=false);}
  }
  Future<void> _discardDraft()async{
    final expected=_draftUpdate;
    if(_saving||expected==null)return;
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('Discard unpublished date sheets?'),
      content:const Text('This removes the saved draft only. Published examination papers, marks and results are not changed.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Discard'))]));
    if(ok!=true||!mounted)return;
    setState(()=>_saving=true);
    try{
      await ExaminationRepository(tenant:widget.tenant).discardTermDraft(termCycleId(_academicYear,_term),expected);
      if(mounted)Navigator.pop(context,false);
    }catch(e){if(mounted)setState(()=>_error=schoolErrorMessage(e));}
    finally{if(mounted)setState(()=>_saving=false);}
  }
  Future<void> _publishPreparedClasses()async{
    if(_saving||!_formal)return;
    _rememberSheet();
    final done=examStrings(widget.activeCycle?['classIds']).toSet();
    final planned=(widget.activeCycle==null?widget.classNames.keys.toSet():examStrings(widget.activeCycle?['plannedClassIds']).toSet()).difference(done);
    final missing=planned.difference(_sheets.keys.toSet());
    if(missing.isNotEmpty){setState(()=>_error='Prepare every remaining class first: '+missing.map(_classLabel).join(', '));return;}
    final all=<String,List<ExamPaperDraft>>{};
    try{
      for(final id in planned){
        final sheet=_sheets[id]!;
        if(examStrings(sheet['pendingDates']).isNotEmpty)throw StateError(_classLabel(id)+': assign every pending paper date.');
        final papers=_decode(id,sheet);
        final catalog=(widget.classSubjects[id]??const <ClassSubject>[]).where((s)=>s.active).map((s)=>s.name).toSet();
        if(!papers.map((p)=>p.assignment.subject).toSet().containsAll(catalog))throw StateError(_classLabel(id)+': missing subjects.');
        if(papers.any((p)=>!_days.map(examDateKey).contains(examDateKey(p.date))))throw StateError(_classLabel(id)+': a date is outside the exam window.');
        final invalid=validateExamSchedule(kind:'term',category:_term,title:_title.text.trim().isEmpty?_term:_title.text,start:_start,end:_end,papers:papers);
        if(invalid!=null)throw StateError(_classLabel(id)+': '+invalid);
        all[id]=papers;
      }
    }catch(e){setState(()=>_error=schoolErrorMessage(e));return;}
    if(all.isEmpty){setState(()=>_error='No remaining class date sheets.');return;}
    final confirm=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('Publish all prepared classes?'),
      content:Text('Publish '+all.length.toString()+' class date sheets. Each class is committed safely in sequence. If interrupted, completed classes remain published and unfinished sheets remain saved.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Publish'))]));
    if(confirm!=true||!mounted)return;
    setState((){_saving=true;_error=null;});
    final repo=ExaminationRepository(tenant:widget.tenant);var count=0;
    try{
      if(_title.text.trim().isEmpty)_title.text=_term;
      await _persistDraft(repo);
      String? cycle=widget.activeCycle?['id']?.toString();
      for(final entry in all.entries){
        await repo.publishSchedule(role:widget.role,kind:'term',category:_term,title:_title.text,
          start:_start,end:_end,papers:entry.value,academicYear:_academicYear,activeCycleId:cycle,
          plannedClassIds:widget.classNames.keys.toList(),excludedDates:_excluded,skipSunday:_skipSunday,draftUpdatedAt:_draftUpdate);
        count++;
        cycle=termCycleId(_academicYear,_term);
        _sheets.remove(entry.key);
        final remaining=await repo.termDrafts.doc(cycle).get(const GetOptions(source:Source.server));
        if(!sameExamDraftValue(examDraftSheets(remaining.data()),_sheets))throw StateError('Another administrator changed the remaining draft. Reopen it before continuing.');
        _draftUpdate=remaining.data()?['updatedAt'] as Timestamp?;
        if(!mounted)return;
      }
      if(mounted)Navigator.pop(context,true);
    }catch(e){
      if(mounted){
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Published '+count.toString()+' classes before interruption. Reopen the saved draft to continue. '+schoolErrorMessage(e))));
        Navigator.pop(context,false);
      }
    }finally{if(mounted)setState(()=>_saving=false);}
  }

  @override
  void dispose() {
    _title.dispose(); _instructions.dispose(); _marksDefault.dispose();
    _notesDefault.dispose(); super.dispose();
  }

  String _classLabel(String id) {
    if (widget.classNames.containsKey(id)) return widget.classNames[id]!;
    for (final a in widget.assignments) {
      if (a.classId == id && a.className.isNotEmpty) return a.className;
    }
    return id;
  }

  Future<DateTime?> _pick(DateTime initial, {DateTime? first, DateTime? last}) =>
      showDatePicker(context: context, initialDate: initial,
        firstDate: first ?? DateTime(2000), lastDate: last ?? DateTime(2100));

  List<DateTime> get _days => examCalendarDays(_start,_end,skipSunday:_skipSunday,excludedDates:_excluded.keys.toSet());
  List<ClassSubject> get _catalog => (widget.classSubjects[_classId] ?? const <ClassSubject>[]).where((s)=>s.active).toList();

  String? _defaultError() {
    final marks=double.tryParse(_marksDefault.text);
    final minutes=_endMinute-_startMinute;
    if(marks==null || !marks.isFinite || marks<1 || marks>1000 ||
       minutes<1 || minutes>600) return 'Check default marks (1–1000) and duration (1–600 minutes).';
    return null;
  }

  void _generate({bool preserve = false}) {
    if (!_formal || _classId==null) return;
    setState(() {
      _generationError=null;
      _error=null;
      try {
        final invalid=_defaultError();
        if(invalid!=null) throw ArgumentError(invalid);
        final generated=preserve && _papers.isNotEmpty
          ? redistributeExamPapers(_papers,_days)
          : generateClassExamSchedule(classId:_classId!,className:_classLabel(_classId!),
              subjects:_catalog,assignments:widget.assignments,days:_days,teacherNames:widget.teacherNames,
              type:_typeDefault,maxMarks:double.parse(_marksDefault.text),
              durationMinutes:_endMinute-_startMinute,startMinute:_startMinute,instructions:_notesDefault.text);
        _papers..clear()..addAll(generated);
        if(!preserve)_pendingDates.clear();
      } on ArgumentError catch(error) {
        _generationError=error.message.toString();
      }
    });
  }

  void _shuffle() {
    if(_saving || _generationError!=null || _papers.length<2) return;
    setState(() {
      final result=shuffleExamPapers(_papers);
      _papers..clear()..addAll(result);
      _error=null;
    });
  }

  String? _scheduleError() {
    if(_formal && _generationError!=null) return _generationError;
    if(_formal&&_papers.any((p)=>_pendingDates.contains(_paperKey(p))))return 'Assign a date to every pending paper before publishing.';
    if(_papers.isEmpty) return 'Choose a class and schedule its subjects.';
    if(!_formal && _papers.length!=1) return 'Choose one subject.';
    if(_assignment) return _title.text.trim().isEmpty ? 'Enter an assignment title.' : null;
    if(_formal) {
      final scheduled=_papers.map((p)=>p.assignment.subject).toSet();
      final missing=_catalog.where((s)=>!scheduled.contains(s.name)).toList();
      if(missing.isNotEmpty) return 'Missing subjects: ${missing.map((s)=>s.name).join(', ')}';
      final days=_days.map(examDateKey).toSet();
      if(_papers.any((p)=>!days.contains(examDateKey(p.date)))) return 'Every paper must use an available examination day.';
    }
    return validateExamSchedule(kind:_kind,category:_formal?_term:_testType,
      title:_title.text,start:_start,end:_end,papers:_papers);
  }

  void _next() {
    String? error;
    if (_step == 0) {
      if (_end.isBefore(_start)) error = 'Check the date range.';
      if (_formal) error ??= _defaultError();
      if (_title.text.trim().isEmpty) {
        _title.text = _formal ? _term : _assignment ? 'Class assignment' : _testType;
      }
    } else if (_step == 1) {
      error = _scheduleError();
    }
    setState(() { _error = error; if (error == null) _step++; });
  }

  Future<void> _addPaper({int? index}) async {
    if (_classId == null || _saving) return;
    final previous=index==null?null:_papers[index];
    final options=widget.assignments.where((a)=>a.active && a.classId==_classId &&
      (previous==null || a.subject==previous.assignment.subject) &&
      (!_formal || _catalog.any((c)=>c.name==a.subject && (a.subjectId.isEmpty || a.subjectId==c.id)))).toList();
    if(options.isEmpty) {
      setState(()=>_error='Assign an active subject teacher in Staff first.');
      return;
    }
    final days=_formal?_days:[_start];
    final used=_papers.map((p)=>examDateKey(p.date)).toSet();
    final free=days.where((d)=>!used.contains(examDateKey(d))).toList();
    if(days.isEmpty || (_formal && previous==null && free.isEmpty)) {
      setState(()=>_error='Extend the date range to make room for another paper.');
      return;
    }
    final paper=await showDialog<ExamPaperDraft>(context:context,builder:(_)=>_PaperEditor(
      assignments:options,teacherNames:widget.teacherNames,start:_start,end:_end,
      assignmentOnly:_assignment,availableDays:days,initial:previous,
      initialDate:previous?.date ?? (free.isNotEmpty?free.first:days.first),
      defaultType:_typeDefault,defaultMarks:double.tryParse(_marksDefault.text)??100,
      defaultMinutes:_endMinute-_startMinute,defaultStartMinute:_startMinute,defaultNotes:_notesDefault.text));
    if(!mounted || paper==null) return;
    if(_formal) {
      if(_papers.asMap().entries.any((e)=>e.key!=index && e.value.assignment.subject==paper.assignment.subject && e.value.type==paper.type)) {
        setState(()=>_error='This subject already has a ${paper.type} paper.'); return;
      }
      final occupied=_papers.indexWhere((p)=>examDateKey(p.date)==examDateKey(paper.date));
      if(index==null && occupied>=0) {
        setState(()=>_error='That day already has a paper. Choose a free date.'); return;
      }
      setState(() {
        if(index!=null && occupied>=0 && occupied!=index) {
          _papers[occupied]=_papers[occupied].copyWith(date:previous!.date);
        }
        if(index==null) { _papers.add(paper); } else { _papers[index]=paper; }
        _pendingDates.remove(_paperKey(paper));
        if(previous!=null)_pendingDates.remove(_paperKey(previous));
        _papers.sort((a,b)=>a.date.compareTo(b.date)); _error=null;
      });
    } else {
      setState(() { _papers..clear()..add(paper); _error=null; });
    }
  }

  Future<void> _suggestAllCoverage()async{
    if(_saving)return;
    final papers=List<ExamPaperDraft>.of(_papers);
    setState((){_saving=true;_error=null;});
    final messages=<String>[];
    final suggested=<ExamPaperDraft,String>{};
    try{
      final repo=SyllabusRepository(tenant:widget.tenant);
      for(final paper in papers.where((p)=>p.syllabusCoverage.isEmpty&&p.assignment.active)){
        try{
          final result=widget.member==null?await repo.assessmentTopics(paper.assignment,paper.date):await widget.member!.topics(paper.assignment.id,examDateKey(paper.date));
          final coverage=syllabusCoverageText(result.$1,result.$2,syllabusDueTopicIds(result.$2,examDateKey(paper.date)));
          if(coverage.isEmpty||coverage.length>20000){messages.add(paper.assignment.subject+': choose coverage manually.');}
          else{suggested[paper]=coverage;}
        }catch(e){messages.add(paper.assignment.subject+': '+schoolErrorMessage(e));}
      }
      if(!mounted)return;
      setState((){
        for(var i=0;i<_papers.length;i++){
          final coverage=suggested[_papers[i]];
          if(coverage!=null)_papers[i]=_papers[i].copyWith(syllabusCoverage:coverage);
        }
      });
      await showDialog<void>(context:context,builder:(ctx)=>AlertDialog(
        title:const Text('Syllabus suggestions'),content:SingleChildScrollView(child:Text(
          'Filled '+suggested.length.toString()+' papers. Existing selections were preserved. Review each paper before publishing.\n'+messages.join('\n'))),
        actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Close'))]));
    }finally{if(mounted)setState(()=>_saving=false);}
  }

  Future<void> _chooseCoverage(int index) async {
    final paper=_papers[index];
    final value=await pickSyllabusCoverage(context,paper.assignment,paper.date,tenant:widget.tenant,loader:widget.member==null?null:()=>widget.member!.topics(paper.assignment.id,examDateKey(paper.date)));
    if(value!=null&&mounted&&!_saving&&_papers.contains(paper)){
      setState(()=>_papers[_papers.indexOf(paper)]=paper.copyWith(syllabusCoverage:value));
    }
  }

  Future<void> _publish() async {
    if (_saving) return;
    final validation=_scheduleError();
    if(validation!=null) { setState(()=>_error=validation); return; }
    setState(() { _saving = true; _error = null; });
    try {
      if(widget.member!=null){
        if(_kind!='test')throw StateError('Teachers may create class tests only.');
        await widget.member!.request('examPublish',{'kind':'test','category':_testType,'title':_title.text,'startDate':examDateKey(_start),'endDate':examDateKey(_end),'excludedDates':_excluded,'skipSunday':_skipSunday,'papers':[for(final p in _papers){'assignmentId':p.assignment.id,'date':examDateKey(p.date),'type':p.type,'maxMarks':p.maxMarks,'durationMinutes':p.durationMinutes,'startMinute':p.startMinute,'instructions':p.instructions,'syllabusCoverage':p.syllabusCoverage}]});
        if(mounted)Navigator.pop(context,true);return;
      }
      if(widget.tenant!=null&&!_assignment&&!SchoolTenantScope.examsEnabled)throw StateError('Formal examinations and class tests are not connected yet.');
      final repo = ExaminationRepository(tenant:widget.tenant);
      if (_assignment) {
        await repo.createAssignment(assignment: _papers.single.assignment,
          title: _title.text, instructions: _instructions.text, dueDate: _start, syllabusCoverage:_papers.single.syllabusCoverage,role:widget.role,kind:_kind);
      } else {
        if(_formal&&(_draftUpdate!=null||_sheets.isNotEmpty))await _persistDraft(repo);
        await repo.publishSchedule(role: widget.role, kind: _kind,
          category: _formal ? _term : _testType, title: _title.text,
          start: _start, end: _end, papers: _papers, academicYear:_academicYear,
          activeCycleId:widget.activeCycle?['id']?.toString(), plannedClassIds:widget.classNames.keys.toList(),
          excludedDates:_excluded,skipSunday:_skipSunday,draftUpdatedAt:_draftUpdate);
      }
      if (mounted) {
        if(repo.parentSyncPending)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Published. Ask the owner to sync parent records to refresh the parent timetable.')));
        Navigator.pop(context,true);
      }
    } catch (error) {
      if (mounted) setState(() => _error = schoolErrorMessage(error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _dateTile(String title, DateTime date, VoidCallback onTap) => ListTile(
    contentPadding: EdgeInsets.zero, title: Text(title),
    subtitle: Text(examDateKey(date)), trailing: const Icon(Icons.calendar_month),
    onTap: widget.activeCycle != null && _formal ? null : onTap,
  );

  Widget _details() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    DropdownButtonFormField<String>(
      initialValue: _kind, isExpanded: true,
      decoration: const InputDecoration(labelText: 'Assessment type'),
      items: [
        if ((widget.tenant==null||SchoolTenantScope.examsEnabled)&&canScheduleFormalExams(widget.role))
          const DropdownMenuItem(value: 'term', child: Text('Term Examination')),
        if(widget.tenant==null||SchoolTenantScope.examsEnabled)const DropdownMenuItem(value: 'test', child: Text('Classwise Test')),
        if (canManageExamCentre(widget.role)&&(widget.tenant==null||SchoolTenantScope.classworkEnabled))
          const DropdownMenuItem(value: 'assignment', child: Text('Class Assignment')),
        if(widget.tenant!=null&&SchoolTenantScope.classworkEnabled)...[const DropdownMenuItem(value:'homework',child:Text('Homework')),const DropdownMenuItem(value:'activity',child:Text('Class Activity'))],
      ],
      onChanged: _fixedTerm ? null : (v) {
        if (v != null) setState(() {
          _kind = v; _papers.clear(); _classId=null; _generationError=null;
          if (!_formal) _end = _start;
        });
      },
    ),
    const SizedBox(height: 14),
    if (!_assignment)
      DropdownButtonFormField<String>(
        key: ValueKey(_kind), initialValue: _formal ? _term : _testType,
        isExpanded: true, decoration: const InputDecoration(labelText: 'Category'),
        items: [for (final item in _formal ? examTerms : classTestTypes)
          DropdownMenuItem(value: item, child: Text(item))],
        onChanged: _fixedTerm?null:(v) { if (v != null) setState(() { if (_formal) { _term = v; } else { _testType = v; } }); },
      ),
    const SizedBox(height: 14),
    TextField(controller: _title, readOnly:widget.activeCycle!=null, maxLength: 100,
      decoration: const InputDecoration(labelText: 'Title (optional automatic name)')),
    _dateTile(_assignment ? 'Due date' : _formal?'Exam window start':'Test date', _start, () async {
      final picked = await _pick(_start);
      if (picked != null && mounted) {
        setState(() {
          _start=picked;
          if(!_formal || _end.isBefore(_start)) _end=_start;
          if(!_formal) _papers.clear();
        });
        _generate(preserve:true);
      }
    }),
    if (_formal) _dateTile('Exam window end', _end, () async {
      final picked = await _pick(_end, first: _start);
      if (picked != null && mounted) { setState(()=>_end=picked); _generate(preserve:true); }
    }),
    if(_formal) ...[
      DropdownButtonFormField<int>(initialValue:_academicYear,isExpanded:true,
        decoration:const InputDecoration(labelText:'Academic year (starting year)'),
        items:[for(var y=2000;y<=2100;y++) DropdownMenuItem(value:y,child:Text('$y–${y+1}'))],
        onChanged:_fixedTerm?null:(v) {if(v!=null)setState(()=>_academicYear=v);}),
      const SizedBox(height:12),
      SwitchListTile(contentPadding:EdgeInsets.zero,title:const Text('Exclude Sundays'),
        subtitle:Text('${_days.length} available examination days'),value:_skipSunday,
        onChanged:widget.activeCycle!=null?null:(v) { setState(()=>_skipSunday=v); _generate(preserve:true); }),
      _holidayControls(),
      const SizedBox(height:12),
      Text('Default details for all subjects',style:Theme.of(context).textTheme.titleMedium),
      const SizedBox(height:8),
      DropdownButtonFormField<String>(initialValue:_typeDefault,isExpanded:true,
        decoration:const InputDecoration(labelText:'Default paper type'),
        items:[for(final type in paperTypes) DropdownMenuItem(value:type,child:Text(type))],
        onChanged:(v) { if(v!=null) setState(()=>_typeDefault=v); }),
      const SizedBox(height:12),
      TextField(controller:_marksDefault,keyboardType:TextInputType.number,
        decoration:const InputDecoration(labelText:'Default maximum marks')),
      const SizedBox(height:12),
      _timingControls(),
      const SizedBox(height:12),
      TextField(controller:_notesDefault,maxLines:2,maxLength:1000,
        decoration:const InputDecoration(labelText:'Common paper instructions')),
      if(_papers.isNotEmpty) OutlinedButton(
        onPressed:() {
          final error=_defaultError();
          if(error!=null) { setState(()=>_error=error); return; }
          setState(() {
            for(var i=0;i<_papers.length;i++) {
              _papers[i]=_papers[i].copyWith(maxMarks:double.parse(_marksDefault.text),
                durationMinutes:_endMinute-_startMinute,startMinute:_startMinute,instructions:_notesDefault.text);
            }
            _error=null;
          });
        },child:const Text('Apply marks, timing and instructions to all')),
    ],
    if (_assignment) TextField(controller: _instructions, maxLines: 4, maxLength: 1000,
      decoration: const InputDecoration(labelText: 'Assignment instructions')),
  ]);

  Future<void> _chooseTime(bool start) async {
    final current=start?_startMinute:_endMinute;
    final picked=await showTimePicker(context:context,initialTime:TimeOfDay(hour:current~/60,minute:current%60));
    if(picked==null || !mounted)return;
    final minute=picked.hour*60+picked.minute;
    setState(() {
      if(start) {
        final length=_endMinute-_startMinute;
        _startMinute=minute;
        _endMinute=(minute+length).clamp(0,1439);
      } else {_endMinute=minute;}
    });
  }

  Widget _timingControls()=>Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    ListTile(contentPadding:EdgeInsets.zero,title:const Text('Paper start time (PKT)'),
      subtitle:Text(examClock(_startMinute)),trailing:const Icon(Icons.schedule),onTap:()=>_chooseTime(true)),
    ListTile(contentPadding:EdgeInsets.zero,title:const Text('Paper end time (PKT)'),
      subtitle:Text('${examClock(_endMinute)} • ${_endMinute-_startMinute} minutes'),
      trailing:const Icon(Icons.schedule),onTap:()=>_chooseTime(false)),
    if(_papers.isNotEmpty) OutlinedButton.icon(
      onPressed:() {
        final error=_defaultError();
        if(error!=null){setState(()=>_error=error);return;}
        setState(() {
          for(var i=0;i<_papers.length;i++) {
            _papers[i]=_papers[i].copyWith(startMinute:_startMinute,durationMinutes:_endMinute-_startMinute);
          }
          _error=null;
        });
      },icon:const Icon(Icons.schedule),label:const Text('Apply timing to all subjects')),
  ]);

  Future<void> _importClosures()async{
    if(_saving||widget.activeCycle!=null||widget.member!=null)return;
    setState((){_saving=true;_error=null;});
    try{
      final repo=SyllabusRepository(tenant:widget.tenant);
      final years=(await repo.list(repo.years)).where((y){
        final data=y.data();
        return academicSessionStart(syllabusText(data['title']))==_academicYear&&
          syllabusText(data['start']).compareTo(examDateKey(_start))<=0&&syllabusText(data['end']).compareTo(examDateKey(_end))>=0;
      }).toList();
      if(years.length!=1)throw StateError('Select an examination window within one registered academic year.');
      final closures=await repo.list(years.single.reference.collection('closures'));
      final imported=<String,String>{};
      for(final doc in closures){
        final data=doc.data();
        final first=DateTime.tryParse(syllabusText(data['startDate'])),last=DateTime.tryParse(syllabusText(data['endDate']));
        if(first==null||last==null)continue;
        final from=first.isBefore(_start)?_start:first,to=last.isAfter(_end)?_end:last;
        for(var day=from;!day.isAfter(to);day=DateTime(day.year,day.month,day.day+1)){
          imported[examDateKey(day)]=syllabusText(data['title']);
        }
      }
      if(!mounted)return;
      setState((){for(final e in imported.entries)_excluded.putIfAbsent(e.key,()=>e.value);});
      _generate(preserve:true);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(imported.length.toString()+' calendar closure dates included. Review every prepared class schedule.')));
    }catch(e){if(mounted)setState(()=>_error=schoolErrorMessage(e));}
    finally{if(mounted)setState(()=>_saving=false);}
  }

  Widget _holidayControls()=>Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    for(final entry in _excluded.entries)
      ListTile(contentPadding:EdgeInsets.zero,leading:const Icon(Icons.event_busy),
        title:Text(entry.key),subtitle:Text(entry.value),
        trailing:widget.activeCycle!=null?null:IconButton(tooltip:'Remove holiday',
          onPressed:(){setState(()=>_excluded.remove(entry.key));_generate(preserve:true);},icon:const Icon(Icons.close))),
    if(widget.activeCycle==null)OutlinedButton.icon(onPressed:_saving?null:_importClosures,icon:const Icon(Icons.calendar_month_outlined),label:const Text('Import academic calendar closures')),
    if(widget.activeCycle==null) OutlinedButton.icon(onPressed:() async {
      final date=await _pick(_start,first:_start,last:_end);
      if(date==null || !mounted)return;
      final controller=TextEditingController();
      final reason=await showDialog<String>(context:context,builder:(context)=>AlertDialog(
        title:const Text('School holiday / closure'),
        content:TextField(controller:controller,maxLength:200,
          decoration:const InputDecoration(labelText:'Reason (Eid, Iqbal Day, etc.)')),
        actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancel')),
          FilledButton(onPressed:()=>Navigator.pop(context,controller.text.trim()),child:const Text('Add'))]));
      controller.dispose();
      if(reason==null || reason.isEmpty || !mounted)return;
      setState(()=>_excluded[examDateKey(date)]=reason);
      _generate(preserve:true);
    },icon:const Icon(Icons.event_busy),label:const Text('Exclude holiday / school closure')),
  ]);

  String _paperDateLabel(ExamPaperDraft paper)=>_pendingDates.contains(_paperKey(paper))?'Date not assigned':examDateKey(paper.date);
  (String,String)? get _actualDates=>scheduledExamDates(_papers.where((p)=>!_pendingDates.contains(_paperKey(p))).map((p)=>examDateKey(p.date)));
  Widget _paperCards()=>Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    for(var i=0;i<_papers.length;i++) Card(child:ListTile(
      leading:_formal?CircleAvatar(child:Text('${i+1}')):null,
      title:Text(_papers[i].assignment.subject+(_pendingDates.contains(_paperKey(_papers[i]))?' · Date pending':'')),
      subtitle:Text('${_papers[i].assignment.active ? widget.teacherNames[_papers[i].assignment.staffId] ?? _papers[i].assignment.staffId : 'No assigned teacher'}'
        '${_assignment?'':'\n${_paperDateLabel(_papers[i])} • ${_papers[i].type} • ${_papers[i].maxMarks} marks • ${_papers[i].durationMinutes} min • ${examClock(_papers[i].startMinute)}–${examClock(_papers[i].endMinute)} PKT'}'),
      onTap:_saving || (_formal && _generationError!=null)?null:()=>_addPaper(index:i),
      trailing:Row(mainAxisSize:MainAxisSize.min,children:[
        if(_formal)IconButton(tooltip:'Leave date pending in draft',onPressed:_saving?null:()=>setState(()=>_pendingDates.add(_paperKey(_papers[i]))),icon:const Icon(Icons.event_busy_outlined)),
        if(widget.role!='examiner')IconButton(tooltip:_papers[i].syllabusCoverage.isEmpty?'Select syllabus coverage':'Change syllabus coverage',onPressed:_saving?null:()=>_chooseCoverage(i),icon:Icon(_papers[i].syllabusCoverage.isEmpty?Icons.menu_book_outlined:Icons.check_circle_outline)),
        IconButton(tooltip:'Edit paper',onPressed:_saving || (_formal && _generationError!=null)?null:()=>_addPaper(index:i),
          icon:const Icon(Icons.edit_outlined)),
        if(_formal && _papers.where((p)=>p.assignment.subject==_papers[i].assignment.subject).length>1)
          IconButton(tooltip:'Remove additional paper',onPressed:_saving?null:()=>setState((){_pendingDates.remove(_paperKey(_papers[i]));_papers.removeAt(i);}),
            icon:const Icon(Icons.delete_outline)),
      ]),
    )),
  ]);

  Future<void> _bulkTiming() async {
    var start=_startMinute,end=_endMinute;
    final result=await showDialog<(int,int)>(context:context,builder:(context)=>StatefulBuilder(
      builder:(context,update)=>AlertDialog(
        title:const Text('Apply timing to all subjects'),
        content:Column(mainAxisSize:MainAxisSize.min,children:[
          ListTile(title:const Text('Start time (PKT)'),subtitle:Text(examClock(start)),
            trailing:const Icon(Icons.schedule),onTap:() async {
              final t=await showTimePicker(context:context,initialTime:TimeOfDay(hour:start~/60,minute:start%60));
              if(t!=null && context.mounted)update(()=>start=t.hour*60+t.minute);
            }),
          ListTile(title:const Text('End time (PKT)'),subtitle:Text(examClock(end)),
            trailing:const Icon(Icons.schedule),onTap:() async {
              final t=await showTimePicker(context:context,initialTime:TimeOfDay(hour:end~/60,minute:end%60));
              if(t!=null && context.mounted)update(()=>end=t.hour*60+t.minute);
            }),
          const Text('This replaces all individual paper timings. Dates, marks and teachers stay unchanged.'),
        ]),actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancel')),
          FilledButton(onPressed:end<=start || end-start>600?null:()=>Navigator.pop(context,(start,end)),
            child:const Text('Apply to all'))])));
    if(result==null || !mounted)return;
    setState((){
      _startMinute=result.$1;_endMinute=result.$2;
      for(var i=0;i<_papers.length;i++) {
        _papers[i]=_papers[i].copyWith(startMinute:_startMinute,durationMinutes:_endMinute-_startMinute);
      }
      _error=null;
    });
  }

  Widget _scheduleActions()=>Wrap(spacing:8,runSpacing:8,children:[
    OutlinedButton.icon(onPressed:_saving || _papers.isEmpty || _generationError!=null?null:_bulkTiming,
      icon:const Icon(Icons.schedule),label:const Text('Apply timing to all subjects')),
    OutlinedButton.icon(onPressed:_saving || _papers.length<2 || _generationError!=null?null:_shuffle,
      icon:const Icon(Icons.shuffle),label:const Text('Shuffle subjects')),
    OutlinedButton.icon(onPressed:_saving || _classId==null?null:() async {
      final confirmed=await showDialog<bool>(context:context,builder:(context)=>AlertDialog(
        title:const Text('Regenerate date sheet?'),
        content:const Text('This replaces manual edits and extra papers with the default subject schedule.'),
        actions:[TextButton(onPressed:()=>Navigator.pop(context,false),child:const Text('Cancel')),
          FilledButton(onPressed:()=>Navigator.pop(context,true),child:const Text('Regenerate'))]));
      if(confirmed==true && mounted) _generate();
    },icon:const Icon(Icons.auto_awesome),label:const Text('Regenerate')),
  ]);

  Widget _schedule() {
    final classes=(_formal && widget.classNames.isNotEmpty?widget.classNames.keys.toList():
      widget.assignments.where((a)=>a.active).map((a)=>a.classId).toSet().toList())
      ..sort((a,b)=>_classLabel(a).compareTo(_classLabel(b)));
    if(widget.activeCycle!=null) classes.removeWhere((id)=>!examStrings(widget.activeCycle!['plannedClassIds']).contains(id) || examStrings(widget.activeCycle!['classIds']).contains(id));
    final unresolved=_papers.where((p)=>!p.assignment.active).map((p)=>p.assignment.subject).toList();
    return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      if(_formal)Text('Prepared classes: '+{..._sheets.keys,if(_classId!=null&&_papers.isNotEmpty)_classId!}.length.toString()+' / '+classes.length.toString()),
      DropdownButtonFormField<String>(initialValue:_classId,isExpanded:true,
        decoration:const InputDecoration(labelText:'Class & section'),
        items:[for(final id in classes) DropdownMenuItem(value:id,child:Text(_classLabel(id)+(_sheets.containsKey(id)?' • Prepared':''),overflow:TextOverflow.ellipsis))],
        onChanged:_saving?null:(v) {
          _rememberSheet();
          setState(() { _classId=v; _papers.clear(); _pendingDates.clear(); _generationError=null; _error=null;
            if(v!=null&&_formal)_restoreSheet(v);
          });
          if(_formal&&v!=null&&!_sheets.containsKey(v))_generate();
        }),
      const SizedBox(height:12),
      if(_formal && _classId!=null) ...[
        Text('${_catalog.length} active subjects • ${_days.length} available days • ${_papers.length} papers',
          style:Theme.of(context).textTheme.titleSmall),
        const SizedBox(height:6),
        const Text('Tap a paper to assign or edit its date. Choosing an occupied date swaps the two papers. Use the calendar icon to leave a date pending in a saved draft.'),
        if(_actualDates!=null)Text('Scheduled paper dates: '+_actualDates!.$1+' – '+_actualDates!.$2),
        if(_generationError!=null) Text(_generationError!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
        if(unresolved.isNotEmpty) Text('Missing assigned teacher: ${unresolved.join(', ')}. Assign teachers in Staff, then reopen the wizard.',
          style:TextStyle(color:Theme.of(context).colorScheme.error)),
        const SizedBox(height:10),
        _scheduleActions(),
      ],
      if(widget.role!='examiner'&&_papers.isNotEmpty)OutlinedButton.icon(onPressed:_saving?null:_suggestAllCoverage,icon:const Icon(Icons.auto_awesome),label:const Text('Suggest syllabus for all papers')),
      _paperCards(),
      if(_formal)OutlinedButton.icon(onPressed:_saving?null:_publishPreparedClasses,icon:const Icon(Icons.event_available),label:const Text('Publish all prepared classes')),
      const SizedBox(height:12),
      OutlinedButton.icon(onPressed:_classId==null || _papers.length>=15 ||
        (_formal && (_papers.isEmpty || _generationError!=null))?null:()=>_addPaper(),
        icon:const Icon(Icons.add),label:Text(_formal?'Add extra theory / lab paper':'Choose subject & teacher')),
    ]);
  }

  Widget _review()=>Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    Text(_title.text,style:Theme.of(context).textTheme.titleLarge),
    Text('${examDateKey(_start)}${_formal?' – ${examDateKey(_end)}':''}'),
    Text(_classLabel(_classId!)),
    if(_formal&&_actualDates!=null)Text('Scheduled paper dates: '+_actualDates!.$1+' – '+_actualDates!.$2),
    const SizedBox(height:12),
    if(_formal) ...[
      Text('${_papers.length} papers • Review and edit before publishing'),
      const SizedBox(height:8),
      _scheduleActions(),
    ],
    if(widget.role!='examiner'&&_papers.isNotEmpty)OutlinedButton.icon(onPressed:_saving?null:_suggestAllCoverage,icon:const Icon(Icons.auto_awesome),label:const Text('Suggest syllabus for all papers')),
    _paperCards(),
    if(_assignment) Text(_instructions.text),
    const SizedBox(height:12),
    const Text('Publishing makes the activity available to its assigned subject teacher.'),
  ]);

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Create assessment'),actions:[
      if(_formal&&_draftUpdate!=null)IconButton(tooltip:'Discard saved draft',onPressed:_saving?null:_discardDraft,icon:const Icon(Icons.delete_outline)),
      if(_formal)IconButton(tooltip:'Save draft',onPressed:_saving?null:_saveDraft,icon:const Icon(Icons.save_outlined)),
    ]),
    body: SafeArea(child: Center(child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 760),
      child: Column(children: [
        Padding(padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Step ${_step + 1} of 3 • ${['Details', 'Class & papers', 'Review'][_step]}',
              style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            LinearProgressIndicator(value: (_step + 1) / 3),
          ])),
        Expanded(child: AbsorbPointer(absorbing:_saving,child:ListView(padding: const EdgeInsets.all(16), children: [
          if (_step == 0) _details() else if (_step == 1) _schedule() else _review(),
          if (_error != null) Padding(padding: const EdgeInsets.only(top: 12),
            child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
        ]))),
        Padding(padding: const EdgeInsets.all(16), child: _step==0?
          SizedBox(width:double.infinity,child:FilledButton(onPressed:_saving?null:_next,
            child:const Text('Next'))):
          SchoolResponsivePair(breakpoint:280,
            first:OutlinedButton(onPressed:_saving?null:()=>setState((){_step--;_error=null;}),
              child:const Text('Back')),
            second:FilledButton(onPressed:_saving?null:_step==2?_publish:_next,
              child:Text(_saving?'Publishing…':_step==2?'Publish':'Next')))),
      ]),
    ))),
  );
}

class _PaperEditor extends StatefulWidget {
  const _PaperEditor({required this.assignments, required this.teacherNames,
    required this.start, required this.end, required this.assignmentOnly,
    required this.availableDays, required this.initialDate, this.initial,
    required this.defaultType, required this.defaultMarks, required this.defaultMinutes, required this.defaultStartMinute, required this.defaultNotes});
  final List<TeacherAssignment> assignments;
  final Map<String, String> teacherNames;
  final DateTime start, end;
  final bool assignmentOnly;
  final List<DateTime> availableDays;
  final DateTime initialDate;
  final ExamPaperDraft? initial;
  final String defaultType, defaultNotes;
  final double defaultMarks;
  final int defaultMinutes, defaultStartMinute;

  @override
  State<_PaperEditor> createState() => _PaperEditorState();
}

class _PaperEditorState extends State<_PaperEditor> {
  late String _subject=widget.initial?.assignment.subject ?? widget.assignments.first.subject;
  late String? _assignmentId=widget.assignments.any((a)=>a.id==widget.initial?.assignment.id)
    ?widget.initial!.assignment.id:widget.assignments.firstWhere((a)=>a.subject==_subject).id;
  late DateTime _date=widget.availableDays.any((d)=>examDateKey(d)==examDateKey(widget.initialDate))
    ?widget.initialDate:widget.availableDays.first;
  late String _type=widget.initial?.type??widget.defaultType;
  late final _marks=TextEditingController(text:(widget.initial?.maxMarks??widget.defaultMarks).toString());
  late int _paperStart=widget.initial?.startMinute??widget.defaultStartMinute;
  late int _paperEnd=_paperStart+(widget.initial?.durationMinutes??widget.defaultMinutes);
  late final _notes=TextEditingController(text:widget.initial?.instructions??widget.defaultNotes);
  String? _error;

  @override
  void dispose() { _marks.dispose(); _notes.dispose(); super.dispose(); }

  void _save() {
    final options = widget.assignments.where((a) => a.subject == _subject && a.id == _assignmentId);
    final marks = double.tryParse(_marks.text);
    final minutes = _paperEnd-_paperStart;
    if (options.isEmpty || marks == null || !marks.isFinite || marks <= 0 || marks > 1000 ||
        minutes < 1 || minutes > 600) {
      setState(() => _error = 'Select a teacher and enter valid marks and duration.');
      return;
    }
    Navigator.pop(context, ExamPaperDraft(assignment: options.first, date: _date,
      type: _type, maxMarks: marks, durationMinutes: minutes, startMinute:_paperStart,instructions: _notes.text,
      syllabusCoverage:widget.initial?.syllabusCoverage??''));
  }

  Future<void> _pickTime(bool start) async {
    final current=start?_paperStart:_paperEnd;
    final picked=await showTimePicker(context:context,initialTime:TimeOfDay(hour:current~/60,minute:current%60));
    if(picked==null || !mounted)return;
    final minute=picked.hour*60+picked.minute;
    setState(() {
      if(start){final length=_paperEnd-_paperStart;_paperStart=minute;_paperEnd=(minute+length).clamp(0,1439);}
      else {_paperEnd=minute;}
    });
  }

  @override
  Widget build(BuildContext context) {
    final subjects = widget.assignments.map((a) => a.subject).toSet().toList()..sort();
    final teachers = widget.assignments.where((a) => a.subject == _subject);
    return AlertDialog(scrollable: true,insetPadding:const EdgeInsets.symmetric(horizontal:16,vertical:20), title: Text(widget.assignmentOnly ? 'Choose subject' : 'Schedule paper'),
      content: SizedBox(width: 460, child: Column(mainAxisSize: MainAxisSize.min, children: [
        DropdownButtonFormField<String>(initialValue: _subject, isExpanded: true,
          decoration: const InputDecoration(labelText: 'Subject'),
          items: [for (final subject in subjects) DropdownMenuItem(value: subject, child: Text(subject,overflow:TextOverflow.ellipsis))],
          onChanged: widget.initial!=null?null:(v) { if(v!=null) setState(() { _subject=v; _assignmentId=widget.assignments.firstWhere((a)=>a.subject==v).id; }); }),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(key: ValueKey(_subject), initialValue: _assignmentId, isExpanded: true,
          decoration: const InputDecoration(labelText: 'Responsible subject teacher'),
          items: [for (final a in teachers) DropdownMenuItem(value: a.id,
            child: Text(widget.teacherNames[a.staffId] ?? a.staffId, overflow: TextOverflow.ellipsis))],
          onChanged: (v) => setState(() => _assignmentId = v)),
        if (!widget.assignmentOnly) ...[
          const SizedBox(height: 12),
          ListTile(contentPadding: EdgeInsets.zero, title: const Text('Paper date'),
            subtitle: Text(examDateKey(_date)), trailing: const Icon(Icons.calendar_month),
            onTap: () async {
              final d = await showDatePicker(context: context, initialDate: _date,
                firstDate: widget.start, lastDate: widget.end,
                selectableDayPredicate:(day)=>widget.availableDays.any((d)=>examDateKey(d)==examDateKey(day)));
              if (d != null && mounted) setState(() => _date = d);
            }),
          DropdownButtonFormField<String>(initialValue: _type, isExpanded: true,
            decoration: const InputDecoration(labelText: 'Paper type'),
            items: [for (final type in paperTypes) DropdownMenuItem(value: type, child: Text(type))],
            onChanged: (v) { if (v != null) setState(() => _type = v); }),
          const SizedBox(height: 12),
          TextField(controller: _marks, keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Maximum marks')),
          const SizedBox(height: 12),
          ListTile(contentPadding:EdgeInsets.zero,title:const Text('Paper start time (PKT)'),
            subtitle:Text(examClock(_paperStart)),trailing:const Icon(Icons.schedule),onTap:()=>_pickTime(true)),
          ListTile(contentPadding:EdgeInsets.zero,title:const Text('Paper end time (PKT)'),
            subtitle:Text('${examClock(_paperEnd)} • ${_paperEnd-_paperStart} minutes'),
            trailing:const Icon(Icons.schedule),onTap:()=>_pickTime(false)),
          const SizedBox(height: 12),
          TextField(controller: _notes, maxLines: 3, maxLength: 1000,
            decoration: const InputDecoration(labelText: 'Room, syllabus or instructions')),
        ],
        if (_error != null) Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
      ])),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _save, child: Text(widget.initial==null?'Add':'Save changes'))]);
  }
}
