import 'dart:async';
import '../data/school_tenant_scope.dart';
import '../data/offline_attendance.dart';
import '../data/tenant_teacher_attendance.dart';
import 'student_avatar.dart';
import 'school_upload_queue_page.dart';
import 'school_data_admin_page.dart';
import '../data/school_admin_client.dart';
import 'package:flutter/material.dart';
import 'school_tab_motion.dart';

import '../data/attendance_repository.dart';
import '../data/school_errors.dart';
import '../data/school_repository.dart';
import 'classes_page.dart';
import 'school_cached_module.dart';
import 'school_responsive_layout.dart';
import 'attendance_teacher_assignments_page.dart';
import 'attendance_reports_tab.dart';

typedef AttendanceSaveCallback = Future<void> Function(
  String classId,
  DateTime date,
  Map<String, String> changes,
);

/// Online student attendance for one class and date at a time.
///
/// A status remains "Not marked" until somebody explicitly marks it.
/// Only changes are uploaded, and the current day's register is re-loadable.
class AttendancePage extends StatefulWidget {
  const AttendancePage({
    super.key,
    this.role = 'owner',
    this.initialTab=0,
    this.assignedClass,
    this.classesLoader,
    this.rosterLoader,
    this.marksLoader,
    this.saveOverride,
    this.tenant,
    this.teacherMember,
  });
  final TenantTeacherAttendance? teacherMember;
  final SchoolTenantScope? tenant;

  final int initialTab;
  final String role;
  /// A teacher can open only this class; the server verifies the assignment.
  final SchoolClass? assignedClass;
  final Future<List<SchoolClass>> Function()? classesLoader;
  final Future<List<StudentRecord>> Function(String classId)? rosterLoader;
  final Future<Map<String, String>> Function(String classId, DateTime date)?
      marksLoader;
  final AttendanceSaveCallback? saveOverride;

  @override
  State<AttendancePage> createState() => _AttendancePageState();
}

