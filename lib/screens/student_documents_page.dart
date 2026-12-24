import '../data/school_repository.dart';
import '../data/school_tenant_scope.dart';
import '../data/school_print_identity.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'student_avatar.dart';
import 'school_print_wizard.dart';
import 'school_leaving_certificate_page.dart';
import 'award_certificate_page.dart';
import '../data/award_certificate_pdf.dart';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'school_tab_motion.dart';
import '../data/finance_models.dart';
import '../data/student_invoice_repository.dart';
import '../data/student_print_documents.dart';
import '../data/student_id_cards.dart';
import 'student_id_print_options.dart';
import 'student_admin_generator_page.dart';
import 'staff_document_generator_page.dart';
import 'finance_document_generator_page.dart';
import 'document_studio_page.dart';
import 'package:pdfrx/pdfrx.dart';

import '../data/admission_storage.dart';
import '../data/school_errors.dart';
import '../data/student_documents_repository.dart';

class StudentDocumentsPage extends StatefulWidget {
  const StudentDocumentsPage({super.key, required this.role, this.folderLoader,this.studentId='',this.initialAction='',this.initialTab=0,this.initialGenerator='',this.tenant});
  final SchoolTenantScope? tenant;
  final String role;
  final String studentId,initialAction,initialGenerator;
  final int initialTab;
  final Future<List<StudentDocumentFolder>> Function()? folderLoader;

  @override
  State<StudentDocumentsPage> createState() => _StudentDocumentsPageState();
}

class _StudentDocumentsPageState extends State<StudentDocumentsPage> with SingleTickerProviderStateMixin {
  int get _lastTab=>widget.studentId.isEmpty?6:3;
  late final TabController _tabs;
  @override void initState(){super.initState();_tabs=TabController(length:_lastTab+1,vsync:this,initialIndex:widget.initialTab.clamp(0,_lastTab).toInt());}
    @override void dispose(){_tabs.dispose();super.dispose();}
  late final StudentDocumentsRepository _repository = StudentDocumentsRepository(tenant:widget.tenant);
  late final AdmissionStorage _storage = AdmissionStorage(tenant:widget.tenant);
  late Future<List<StudentDocumentFolder>> _folders = _load();
  String _query = '';
  String _classFilter = '';
  bool _withFilesOnly = false;
  bool _busy = false;
  String? _invoiceStage;
  bool _initialHandled=false;

  void _invoiceProgress(String stage) {
    if (mounted) setState(() => _invoiceStage = stage);
  }

  Future<List<StudentDocumentFolder>> _load() async {
    if(widget.folderLoader!=null)return widget.folderLoader!();
    if(widget.studentId.isEmpty)return _repository.loadFolders();
    final db=FirebaseFirestore.instance;
    CollectionReference<Map<String,dynamic>> collection(String n)=>widget.tenant?.collection(n)??db.collection(n);
    const server=GetOptions(source:Source.server);
    final student=await collection('students').doc(widget.studentId).get(server);
    final data=student.data();
    if(data==null||data['status']=='draft')throw StateError('Student record is unavailable.');
    final classId=(data['classId']??'').toString();
    final classes=<String,String>{};
    if(classId.isNotEmpty){
      final c=(await collection('classes').doc(classId).get(server)).data();
      if(c!=null)classes[classId]=[c['name'],c['section']].where((v)=>v!=null&&v.toString().isNotEmpty).join(' – ');
    }
    return [StudentDocumentFolder.fromData(student.id,data,classes)];
  }

  void _refresh() => setState(() => _folders = _load());

