import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/school_errors.dart';
import '../data/school_tenant_scope.dart';
import '../data/school_leaving_certificate.dart';
import '../data/student_documents_repository.dart';
import 'school_print_wizard.dart';

class SchoolLeavingCertificatePage extends StatefulWidget {
  const SchoolLeavingCertificatePage({super.key, required this.student, required this.role,this.tenant});
  final SchoolTenantScope? tenant;
  final StudentDocumentFolder student;
  final String role;

  @override
  State<SchoolLeavingCertificatePage> createState() => _SchoolLeavingCertificatePageState();
}

class _SchoolLeavingCertificatePageState extends State<SchoolLeavingCertificatePage> {
  final _form = GlobalKey<FormState>();
  final _inputs = {for (final field in leavingFields) field.key: TextEditingController()};
  List<String> _warnings = [];
  Uint8List? _template;
  bool _loading = true, _busy = false, _confirmed = false;
  IssuedLeavingCertificate? _saved;
  List<IssuedLeavingCertificate> _history = [];
  static const _automatic = {'certificateNo','serialNo','name','admissionNo','issued','leaving','dues','library'};
  String? _error;
  static const _dates = {'issued', 'dob', 'admitted', 'leaving'};
  static const _duplicates = {'bodyRoll', 'bodySession'};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool newDeparture = false}) async {
    if (!canManageStudentDocuments(widget.role) || widget.student.status == 'draft') {
      setState(() { _loading = false; _error = 'Certificate access denied.'; });
      return;
    }
    setState(() { _loading = true; _error = null; _confirmed = false; });
    try {
      final repository = LeavingCertificateRepository(tenant:widget.tenant);
      if(widget.tenant==null){
        final data = await rootBundle.load(leavingTemplateAsset);
        if (!mounted) return;
        _template = Uint8List.fromList(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
      }
      final history = await repository.issuedFor(widget.student.id, role: widget.role);
      if (!mounted) return;
      _history = history;
      if (!newDeparture && history.isNotEmpty) {
        _showSaved(history.first);
        return;
      }
      final draft = await repository.load(widget.student, role: widget.role);
      if (!mounted) return;
      _saved = null;
      for (final entry in _inputs.entries) {
        entry.value.text = draft.values[entry.key] ?? '';
      }
      _warnings = draft.warnings;
    } catch (error) {
      if (mounted) _error = schoolErrorMessage(error);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  void dispose() {
    for (final controller in _inputs.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void _message(String message) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  void _showSaved(IssuedLeavingCertificate certificate) {
    setState(() {
      _saved = certificate;
      _confirmed = false;
      _warnings = [];
      for (final entry in _inputs.entries) {
        entry.value.text = certificate.values[entry.key] ?? '';
      }
    });
  }

  void _changed(String key, String value) {
    if (key == 'dob') _inputs['dobWords']!.text = leavingBirthWords(value.trim());
    if (_confirmed) setState(() => _confirmed = false);
  }

  Future<void> _pickDate(String key) async {
    final now = DateTime.now();
    final first = DateTime(1900), last = DateTime(now.year + 5, 12, 31);
    final saved = parseLeavingDate(_inputs[key]!.text.trim());
    final initial = saved == null || saved.isBefore(first) || saved.isAfter(last) ? now : saved;
    final selected = await showDatePicker(context: context,
      firstDate: first, lastDate: last, initialDate: initial);
    if (!mounted || selected == null) return;
    final value = leavingDate(selected);
    _inputs[key]!.text = value;
    _changed(key, value);
  }

  String? _validate(LeavingField field, String? input) {
    final value = (input ?? '').trim();
    if (field.key == 'certificateNo' || field.key == 'serialNo') return null;
    if (field.required && value.isEmpty) return 'Required';
    if (_dates.contains(field.key) && value.isNotEmpty && parseLeavingDate(value) == null) {
      return 'Use YYYY-MM-DD';
    }
    if (value.contains('\n') || value.contains('\r')) return 'Use one line';
    if (field.key == 'leaving') {
      final date = parseLeavingDate(value);
      final admitted = parseLeavingDate(_inputs['admitted']!.text.trim());
      final issued = parseLeavingDate(_inputs['issued']!.text.trim());
      if (date != null && issued != null && date.isAfter(issued)) return 'Must not be after issue date';
      if (date != null && admitted != null && date.isBefore(admitted)) {
        return 'Must not precede admission';
      }
    }
    return null;
  }

  Widget _field(LeavingField field) => TextFormField(
    controller: _inputs[field.key], enabled: !_busy,
    readOnly: _saved != null || _automatic.contains(field.key),
    maxLength: field.width < 150 ? 35 : 140,
    decoration: InputDecoration(labelText: field.label + (field.required ? ' *' : ''),
      border: const OutlineInputBorder(), counterText: '',
      hintText: field.key == 'certificateNo' || field.key == 'serialNo' ? 'Assigned automatically on issue' : _dates.contains(field.key) ? 'YYYY-MM-DD' : null,
      suffixIcon: _saved == null && !_automatic.contains(field.key) && _dates.contains(field.key) ? IconButton(
        tooltip: 'Select date', onPressed: _busy ? null : () => _pickDate(field.key),
        icon: const Icon(Icons.calendar_today_outlined)) : null),
    validator: (value) => _validate(field, value),
    onChanged: (value) => _changed(field.key, value),
  );

  Future<void> _preview() async {
    if (_busy || (_saved == null && !_confirmed) || (widget.tenant==null&&_template == null) ||
        !canManageStudentDocuments(widget.role)) return;
    if (_saved == null && !(_form.currentState?.validate() ?? false)) return;
    final values = {for (final entry in _inputs.entries) entry.key: entry.value.text.trim()};
    values['bodyRoll'] = values['roll']!;
    values['bodySession'] = values['session']!;
    setState(() => _busy = true);
    try {
      final tenant=widget.tenant;
      if(tenant!=null){
        // Refresh authorization even for reprints; the saved letterhead is
        // retained, but a revoked owner cannot print from a stale screen.
        final verified=await SchoolTenantScope.verifyOwner(schoolId:tenant.schoolId);
        if(verified.uid!=tenant.uid)throw StateError('School session changed.');
        if(!mounted)return;
      }
      final saved = _saved ?? await LeavingCertificateRepository(tenant:widget.tenant).issue(
        widget.student, values, role: widget.role);
      if (!mounted) return;
      if (_saved == null) {
        if (!_history.any((c) => c.sequence == saved.sequence)) {
          _history = [saved, ..._history];
        }
        _showSaved(saved);
        _message('Certificate saved. Reprints use its original number, serial and details.');
      }
      final pdf = widget.tenant==null?await LeavingCertificatePdf.build(saved.values,_template!):await LeavingCertificatePdf.buildRegistered(saved);
      if (!mounted) return;
      await Navigator.of(context).push<void>(MaterialPageRoute(
        builder: (_) => SchoolPrintWizard(bytes: pdf, name: 'School-Leaving-Certificate-' + saved.values['serialNo']!),
      ));
    } catch (error) { _message(schoolErrorMessage(error)); }
    finally { if (mounted) setState(() => _busy = false); }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('School Leaving Certificate')),
    body: _loading ? const Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
      CircularProgressIndicator(), SizedBox(height: 16),
      Text('Loading student, attendance, fees and released results…'),
    ])) : _error != null ? Center(child: Padding(padding: const EdgeInsets.all(20),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(_error!), const SizedBox(height: 12),
        OutlinedButton(onPressed: _load, child: const Text('Retry')),
      ]))) : Form(key: _form, child: LayoutBuilder(builder: (context, constraints) {
      final wide = constraints.maxWidth >= 740;
      final fields = leavingFields.where((f) => !_duplicates.contains(f.key)).toList();
      return ListView(padding: const EdgeInsets.all(16), children: [
        Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 1050),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(widget.student.name, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 6),
            Text(_saved == null
              ? 'Review the prefilled school data. Issuing reserves a unique certificate number and serial, and saves an immutable snapshot. Enrollment is not changed.'
              : 'Issued certificate. Reprints retain the original number, serial and student details.'),
            if (_history.isNotEmpty) ...[
              const SizedBox(height: 12),
              DropdownButtonFormField<int>(
                initialValue: _saved?.sequence,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Issued certificate history', border: OutlineInputBorder()),
                items: [for (final c in _history) DropdownMenuItem(
                  value: c.sequence, child: Text(c.values['certificateNo']! + ' · Left ' + c.values['leaving']!))],
                onChanged: _busy ? null : (sequence) {
                  if (sequence != null) _showSaved(_history.firstWhere((c) => c.sequence == sequence));
                },
              ),
              if (_saved != null) Align(alignment: Alignment.centerLeft, child: TextButton.icon(
                onPressed: _busy ? null : () => _load(newDeparture: true),
                icon: const Icon(Icons.add), label: const Text('New departure certificate'))),
            ],
            const SizedBox(height: 12),
            if(widget.tenant!=null)const Text('Certificate uses the registered school name and contact details, without the original Suffah logo or letterhead.'),
            if (_template != null) Center(child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520, maxHeight: 240),
              child: Image.memory(_template!, fit: BoxFit.contain,
                errorBuilder: (_, _, _) => const Text('Invalid template. Choose the original image.')),
            )),
            if (_warnings.isNotEmpty) Card(child: Padding(padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Some school data needs manual verification', style: TextStyle(fontWeight: FontWeight.bold)),
                for (final warning in _warnings) Text('• ' + warning),
              ]))),
            const SizedBox(height: 16),
            for (var i = 0; i < fields.length; i += wide ? 2 : 1)
              Padding(padding: const EdgeInsets.only(bottom: 12), child: wide
                ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(child: _field(fields[i])), const SizedBox(width: 12),
                    Expanded(child: i + 1 < fields.length ? _field(fields[i + 1]) : const SizedBox()),
                  ])
                : _field(fields[i])),
            const Text('Attendance and latest released paper cover the current calendar year. Fee balances are not a formal clearance. Confirm library clearance, conduct, promotion and all other details before printing. Signatures remain blank.'),
            if (_saved == null) CheckboxListTile(contentPadding: EdgeInsets.zero, value: _confirmed,
              onChanged: _busy ? null : (value) => setState(() => _confirmed = value ?? false),
              title: const Text('I have checked the certificate against the official school records.')),
            FilledButton.icon(
              onPressed: _busy || (_saved == null && !_confirmed) || (widget.tenant==null&&_template == null) ? null : _preview,
              icon: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.picture_as_pdf_outlined),
              label: Text(_saved == null ? 'Issue certificate & preview' : 'Reprint saved certificate')),
            const SizedBox(height: 16),
          ]))),
      ]);
    })),
  );
}