class _AttendancePageState extends State<AttendancePage>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final TabController _tabs = TabController(length: 2, vsync: this,initialIndex:widget.initialTab.clamp(0,1).toInt(), animationDuration: schoolTabDuration);
  late final SchoolRepository _school = SchoolRepository(tenant:widget.tenant);
  late final AttendanceRepository _attendance = AttendanceRepository(tenant:widget.tenant);

  List<SchoolClass> _classes = const [];
  List<StudentRecord> _roster = const [];
  Map<String, String> _marks = {};
  Map<String, String> _savedMarks = {};
  late DateTime _date = _tenantTeacher?DateTime.now().toUtc().add(const Duration(hours:5)):DateTime.now();
  String? _classId;
  String _search = '';
  bool _unmarkedOnly = false;
  bool _classesLoading = true;
  bool _loadingRegister = false;
  bool _saving = false;
  bool _registerLoaded = false;
  bool _readOnlyRegister=false;
  String? _registerWarning;
  String? _classError;
  String? _registerError;
  int _generation = 0;
  int _reportRevision = 0;
  Timer? _uploadStatusTimer;
  int _queuedMarks=0,_blockedMarks=0;
  String _blockedReason='';
  bool _uploadStatusUnavailable=false;
  bool get _tenantTeacher=>widget.teacherMember!=null;
  bool _tenantSyncing=false,_tenantSyncBlocked=false,_tenantRegisterPending=false;
  int _tenantPending=0;
  String? _tenantSyncError;
  Future<void> _syncTenant({bool manual=false})async{
    final member=widget.teacherMember;
    if(member==null||!member.offlineAvailable||!mounted||_tenantSyncing||_saving||_loadingRegister||_pending.isNotEmpty||(_tenantSyncBlocked&&!manual))return;
    setState((){_tenantSyncing=true;_tenantSyncError=null;});
    try{
      final count=await member.pendingCount();
      if(!mounted)return;
      setState(()=>_tenantPending=count);
      if(count==0){setState(()=>_tenantSyncBlocked=false);return;}
      final uploaded=await member.syncPending();
      if(!mounted)return;
      setState((){_tenantPending=0;_tenantSyncBlocked=false;});
      if(uploaded>0&&_classId!=null)await _loadRegister(force:true);
    }catch(error){
      if(!mounted)return;
      final blocked=!TenantTeacherAttendance.connectivityFailure(error);
      setState((){_tenantSyncBlocked=blocked;_tenantSyncError=schoolErrorMessage(error);});
      try{final count=await member.pendingCount();if(mounted)setState(()=>_tenantPending=count);}catch(_){}
    }finally{if(mounted)setState(()=>_tenantSyncing=false);}
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state){
    if(state==AppLifecycleState.resumed&&_tenantTeacher)unawaited(_syncTenant());
  }
  bool get _offlineTeacher=>!_tenantTeacher&&_teacherClass&&widget.saveOverride==null&&OfflineAttendance.supported;
  Future<void> _openUploadReview()async{
    if(!_offlineTeacher||!mounted)return;
    await Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>const SchoolUploadQueuePage()));
    if(!mounted)return;
    await _refreshUploadStatus();
    if(mounted&&!_saving&&!_loadingRegister&&_pending.isEmpty)await _loadRegister();
  }
  Future<void> _refreshUploadStatus()async{
    if(!_offlineTeacher||!mounted)return;
    try{
      final jobs=await OfflineAttendance.pending();
      if(!mounted)return;
      var pending=0,blocked=0;
      final reasons=<String>{};
      for(final job in jobs){
        final count=(job['marks'] as Map).length;
        if(job['state']=='blocked'){
          blocked+=count;
          if(job['error'] is String)reasons.add(job['error'] as String);
        }else{pending+=count;}
      }
      final reason=reasons.join(' · ');
      if(pending!=_queuedMarks||blocked!=_blockedMarks||reason!=_blockedReason||_uploadStatusUnavailable){
        setState((){_queuedMarks=pending;_blockedMarks=blocked;_blockedReason=reason;_uploadStatusUnavailable=false;});
      }
    }catch(_){if(mounted&&!_uploadStatusUnavailable)setState(()=>_uploadStatusUnavailable=true);}
  }

  bool get _teacherClass => widget.tenant==null&&widget.role == 'teacher' && widget.assignedClass != null;
  bool get _canEdit => (widget.tenant==null||SchoolTenantScope.attendanceEnabled)&&!_readOnlyRegister&&!_tenantSyncing&&!_tenantRegisterPending&&(canManageAttendance(widget.role) || _teacherClass);

  AttendanceSummary get _summary =>
      AttendanceSummary.fromMarks(_roster, _marks);

  Map<String, String> get _pending {
    final changes = <String, String>{};
    for (final student in _roster) {
      final current = _marks[student.id] ?? 'unmarked';
      final previous = _savedMarks[student.id] ?? 'unmarked';
      if (current != previous) changes[student.id] = current;
    }
    return changes;
  }

  @override
  void initState() {
    super.initState();
    _tabs.addListener(() {
      if (mounted) setState(() {});
    });
    _loadClasses();
    if(_tenantTeacher){
      WidgetsBinding.instance.addObserver(this);
      if(widget.teacherMember!.offlineAvailable){
        _uploadStatusTimer=Timer.periodic(const Duration(seconds:30),(_)=>unawaited(_syncTenant()));
      }
    }
    if(_offlineTeacher&&!_tenantTeacher){
      unawaited(_refreshUploadStatus());
      _uploadStatusTimer=Timer.periodic(const Duration(seconds:5),(_)=>unawaited(_refreshUploadStatus()));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _uploadStatusTimer?.cancel();
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _loadClasses() async {
    if (!mounted) return;
    setState(() {
      _classesLoading = true;
      _classError = null;
    });
    try {
      final loaded = _teacherClass
          ? [widget.assignedClass!]
          : await (widget.classesLoader?.call() ?? _school.watchClasses().first)
              .timeout(const Duration(seconds: 22));
      if (!mounted) return;
      final active = loaded.where((c) => c.active).toList();
      active.sort((a, b) => a.label.compareTo(b.label));
      final selected = active.any((c) => c.id == _classId)
          ? _classId : active.isEmpty ? null : active.first.id;
      setState(() {
        _classes = active;
        _classesLoading = false;
        _classId = selected;
      });
      if (selected != null) {
        await _loadRegister();
      } else {
        setState(() {
          _roster = const [];
          _marks = {};
          _savedMarks = {};
          _registerLoaded = true;
        });
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _classesLoading = false;
        _classError = schoolErrorMessage(error);
      });
    }
  }

  Future<bool> _discardIfNeeded() async {
    if (_pending.isEmpty) return true;
    final discard = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Unsaved attendance'),
        content: const Text(
          'You have unsaved marks. Discard them and open another register?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep editing'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Discard changes'),
          ),
        ],
      ),
    );
    return discard == true;
  }

  Future<void> _changeClass(String? next) async {
    if (next == null || next == _classId || _saving) return;
    if (!await _discardIfNeeded()) return;
    if (!mounted) return;
    setState(() => _classId = next);
    await _loadRegister();
  }

  Future<void> _changeDate() async {
    if (_saving||_tenantSyncing) return;
    final today = _tenantTeacher?DateTime.now().toUtc().add(const Duration(hours:5)):DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2000),
      lastDate: today,
      helpText: 'Attendance date',
    );
    if (picked == null || attendanceDateKey(picked) == attendanceDateKey(_date)) {
      return;
    }
    if (!mounted || !await _discardIfNeeded()) return;
    if (!mounted) return;
    setState(() => _date = picked);
    await _loadRegister();
  }

  Future<void> _refresh() async {
    if (_saving || _tenantSyncing || !await _discardIfNeeded() || !mounted) return;
    if (_classes.isEmpty) {
      await _loadClasses();
    } else {
      await _loadRegister(force:true);
    }
  }

  Future<void> _openClassSetup() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => widget.tenant!=null?ClassesPage(tenant:widget.tenant):SchoolCachedModule(title:'Classes & sections',categories:const ['Classes'],liveBuilder:(_)=>const ClassesPage())),
    );
    if (mounted) await _loadClasses();
  }

  Future<void> _loadRegister({bool force=false}) async {
    final classId = _classId;
    if (classId == null) return;
    final selectedDate=_date;
    final generation = ++_generation;
    if (!mounted) return;
    setState(() {
      _loadingRegister = true;
      _registerLoaded = false;
      _registerError = null;
      _readOnlyRegister=false;_registerWarning=null;_tenantRegisterPending=false;
      _roster = const [];
      _marks = {};
      _savedMarks = {};
    });
    try {
      final DailyAttendanceRegister result;
      var tenantPending=false;
      var tenantCount=0;
      if(_tenantTeacher){
        final member=widget.teacherMember!;
        final loaded=await member.registerForDisplay(classId,attendanceDateKey(selectedDate));
        final roster=(loaded.register['students'] as List).map((raw){
          final row=raw as Map;
          return StudentRecord(id:row['id'] as String,admissionNo:row['id'] as String,fullName:(row['name']??'').toString(),classId:classId,guardianName:(row['guardianName']??'').toString(),guardianPhone:'',gender:'Not specified',rollNo:(row['rollNo']??'').toString(),active:true);
        }).toList()..sort((a,b)=>a.listName.compareTo(b.listName));
        final ids=roster.map((s)=>s.id).toSet();
        final marks=Map<String,String>.from(loaded.register['marks'] as Map);
        marks.addAll({for(final e in loaded.pending.entries)if(ids.contains(e.key))e.key:e.value});
        tenantPending=loaded.pending.isNotEmpty;
        tenantCount=await member.pendingCount();
        result=(roster:roster,marks:marks,readOnly:false,warning:tenantPending?'This register has unsent attendance. Sync before editing again.':loaded.offline?'Using downloaded attendance. Changes are saved on this device until synchronized.':null);
      }else if(!_teacherClass&&widget.rosterLoader==null&&widget.marksLoader==null){
        result=await _attendance.loadDailyRegister(classId,selectedDate,force:force);
      }else{
        final values=await Future.wait<Object>([
          widget.rosterLoader?.call(classId)??(_teacherClass?_attendance.loadSafeRoster(classId,preferLocal:!force):_attendance.loadRoster(classId,force:force)),
          widget.marksLoader?.call(classId,selectedDate)??_attendance.loadMarks(classId,selectedDate,forAttendanceTeacher:_teacherClass),
        ]);
        result=(roster:values[0] as List<StudentRecord>,marks:values[1] as Map<String,String>,readOnly:false,warning:null);
      }
      if (!mounted || generation != _generation) return;
      setState(() {
        _roster = result.roster;
        _marks = Map<String, String>.from(result.marks);
        _savedMarks = Map<String, String>.from(result.marks);
        _readOnlyRegister=result.readOnly;_registerWarning=result.warning;
        if(_tenantTeacher){_tenantRegisterPending=tenantPending;_tenantPending=tenantCount;}
        _registerLoaded = true;
        _loadingRegister = false;
        _reportRevision++;
      });
    } catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _loadingRegister = false;
        _registerError = schoolErrorMessage(error,operation:'attendance-load');
      });
    }
  }

  void _mark(String studentId, String status) {
    if (!_canEdit || _saving || !_registerLoaded) return;
    setState(() {
      _marks[studentId] = status;
    });
  }

  void _markRemainingPresent() {
    if (!_canEdit || !_registerLoaded || _saving) return;
    setState(() {
      for (final student in _roster) {
        if (!attendanceStatuses.contains(_marks[student.id])) {
          _marks[student.id] = 'present';
        }
      }
    });
  }

  Future<void> _save() async {
    final classId = _classId;
    final changes = Map<String,String>.of(_pending);
    if (!_canEdit || _saving || classId == null || changes.isEmpty) return;
    setState(() => _saving = true);
    try {
      if(_tenantTeacher){
        final member=widget.teacherMember!;
        final expected={for(final id in changes.keys)id:_savedMarks[id]??'unmarked'};
        if(member.offlineAvailable){
          await member.queue(classId,attendanceDateKey(_date),changes,expected:expected);
          if(!mounted)return;
          setState((){_savedMarks.addAll(changes);_tenantRegisterPending=true;_tenantPending++;_reportRevision++;});
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Attendance saved on this device; waiting for server confirmation.')));
        }else{
          await member.saveOnline(classId,attendanceDateKey(_date),changes,expected);
          if(!mounted)return;
          setState((){_savedMarks.addAll(changes);_reportRevision++;});
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Attendance saved to server.')));
        }
        return;
      }
      int correctionCount=0;
      // New daily marks are durably queued before acknowledging Save.
      // Existing marks still use the original online correction workflow.
      if(_offlineTeacher){
        final newMarks={for(final entry in changes.entries)
          if(!_savedMarks.containsKey(entry.key)&&attendanceStatuses.contains(entry.value))entry.key:entry.value};
        if(newMarks.isNotEmpty){
          await OfflineAttendance.enqueue(classId,attendanceDateKey(_date),newMarks);
          if(!mounted)return;
          setState((){_savedMarks.addAll(newMarks);_queuedMarks+=newMarks.length;_reportRevision++;});
          changes.removeWhere((id,_)=>newMarks.containsKey(id));
          unawaited(_refreshUploadStatus());
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('New attendance saved on this device. It will upload automatically when connected.')));
          if(changes.isEmpty)return;
        }
      }
      if(_teacherClass&&widget.saveOverride==null&&changes.keys.any(_savedMarks.containsKey)){
        if(_offlineTeacher){
          final jobs=await OfflineAttendance.pending();
          if(jobs.any((job)=>job['classId']==classId&&job['date']==attendanceDateKey(_date)&&(job['marks'] as Map).keys.any(changes.containsKey))){
            throw StateError('Open the offline upload queue to resolve any pending or conflicting marks before changing them.');
          }
        }
        final mode=(await SchoolAdminClient().request('status'))['mode'];
        if(mode=='production'){
          for(final id in changes.keys.toList()){
            final before=_savedMarks[id];
            if(before==null)continue;
            if(!mounted)return;
            final proposed=changes.remove(id)!;
            final accepted=await requestSchoolCorrection(context,path:'attendance_days/'+attendanceDayId(classId,_date)+'/marks/'+id,data:{'status':before},proposed:proposed);
            if(accepted)correctionCount++;
            if(!mounted)return;
            setState(()=>_marks[id]=before);
          }
        }
      }
      if (widget.saveOverride != null) {
        await widget.saveOverride!(classId, _date, changes);
      } else {
        await _attendance.saveChanges(
          classId: classId, date: _date, changes: changes,
          expected: _savedMarks,
          forAttendanceTeacher: _teacherClass);
      }
      if (!mounted) return;
      setState(() {
        _savedMarks.addAll(changes);
        _reportRevision++;
      });
      if(correctionCount>0){
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(correctionCount.toString()+' correction request(s) submitted. New attendance entries, if any, saved.')));
        return;
      }
      if(changes.isEmpty)return;
      final totalUnmarked = _summary.unmarked;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(
          totalUnmarked == 0
              ? 'Attendance saved. All ${_roster.length} students marked.'
              : 'Saved ${changes.length} change(s). ${totalUnmarked} students still unmarked.',
        )),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 7),
          content: Text('Attendance not fully saved: ${schoolErrorMessage(error, operation: 'attendance-save')}'),
        ),
      );
    } finally {
      if (mounted){setState(() => _saving = false);if(_tenantTeacher&&_tenantRegisterPending)unawaited(_syncTenant());}
    }
  }

  Widget _indicator(String label, int value, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text('${label}: ${value}',
        style: TextStyle(
          fontSize: 11, fontWeight: FontWeight.w700, color: color)),
    );
  }

  Widget _studentCard(StudentRecord student) {
    final color = Theme.of(context).colorScheme;
    final selected = _marks[student.id] ?? 'unmarked';
    final name = student.fullName.trim();

    return Card(
      key: Key('attendance_student_${student.id}'),
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if(_tenantTeacher)CircleAvatar(radius:19,child:Text(name.isEmpty?'?':name.characters.first.toUpperCase()))else StudentAvatar(studentId:student.id,name:name,photoPath:student.photoPath,radius:19,tenant:widget.tenant),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(student.listName, maxLines: 2, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 2),
                      Text(
                        '${student.admissionNo} · ${studentClassLabel(student.classId)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10, color: color.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                if (selected != 'unmarked')
                  Icon(Icons.check_circle_outline_rounded, size: 18,
                    color: color.primary),
              ],
            ),
            const SizedBox(height: 9),
            Wrap(
              spacing: 6,
              runSpacing: 5,
              children: [
                for (final status in attendanceStatuses)
                  ChoiceChip(
                    key: Key('mark_${student.id}_${status}'),
                    label: Text(attendanceStatusLabels[status]!,
                      style: const TextStyle(fontSize: 11)),
                    selected: selected == status,
                    onSelected: _canEdit && !_saving
                        ? (_) => _mark(student.id, status)
                        : null,
                    visualDensity: VisualDensity.compact,
                  ),
                if (selected != 'unmarked' && _canEdit)
                  TextButton(
                    onPressed: _saving ? null
                        : () => _mark(student.id, 'unmarked'),
                    child: const Text('Clear', style: TextStyle(fontSize: 10)),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _statusView(String title, String detail,
      {IconData icon = Icons.info_outline_rounded, VoidCallback? retry}) {
    final color = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 30, 20, 30),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 38, color: color.onSurfaceVariant),
            const SizedBox(height: 10),
            Text(title, textAlign: TextAlign.center,
              style: const TextStyle(
                fontWeight: FontWeight.w800, fontSize: 14)),
            const SizedBox(height: 6),
            Text(detail, textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: color.onSurfaceVariant)),
            if (retry != null) ...[
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: retry,
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Retry'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme;
    final summary = _summary;
    final visible = _roster.where((student) {
      if (_unmarkedOnly &&
          attendanceStatuses.contains(_marks[student.id])) return false;
      if (_search.isEmpty) return true;
      final search = _search.toLowerCase();
      return student.listName.toLowerCase().contains(search) ||
          student.rollNo.contains(search) ||
          student.admissionNo.toLowerCase().contains(search);
    }).toList();
    final changes = _pending.length;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Student attendance', style: TextStyle(
          fontSize: 17, fontWeight: FontWeight.w700)),
        bottom: TabBar(
          controller: _tabs,
          tabs: const [
            Tab(text: 'Daily Register'),
            Tab(text: 'Reports & Analytics'),
          ],
        ),
        actions: [
          if (canManageAttendance(widget.role))
            IconButton(
              tooltip: 'Assign class attendance teachers',
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) =>
                  AttendanceTeacherAssignmentsPage(role: widget.role,tenant:widget.tenant))),
              icon: const Icon(Icons.assignment_ind_outlined),
            ),
          IconButton(
            tooltip: 'Reload attendance',
            onPressed: _saving ? null : _refresh,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      bottomNavigationBar: _tabs.index == 0 ? SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Center(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 670),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _canEdit && changes > 0 && !_saving
                      ? _save : null,
                  icon: _saving
                      ? const SizedBox(
                          width: 16, height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.cloud_upload_outlined, size: 18),
                  label: Text(_saving
                      ? 'Saving attendance…'
                      : changes > 0
                          ? 'Save attendance (${changes} changes)'
                          : !_registerLoaded?'Attendance not loaded':_tenantRegisterPending?'Saved on device · awaiting sync':_readOnlyRegister?'Saved register · read-only':_offlineTeacher&&_blockedMarks>0?'Attendance needs review':_offlineTeacher&&_queuedMarks>0?'Saved on device · awaiting sync':'Attendance saved'),
                ),
              ),
            ),
          ),
        ),
      ) : null,
      body: TabBarView(
                  physics: const SchoolTabPhysics(),
        controller: _tabs,
        children: [
          SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 950),
                child: CustomScrollView(
              key: const Key('attendance_scroll_view'),
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 15, 16, 10),
                  sliver: SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text('Daily class register',
                          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w800)),
                        const SizedBox(height: 4),
                        Text(
                          _teacherClass
                            ? 'Only your assigned class is shown. Unmarked is not absent.'
                            : 'Choose a class and date. Unmarked is not the same as absent.',
                          style: TextStyle(
                            fontSize: 11, color: color.onSurfaceVariant)),
                        const SizedBox(height: 12),
                        if(_tenantTeacher&&widget.teacherMember!.offlineAvailable)Card(child:ListTile(
                          leading:Icon(_tenantSyncBlocked?Icons.warning_amber_outlined:_tenantPending>0?Icons.cloud_upload_outlined:Icons.cloud_done_outlined),
                          title:Text(_tenantSyncing?'Synchronizing attendance…':_tenantSyncBlocked?'Attendance needs review':_tenantPending>0?'$_tenantPending register(s) awaiting sync':'Offline attendance ready after download'),
                          subtitle:Text(_tenantSyncError??'Only changed marks are uploaded. Conflicting or rejected records remain encrypted on this device.'),
                          trailing:IconButton(tooltip:'Sync attendance',onPressed:_saving||_tenantSyncing||_loadingRegister||_pending.isNotEmpty?null:()=>unawaited(_syncTenant(manual:true)),icon:const Icon(Icons.cloud_sync_outlined)),
                        )),
                        if(_offlineTeacher)Card(child:ListTile(
                          leading:Icon(_blockedMarks>0?Icons.warning_amber_outlined:_queuedMarks>0?Icons.cloud_upload_outlined:Icons.cloud_done_outlined),
                          title:Text(_uploadStatusUnavailable?'Local sync status unavailable':_blockedMarks>0?'Attendance needs review':_queuedMarks>0?'Saved on device · awaiting sync':'Offline attendance ready after roster download'),
                          subtitle:Text(_blockedMarks>0?'$_blockedMarks mark(s) need review. $_blockedReason $_queuedMarks pending.':_queuedMarks>0?'$_queuedMarks mark(s) waiting for server confirmation.':'Downloaded students are available offline. Existing marks may be unknown until synchronized. New entries are checked against the server; corrections require internet.'),
                          onTap:_openUploadReview,
                          trailing:IconButton(tooltip:_blockedMarks>0?'Review offline conflicts':'Open upload queue',onPressed:_openUploadReview,icon:Icon(_blockedMarks>0?Icons.rule:Icons.cloud_sync_outlined)),
                        )),
                        if (_classError != null) ...[
                          Text(_classError!, style: TextStyle(
                            color: color.error, fontSize: 12)),
                          TextButton(
                            onPressed: _loadClasses,
                            child: const Text('Retry class list'),
                          ),
                        ],
                        if (_classesLoading)
                          const LinearProgressIndicator(minHeight: 2),
                        SchoolResponsivePair(
                          breakpoint:350,firstFlex:3,secondFlex:2,
                          first: DropdownButtonFormField<String>(
                                key: const Key('attendance_class_selector'),
                                value: _classId,
                                isExpanded: true,
                                decoration: const InputDecoration(
                                  labelText: 'Class & section'),
                                items: _classes.map((c) =>
                                    DropdownMenuItem(
                                      value: c.id,
                                      child: Text(c.label,
                                        overflow: TextOverflow.ellipsis)))
                                    .toList(),
                                onChanged: _saving || _classesLoading || _teacherClass
                                    ? null : _changeClass,
                              ),
                            second: OutlinedButton.icon(
                              key: const Key('attendance_date_picker'),
                              onPressed: _saving ? null : _changeDate,
                              icon: const Icon(Icons.calendar_month_outlined,
                                size: 18),
                              label: Text(attendanceDateKey(_date),
                                style: const TextStyle(fontSize: 11)),
                            ),
                        ),
                        if (!_teacherClass && !_classesLoading && _classes.isEmpty) ...[
                          const SizedBox(height: 9),
                          OutlinedButton.icon(
                            onPressed: _openClassSetup,
                            icon: const Icon(Icons.add_rounded, size: 17),
                            label: const Text('Create your first class'),
                          ),
                        ],
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 7,
                          runSpacing: 7,
                          children: [
                            _indicator('Present', summary.present, color.primary),
                            _indicator('Absent', summary.absent, color.error),
                            _indicator('Late', summary.late, color.tertiary),
                            _indicator('Leave', summary.leave, color.secondary),
                            _indicator('Unmarked', summary.unmarked,
                              color.onSurfaceVariant),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing:10,runSpacing:4,crossAxisAlignment:WrapCrossAlignment.center,
                          alignment:WrapAlignment.spaceBetween,
                          children: [
                              Text(
                                _registerLoaded
                                    ? '${summary.marked} / ${summary.total} marked'
                                    : _classId==null?'Select a class to begin':_loadingRegister?'Loading selected class…':'Selected register unavailable',
                                style: const TextStyle(
                                  fontSize: 12, fontWeight: FontWeight.w700),
                              ),
                            if (_roster.isNotEmpty && _canEdit)
                              TextButton.icon(
                                onPressed: _saving ? null
                                    : _markRemainingPresent,
                                icon: const Icon(Icons.done_all, size: 17),
                                label: const Text('Mark remaining present',
                                  style: TextStyle(fontSize: 11)),
                              ),
                          ],
                        ),
                        if(_registerWarning!=null)Text(_registerWarning!,style:TextStyle(color:color.error,fontSize:12)),
                        const SizedBox(height: 3),
                        TextField(
                          key: const Key('attendance_search_input'),
                          onChanged: (value) =>
                              setState(() => _search = value.trim()),
                          decoration: const InputDecoration(
                            hintText: 'Search student or roll number',
                            prefixIcon: Icon(Icons.search_rounded, size: 20)),
                          ),
                        const SizedBox(height: 5),
                        Wrap(
                          spacing:10,runSpacing:4,crossAxisAlignment:WrapCrossAlignment.center,
                          children: [
                            FilterChip(
                              label: const Text('Unmarked only',
                                style: TextStyle(fontSize: 11)),
                              selected: _unmarkedOnly,
                              onSelected: (selected) =>
                                  setState(() => _unmarkedOnly = selected),
                            ),
                            if (_pending.isNotEmpty)
                              Text('${_pending.length} unsaved',
                                style: TextStyle(
                                  fontSize: 11, color: color.error)),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                if (_loadingRegister)
                  SliverToBoxAdapter(
                    child: _statusView(
                      'Loading attendance',
                      'Loading downloaded students and saved attendance.',
                      icon: Icons.hourglass_top_rounded),
                  )
                else if (_registerError != null)
                  SliverToBoxAdapter(
                    child: _statusView(
                      'Could not load register',
                      _registerError!,
                      icon: Icons.cloud_off_outlined,
                      retry: _loadRegister),
                  )
                else if (!_registerLoaded || _classId == null)
                  SliverToBoxAdapter(
                    child: _statusView(
                      'Select a class',
                      'The selected class will show its active students here.',
                      icon: Icons.school_outlined),
                  )
                else if (_roster.isEmpty)
                  SliverToBoxAdapter(
                    child: _statusView(
                      'No active students in this class',
                      'Admit students to this class before taking attendance.',
                      icon: Icons.groups_outlined),
                  )
                else if (visible.isEmpty)
                  SliverToBoxAdapter(
                    child: _statusView(
                      'No matching students',
                      'Change the search or unmarked-only filter.',
                      icon: Icons.search_off_rounded),
                  )
                else
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 110),
                    sliver: SliverList.builder(
                      itemCount: visible.length,
                      itemBuilder: (context, index) =>
                          _studentCard(visible[index]),
                    ),
                  ),
              ],
                ),
              ),
            ),
          ),
          SafeArea(
            child: _tabs.index!=1?const SizedBox.shrink():_tenantTeacher?const Center(child:Padding(padding:EdgeInsets.all(24),child:Text('Teacher attendance reports are not yet enabled for isolated school accounts.'))):_classId == null || !_registerLoaded||_readOnlyRegister
                ? Center(child: Text(_classesLoading
                    ? 'Loading class attendance…'
                    : _registerError ?? 'Choose a class in Daily Register first.'))
                : Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 950),
                      child: AttendanceReportsTab(
                        key: ValueKey(
                          'attendance_report_${_classId}_${attendanceDateKey(_date)}_$_reportRevision'),
                        classId: _classId!,
                        classLabel: _classes
                            .where((schoolClass) => schoolClass.id == _classId)
                            .map((schoolClass) => schoolClass.label)
                            .firstOrNull ?? _classId!,
                        roster: _roster,
                        referenceDate: _date,
                        forTeacher: _teacherClass,
                        marksLoader: widget.marksLoader,tenant:widget.tenant,
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