  void _message(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<bool> _confirm(String title, String detail, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title), content: Text(detail),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(context, true),
                child: Text(action)),
          ],
        ),
      ) ?? false;

  Future<void> _cleanup(String path) async {
    if (!AdmissionStorage.isR2Path(path)) return;
    try {
      await _storage.deleteFile(path);
    } catch (_) {
      _message('Student record updated, but old file cleanup failed.');
    }
  }

  Future<void> _upload(StudentDocumentFolder folder) async {
    if (_busy || !canManageStudentDocuments(widget.role)) return;
    final kind = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Choose document type'),
        children: [
          for (final entry in studentDocumentKinds.entries)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, entry.key),
              child: Padding(padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(entry.value)),
            ),
        ],
      ),
    );
    if (!mounted || kind == null || _busy) return;
    final key = kind == 'other' ? 'other_${DateTime.now().microsecondsSinceEpoch}' : kind;
    final previous = folder.attachments[key];
    if (previous != null && !await _confirm('Replace document?',
        'Replace the existing ${studentDocumentKinds[kind]} for ${folder.name}?', 'Replace')) return;
    if (!mounted || _busy) return;
    setState(() => _busy = true);
    try {
      final file = await _storage.uploadDocument(folder.id, kind);
      if (file == null) return;
      final oldPath = previous?['path']?.toString() ?? '';
      await _repository.changeAttachment(studentId: folder.id, key: key,
          expectedPath: oldPath, replacement: file);
      _message('Document saved for ${folder.name}.');
      if (mounted) _refresh();
      if (oldPath != file['path']) await _cleanup(oldPath);
    } catch (error) {
      _message(schoolErrorMessage(error));
      // Do not delete an uploaded object when the commit outcome is uncertain.
      if (mounted) _refresh();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove(StudentDocumentFolder folder, String key,
      Map<String, dynamic> file) async {
    if (_busy || !canManageStudentDocuments(widget.role)) return;
    final name = file['name']?.toString() ?? 'this document';
    if (!await _confirm('Remove document?',
        widget.tenant==null?'Remove $name from ${folder.name}’s folder? This cannot be undone.':'Remove $name from ${folder.name}’s folder? The private storage object is retained pending secure cleanup.', 'Remove')) return;
    if (!mounted || _busy) return;
    setState(() => _busy = true);
    try {
      final path = file['path']?.toString() ?? '';
      await _repository.changeAttachment(studentId: folder.id, key: key,
          expectedPath: path, replacement: null);
      _message('Document removed.');
      if (mounted) _refresh();
      await _cleanup(path);
    } catch (error) {
      _message(schoolErrorMessage(error));
      if (mounted) _refresh();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _preview(StudentDocumentFolder folder, Map<String, dynamic> file) {
    if (_busy) return;
    final path = file['path']?.toString() ?? '';
    if (path.isEmpty) {
      _message('This document has no storage path.');
      return;
    }
    Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => _DocumentPreview(
        student: folder, file: file, storage: _storage,
      ),
    ));
  }

  Widget _fileTile(StudentDocumentFolder folder, String key,
      Map<String, dynamic> file, {bool photo = false}) {
    final name = file['name']?.toString() ?? 'Document';
    final type = file['contentType']?.toString() ?? '';
    final image = photo || type.startsWith('image/') ||
        RegExp(r'\.(png|jpe?g|webp)$', caseSensitive: false).hasMatch(name);
    final bytes = file['bytes'];
    final label = photo ? 'Profile photo' : StudentDocumentFolder.documentKindLabel(key, file);
    return ListTile(
      leading: Icon(image ? Icons.image_outlined : Icons.picture_as_pdf_outlined,
          color: Theme.of(context).colorScheme.primary),
      title: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text(bytes is num ? '$label • ${(bytes / 1024).toStringAsFixed(1)} KB' : label),
      onTap: _busy ? null : () => _preview(folder, file),
      trailing: photo
          ? const Icon(Icons.chevron_right)
          : IconButton(tooltip: 'Remove document',
              onPressed: _busy ? null : () => _remove(folder, key, file),
              icon: const Icon(Icons.delete_outline)),
    );
  }

  bool get _invoicesAvailable=>widget.tenant==null||widget.role=='owner'&&SchoolTenantScope.financeEnabled;
  Future<void> _generateInvoices(List<StudentDocumentFolder> folders) async {
    if(!_invoicesAvailable)return;
    if (_busy || !canManageStudentDocuments(widget.role)) return;
    final students = folders.where((f) => f.status != 'draft').toList();
    if (students.isEmpty) {
      _message('No eligible students to invoice.');
      return;
    }
    setState(() {
      _busy = true;
      _invoiceStage = 'Loading fee records for ' + students.length.toString() + ' students…';
    });
    try {
      final repo = StudentInvoiceRepository(tenant:widget.tenant);
      final ids = students.map((f) => f.id).toSet();
      var bills = await repo.loadBills(ids);
      if (!mounted) return;
      final now = widget.tenant==null?DateTime.now():DateTime.now().toUtc().add(const Duration(hours:5));
      final categories = <String>{
        ...financeOneTimeCategories,
        for (final entries in bills.values)
          for (final bill in entries)
            if (bill.category == 'one_time' && !bill.isPaid)
              StudentFeeInvoice.otherCategory(bill),
      }.toList()..sort();
      _invoiceProgress('Choose which charges to include.');
      final options = await showDialog<_InvoiceOptions>(
        context: context,
        builder: (_) => _InvoiceOptionsDialog(
          categories: categories, count: students.length, through: now,materialsAvailable:widget.tenant==null),
      );
      if (!mounted || options == null) return;
      RegisteredPrintIdentity? branding;Uint8List? logo;
      if(widget.tenant!=null){final verified=await SchoolTenantScope.verifyOwner(schoolId:widget.tenant!.schoolId);if(verified.uid!=widget.tenant!.uid)throw StateError('School session changed.');branding=RegisteredPrintIdentity.fromData(await verified.registeredIdentity());final storage=AdmissionStorage(tenant:verified);try{logo=await storage.downloadSchoolLogoIfPresent();}finally{storage.close();}bills=await repo.loadBills(ids);repo.checkSession();}
      if (options.material) _invoiceProgress('Loading outstanding material charges…');
      final material = options.material
          ? await repo.loadMaterialDues(ids) : <String, int>{};
      if (!mounted) return;
      _invoiceProgress('Calculating balances for ' + students.length.toString() + ' students…');
      final invoices = <String, StudentFeeInvoice>{};
      final invalid = <String>[];
      for (final f in students) {
        try {
          invoices[f.id] = StudentFeeInvoice.build(through: now,
            bills: bills[f.id] ?? const <FinanceBill>[],
            includeOther: options.other,
            includeTransport: options.transport,
            materialDue: material[f.id] ?? 0);
        } catch (error) {
          invalid.add(f.name + ' (' + f.registrationNo + '): ' + schoolErrorMessage(error));
        }
      }
      if (invalid.isNotEmpty) {
        // Do not silently omit a student or an unpaid fee.
        throw StateError('Cannot generate a complete invoice set. Correct these fee records:\n' + invalid.join('\n'));
      }
      _invoiceProgress('Generating PDF for ' + students.length.toString() + ' students…');
      final pdf = await StudentPrintDocuments.invoices(students, invoices, now,branding:branding,registeredLogo:logo);
      if (!mounted) return;
      final name = students.length == 1
          ? 'Fee-invoice-' + students.first.registrationNo + '-' + financeMonth(now)
          : 'All-student-invoices-' + financeMonth(now);
      repo.checkSession();
      if(widget.tenant!=null){final verified=await SchoolTenantScope.verifyOwner(schoolId:widget.tenant!.schoolId);if(verified.uid!=widget.tenant!.uid)throw StateError('School session changed.');}
      if(!mounted)return;
      _invoiceProgress('Opening PDF preview…');
      await _openGenerated(pdf, name);
    } catch (error, stack) {
      if (!mounted) return;
      final stage = _invoiceStage ?? 'Invoice generation';
      debugPrint('Invoice generation failed: $stage ($error)');
      debugPrintStack(stackTrace: stack);
      await showDialog<void>(context: context, builder: (context) => AlertDialog(
        title: const Text('Invoice generation failed'),
        content: SizedBox(width: 480, child: SingleChildScrollView(
          child: SelectableText(stage + '\n\n' + schoolErrorMessage(error) + '\n\nDetails: ' + error.toString()),
        )),
        actions: [TextButton(onPressed: () => Navigator.pop(context),
          child: const Text('Close'))],
      ));
    } finally {
      if (mounted) setState(() {
        _busy = false;
        _invoiceStage = null;
      });
    }
  }

  Future<void> _generateIds(List<StudentDocumentFolder> candidates) async {
    if(widget.tenant!=null)return;
    if(_busy||!canManageStudentDocuments(widget.role))return;
    final active=candidates.where((s)=>s.active&&s.status!='draft').toList();
    if(active.isEmpty){_message('Select active enrolled students.');return;}
    final selection=await showDialog<StudentIdSelection>(context:context,builder:(_)=>StudentIdPrintOptions(students:active));
    if(selection==null||!mounted||_busy)return;
    setState(()=>_busy=true);
    try{
      final photos=<String,Uint8List>{};
      for(var i=0;i<selection.students.length;i+=4){
        final group=selection.students.skip(i).take(4);
        _invoiceProgress('Preparing ID photos ${i+1}–${(i+group.length)} of ${selection.students.length}…');
        await Future.wait(group.map((s)async{
          if(s.photoPath.isNotEmpty)photos[s.id]=await _storage.downloadFile(s.photoPath);
        }));
        if(!mounted)return;
      }
      _invoiceProgress('Generating front and back cards…');
      final bytes=await StudentIdCards.build(selection.students,options:selection.options,photos:photos);
      if(!mounted)return;
      final options=selection.options;
      await Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>SchoolPrintWizard(
        bytes:bytes,name:'Student-ID-cards-${financeMonth(options.issued)}',
        idCardLayout:options.layout==StudentIdLayout.a4Duplex?'a4':'individual',
        idCardFlip:options.flip==StudentIdFlip.longEdge?'long':'short',
      )));
    }catch(error){if(mounted)_message(schoolErrorMessage(error));}
    finally{if(mounted)setState((){_busy=false;_invoiceStage=null;});}
  }

  Future<void> _generateStudentDocument(StudentDocumentFolder student,{required bool idCard}) async {
    if(widget.tenant!=null){
      if(!idCard&&SchoolTenantScope.certificateEnabled&&SchoolTenantScope.studentExitEnabled&&student.status!='draft'&&mounted)await Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>SchoolLeavingCertificatePage(student:student,role:widget.role,tenant:widget.tenant)));
      return;
    }
    if(idCard){await _generateIds([student]);return;}
    if(_busy||!canManageStudentDocuments(widget.role)||student.status=='draft')return;
    setState(()=>_busy=true);
    try{
      final type=await showDialog<String>(context:context,builder:(dialogContext)=>SimpleDialog(
        title: const Text('Select certificate type'),
        children: [
          Padding(padding: const EdgeInsets.fromLTRB(24,0,24,8),child:Text(student.name)),
          ListTile(
            leading: const Icon(Icons.school_outlined),
            title: const Text('Enrollment certificate'),
            subtitle: const Text('Verify school enrollment'),
            onTap: ()=>Navigator.pop(dialogContext,'enrollment'),
          ),
          ListTile(
            leading: const Icon(Icons.workspace_premium_outlined),
            title: const Text('School Leaving Certificate'),
            subtitle: const Text('Review school data and print the official school template'),
            onTap: ()=>Navigator.pop(dialogContext,'leaving'),
          ),
          const Divider(),
          const Padding(padding:EdgeInsets.fromLTRB(24,8,24,4),child:Text('Awards & recognition')),
          for(final award in AwardCertificateType.values)
            ListTile(
              leading:Icon(award==AwardCertificateType.sports?Icons.sports_soccer:Icons.workspace_premium_outlined),
              title:Text(award.label),
              subtitle:Text(award.defaultAwardName+' • Choose from five designs'),
              onTap:()=>Navigator.pop(dialogContext,'award:'+award.name),
            ),
        ],
      ));
      if(!mounted||type==null)return;
      if(type=='leaving'){
        await Navigator.of(context).push<void>(MaterialPageRoute(
          builder:(_)=>SchoolLeavingCertificatePage(student:student,role:widget.role),
        ));
        return;
      }
      if(type.startsWith('award:')){
        final award=AwardCertificateType.values.byName(type.substring(6));
        await Navigator.of(context).push<void>(MaterialPageRoute(
          builder:(_)=>AwardCertificatePage(student:student,role:widget.role,type:award),
        ));
        return;
      }
      final bytes=await StudentPrintDocuments.certificate(student,DateTime.now());
      if(mounted)await _openGenerated(bytes,'Enrollment-certificate-'+student.registrationNo);
    }catch(error){if(mounted)_message(schoolErrorMessage(error));}
    finally{if(mounted)setState(()=>_busy=false);}
  }

  Future<void> _openGenerated(Uint8List bytes, String name) =>
      Navigator.of(context).push<void>(MaterialPageRoute(
        builder: (_) => SchoolPrintWizard(bytes: bytes, name: name),
      ));

  Widget _folder(StudentDocumentFolder folder) {
    final subtitle = [
      folder.registrationNo,
      if (folder.rollNo.isNotEmpty) 'Roll ${folder.rollNo}',
      if (folder.classLabel.isNotEmpty) folder.classLabel,
      if (folder.status == 'draft') 'Draft' else if (!folder.active) 'Archived',
      '${folder.fileCount} files',
    ].join(' • ');
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        key: PageStorageKey('documents-folder-${folder.id}'),
        initiallyExpanded:widget.studentId.isNotEmpty,
        leading: StudentAvatar(studentId:folder.id,name:folder.name,photoPath:folder.photoPath,tenant:widget.tenant),
        title: Text(studentListName(folder.name,folder.guardianName),maxLines:2,overflow:TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text(subtitle),
        children: [
          if (folder.fileCount == 0)
            const Padding(padding: EdgeInsets.all(16), child: Text('No files uploaded.')),
          if (folder.photoPath.isNotEmpty)
            _fileTile(folder, 'photo', {
              'name': 'Profile photo.webp', 'path': folder.photoPath,
              'contentType': 'image/webp',
            }, photo: true),
          for (final entry in folder.attachments.entries)
            _fileTile(folder, entry.key, entry.value),
          Align(
            alignment: Alignment.centerRight,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
              child: Wrap(spacing: 8, runSpacing: 8, children: [
                OutlinedButton.icon(
                  onPressed: _busy || !_storage.configured
                      ? null : () => _upload(folder),
                  icon: const Icon(Icons.upload_file_outlined),
                  label: const Text('Upload document'),
                ),
                FilledButton.tonalIcon(
                  onPressed: !_invoicesAvailable || _busy || folder.status == 'draft' ? null : () => _generateInvoices([folder]),
                  icon: const Icon(Icons.receipt_long_outlined),
                  label: const Text('Invoice'),
                ),
                OutlinedButton.icon(
                  onPressed: widget.tenant!=null || _busy || folder.status == 'draft' || !folder.active ? null : () => _generateStudentDocument(folder, idCard: true),
                  icon: const Icon(Icons.badge_outlined), label: const Text('ID card'),
                ),
                OutlinedButton.icon(
                  onPressed: (widget.tenant!=null&&(!SchoolTenantScope.certificateEnabled||!SchoolTenantScope.studentExitEnabled)) || _busy || folder.status == 'draft' ? null : () => _generateStudentDocument(folder, idCard: false),
                  icon: const Icon(Icons.workspace_premium_outlined), label: const Text('Certificate'),
                ),
              ]),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!canManageStudentDocuments(widget.role)) {
      return Scaffold(appBar: AppBar(title: const Text('Documents Center')),
        body: const Center(child: Text('Only the owner or principal can manage student documents.')));
    }
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Documents Center'),
        actions: [IconButton(tooltip: 'Refresh folders',
          onPressed: _busy ? null : _refresh, icon: const Icon(Icons.refresh))],
        bottom:TabBar(controller:_tabs,isScrollable:true,tabAlignment:TabAlignment.start,tabs:[const Tab(text:'Files & invoices'),const Tab(text:'Forms'),const Tab(text:'Registers'),const Tab(text:'Letters'),if(widget.studentId.isEmpty)...[const Tab(text:'Staff'),const Tab(text:'Finance'),const Tab(text:'Document Studio')]]),
      ),
      body: TabBarView(controller:_tabs,physics:const SchoolTabPhysics(),children:[
      SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1000),
            child: FutureBuilder<List<StudentDocumentFolder>>(
              future: _folders,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError) {
                  return Center(child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Text(schoolErrorMessage(snapshot.error!), textAlign: TextAlign.center),
                      TextButton(onPressed: _refresh, child: const Text('Retry')),
                    ]),
                  ));
                }
                final all = snapshot.data ?? const <StudentDocumentFolder>[];
                if(!_initialHandled&&widget.studentId.isNotEmpty&&all.length==1){
                  _initialHandled=true;
                  WidgetsBinding.instance.addPostFrameCallback((_)async{
                    if(!mounted||!canManageStudentDocuments(widget.role))return;
                    if(widget.initialAction=='invoice')await _generateInvoices([all.single]);
                    if(widget.initialAction=='certificate')await _generateStudentDocument(all.single,idCard:false);
                    if(widget.initialAction=='id')await _generateStudentDocument(all.single,idCard:true);
                  });
                }
                final classes = all.map((f) => f.classLabel)
                    .where((v) => v.isNotEmpty).toSet().toList()..sort();
                final visible = all.where((f) => f.matches(_query) &&
                    (_classFilter.isEmpty || !classes.contains(_classFilter) || f.classLabel == _classFilter) &&
                    (!_withFilesOnly || f.fileCount > 0)).toList();
                final admitted = all.where((f) => f.status != 'draft').toList();
                final active = admitted.where((f) => f.active).toList();
                final count = all.fold<int>(0, (sum, f) => sum + f.fileCount);
                return Column(children: [
                  if (_busy) const LinearProgressIndicator(),
                  if (_invoiceStage != null)
                    Padding(padding: const EdgeInsets.all(8),
                      child: Text(_invoiceStage!, textAlign: TextAlign.center)),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Text('${all.length} student folders • $count files',
                          style: TextStyle(color: colors.onSurfaceVariant,fontSize:12)),
                      if (!_storage.configured && widget.folderLoader == null)
                        const Padding(padding: EdgeInsets.only(top: 8),
                          child: Text('File storage is not configured in this build. Set R2_WORKER_URL to preview or upload files.')),
                      const SizedBox(height: 12),
                      Row(crossAxisAlignment:CrossAxisAlignment.center,children:[
                        Expanded(flex:2,child:DropdownButtonFormField<String>(
                          key:const Key('documents_class_filter'),
                          initialValue:classes.contains(_classFilter)?_classFilter:'',
                          isExpanded:true,
                          decoration:const InputDecoration(labelText:'Class',isDense:true,contentPadding:EdgeInsets.symmetric(horizontal:10,vertical:12)),
                          items:[
                            const DropdownMenuItem(value:'',child:Text('All classes',overflow:TextOverflow.ellipsis)),
                            for(final name in classes)DropdownMenuItem(value:name,child:Text(name,overflow:TextOverflow.ellipsis)),
                          ],
                          onChanged:(value)=>setState(()=>_classFilter=value??''),
                        )),
                        const SizedBox(width:8),
                        Expanded(flex:3,child:TextField(
                          key:const Key('documents_search'),
                          onChanged:(value)=>setState(()=>_query=value),
                          decoration:const InputDecoration(
                            isDense:true,contentPadding:EdgeInsets.symmetric(horizontal:10,vertical:12),
                            prefixIcon:Icon(Icons.search,size:20),
                            prefixIconConstraints:BoxConstraints(minWidth:36,minHeight:36),
                            hintText:'Search student',
                          ),
                        )),
                      ]),
                      const SizedBox(height:8),
                      Row(children:[
                        Expanded(child:Tooltip(
                          message:widget.studentId.isEmpty?'Generate invoices for all active students, regardless of filters':'Generate invoice for this student',
                          child:FilledButton.icon(
                            key:const Key('documents_invoice_all'),
                            onPressed:!_invoicesAvailable||_busy||active.isEmpty?null:()=>_generateInvoices(active),
                            icon:const Icon(Icons.receipt_long_outlined,size:18),
                            label:Text(widget.studentId.isEmpty?'Invoice all':'Print invoice',maxLines:1,overflow:TextOverflow.ellipsis),
                            style:FilledButton.styleFrom(minimumSize:const Size(0,36),visualDensity:VisualDensity.compact,padding:const EdgeInsets.symmetric(horizontal:8),textStyle:const TextStyle(fontSize:12)),
                          ),
                        )),
                        const SizedBox(width:8),
                        Expanded(child:Tooltip(
                          message:'Generate ID cards for selected active students in the filtered list',
                          child:FilledButton.icon(
                            key:const Key('documents_id_cards'),
                            onPressed:widget.tenant!=null||_busy||!visible.any((s)=>s.active&&s.status!='draft')?null:()=>_generateIds(visible),
                            icon:const Icon(Icons.badge_outlined,size:18),
                            label:const Text('ID cards',maxLines:1,overflow:TextOverflow.ellipsis),
                            style:FilledButton.styleFrom(minimumSize:const Size(0,36),visualDensity:VisualDensity.compact,padding:const EdgeInsets.symmetric(horizontal:8),textStyle:const TextStyle(fontSize:12)),
                          ),
                        )),
                      ]),
                      if (admitted.length > active.length)
                        Align(alignment: Alignment.centerRight, child: TextButton(
                          onPressed: !_invoicesAvailable||_busy ? null : () => _generateInvoices(admitted),
                          child: Text(widget.studentId.isEmpty?'Invoice all including archived':'Invoice archived student'),
                        )),
                      SwitchListTile(
                        dense:true,visualDensity:VisualDensity.compact,
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Only folders with files'),
                        value: _withFilesOnly,
                        onChanged: (value) => setState(() => _withFilesOnly = value),
                      ),
                    ]),
                  ),
                  Expanded(child: visible.isEmpty
                      ? Center(child: Text(all.isEmpty ? 'No student records yet.' : 'No matching folders.'))
                      : ListView.builder(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
                          itemCount: visible.length,
                          itemBuilder: (context, index) => _folder(visible[index]),
                        )),
                ]);
              },
            ),
          ),
        ),
      ),
      if(widget.tenant!=null)for(var i=1;i<=_lastTab;i++)if(i==5&&widget.studentId.isEmpty&&SchoolTenantScope.financeEnabled&&(SchoolTenantScope.cashbookEnabled||SchoolTenantScope.feeAdjustmentsEnabled))FinanceDocumentGeneratorPage(role:widget.role,folders:_folders,initialGenerator:widget.initialGenerator,tenant:widget.tenant)else const Center(child:Text('This generator is not yet connected to the school database.')),
      if(widget.tenant==null)for(var i=1;i<=3;i++)SafeArea(child:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:1000),
        child:StudentAdminGeneratorPage(key:ValueKey('generator-$i'),role:widget.role,tab:i,folders:_folders,scoped:widget.studentId.isNotEmpty,
          initialGenerator:widget.initialGenerator,onRefresh:_refresh)))),
      if(widget.tenant==null&&widget.studentId.isEmpty)SafeArea(child:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:1000),
        child:StaffDocumentGeneratorPage(role:widget.role,initialGenerator:widget.initialGenerator)))),
      if(widget.tenant==null&&widget.studentId.isEmpty)SafeArea(child:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:1000),
        child:FinanceDocumentGeneratorPage(role:widget.role,folders:_folders,initialGenerator:widget.initialGenerator)))),
      if(widget.tenant==null&&widget.studentId.isEmpty)SafeArea(child:DocumentStudioPage(role:widget.role)),
      ]),
    );
  }
}

class _DocumentPreview extends StatefulWidget {
  const _DocumentPreview({required this.student, required this.file, required this.storage});
  final StudentDocumentFolder student;
  final Map<String, dynamic> file;
  final AdmissionStorage storage;

  @override
  State<_DocumentPreview> createState() => _DocumentPreviewState();
}

class _DocumentPreviewState extends State<_DocumentPreview> {
  late Future<Uint8List> _bytes = _download();
  bool _saving = false;

  Future<Uint8List> _download() =>
      widget.storage.downloadFile(widget.file['path'].toString());

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final saved = await widget.storage.saveDocumentToDevice(widget.file);
      if (mounted && saved) ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Document saved to your device.')));
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(schoolErrorMessage(error))));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final name = widget.file['name']?.toString() ?? 'Document';
    final type = widget.file['contentType']?.toString() ?? '';
    final pdf = type == 'application/pdf' || name.toLowerCase().endsWith('.pdf');
    final image = type.startsWith('image/') ||
        RegExp(r'\.(png|jpe?g|webp)$', caseSensitive: false).hasMatch(name);
    return Scaffold(
      appBar: AppBar(title: const Text('Document preview'),
        actions: [IconButton(tooltip: 'Save to device', onPressed: _saving ? null : _save,
          icon: const Icon(Icons.download_outlined))]),
      body: SafeArea(child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(name, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 17)),
              const SizedBox(height: 4),
              Text('${widget.student.name} • ${widget.student.registrationNo}'),
              if (widget.student.classLabel.isNotEmpty) Text(widget.student.classLabel),
            ]),
          ),
          const Divider(height: 1),
          Expanded(child: FutureBuilder<Uint8List>(
            future: _bytes,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError || !snapshot.hasData) {
                return Center(child: Padding(padding: const EdgeInsets.all(20),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Text(snapshot.hasError ? schoolErrorMessage(snapshot.error!) : 'No file data.'),
                    TextButton(onPressed: () => setState(() => _bytes = _download()),
                        child: const Text('Retry preview')),
                  ])));
              }
              final bytes = snapshot.data!;
              if (pdf) return PdfViewer.data(bytes, sourceName: 'student-document');
              if (image) return InteractiveViewer(
                minScale: 0.5, maxScale: 5,
                child: Center(child: Image.memory(bytes, fit: BoxFit.contain,
                  errorBuilder: (_, _, _) => const Text('This image could not be opened.'))),
              );
              return const Center(child: Text('Preview is unavailable for this file type. Use Save to device.'));
            },
          )),
        ],
      )),
    );
  }
}


class _InvoiceOptions {
  const _InvoiceOptions(this.transport, this.material, this.other);
  final bool transport, material;
  final Set<String> other;
}

class _InvoiceOptionsDialog extends StatefulWidget {
  const _InvoiceOptionsDialog({required this.categories, required this.count, required this.through,this.materialsAvailable=true});
  final bool materialsAvailable;
  final List<String> categories;
  final int count;
  final DateTime through;
  @override
  State<_InvoiceOptionsDialog> createState() => _InvoiceOptionsDialogState();
}

class _InvoiceOptionsDialogState extends State<_InvoiceOptionsDialog> {
  bool transport = true, material = false;
  final Set<String> selected = {};
  @override
  Widget build(BuildContext context) => DefaultTabController(
      animationDuration: schoolTabDuration,
    length: 2,
    child: AlertDialog(
      title: const Text('Generate fee invoice'),
      content: SizedBox(width: 460, child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Students: ' + widget.count.toString() + ' | Through ' +
              financeMonthLabel(financeMonth(widget.through))),
          const SizedBox(height: 10),
          TabBar(tabs: [
            const Tab(text: 'Monthly fees'),
            Tab(text: 'Other fees (' + selected.length.toString() + ')'),
          ]),
          const SizedBox(height: 6),
          SizedBox(
            height: (MediaQuery.sizeOf(context).height * .38).clamp(120.0, 300.0).toDouble(),
            child: TabBarView(physics: const SchoolTabPhysics(), children: [
              ListView(padding: EdgeInsets.zero, children: [
                const CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: true, onChanged: null,
                  title: Text('Tuition and all tuition arrears'),
                  subtitle: Text('Always included'),
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: transport,
                  title: const Text('Transport and all transport arrears'),
                  onChanged: (v) => setState(() => transport = v ?? false),
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: material,
                  title: const Text('Unpaid stationery, books and materials'),
                  subtitle:widget.materialsAvailable?null:const Text('Inventory accounting is not connected yet.'),
                  onChanged: widget.materialsAvailable?(v) => setState(() => material = v ?? false):null,
                ),
              ]),
              Column(children: [
                Row(children: [
                  const Expanded(child: Text('Other outstanding fees',
                    style: TextStyle(fontWeight: FontWeight.bold))),
                  TextButton(
                    onPressed: widget.categories.isEmpty ? null : () => setState(() {
                      if (selected.length == widget.categories.length) {
                        selected.clear();
                      } else {
                        selected.addAll(widget.categories);
                      }
                    }),
                    child: Text(widget.categories.isNotEmpty &&
                        selected.length == widget.categories.length ? 'Clear' : 'Select all'),
                  ),
                ]),
                Expanded(child: widget.categories.isEmpty
                  ? const Center(child: Text('No other fee categories available.'))
                  : ListView.builder(
                    padding: EdgeInsets.zero,
                    itemCount: widget.categories.length,
                    itemBuilder: (context, index) {
                      final category = widget.categories[index];
                      return CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        dense: true, title: Text(category),
                        value: selected.contains(category),
                        onChanged: (v) => setState(() {
                          if (v == true) { selected.add(category); }
                          else { selected.remove(category); }
                        }),
                      );
                    },
                  )),
              ]),
            ]),
          ),
          const Divider(height: 16),
          const Text('Includes existing unpaid charges only. No new bill or payment is recorded.',
            style: TextStyle(fontSize: 11)),
        ],
      )),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(context,
          _InvoiceOptions(transport, material, Set.of(selected))),
          child: const Text('Generate PDF')),
      ],
    ),
  );
}
