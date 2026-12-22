import 'dart:typed_data';
import 'dart:math' as math;
import 'package:firebase_auth/firebase_auth.dart';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'school_admin_client.dart';
import 'school_tenant_scope.dart';
import 'school_print_identity.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'search_report_repository.dart';
import 'student_documents_repository.dart';
import 'student_invoice_repository.dart';
import 'student_promotion_repository.dart';

const leavingTemplateAsset = 'assets/certificates/school_leaving_certificate.png';

class LeavingField {
  const LeavingField(this.key, this.label, this.x, this.y, this.width,
      {this.required = false});
  final String key, label;
  final double x, y, width;
  final bool required;
}

// Reference image coordinates, scaled to landscape A4.
const leavingFields = [
  LeavingField('certificateNo', 'Certificate number', 188, 333, 132, required: true),
  LeavingField('session', 'Academic session', 208, 349, 124),
  LeavingField('admissionNo', 'Admission number', 674, 333, 125, required: true),
  LeavingField('class', 'Class', 624, 349, 124),
  LeavingField('issued', 'Date of issue', 1095, 333, 124, required: true),
  LeavingField('roll', 'Roll number', 1065, 349, 123),
  // Upper-right header, aligned with the school name, clear of the centered title.
  LeavingField('serialNo', 'Serial number', 990, 192, 352),
  LeavingField('name', 'Student name', 220, 436, 1087, required: true),
  LeavingField('parent', 'Son / daughter of', 237, 458, 1070),
  LeavingField('gender', 'Gender', 185, 479, 535),
  LeavingField('id', 'B-Form / CNIC number', 830, 479, 477),
  LeavingField('dob', 'Date of birth (figures)', 268, 501, 452),
  LeavingField('dobWords', 'Date of birth (in words)', 782, 501, 525),
  LeavingField('birthplace', 'Place of birth', 215, 522, 505),
  LeavingField('nationality', 'Nationality', 793, 522, 514),
  LeavingField('religion', 'Religion', 190, 544, 530),
  LeavingField('admitted', 'Date of admission', 829, 544, 478),
  LeavingField('firstClass', 'Class admitted', 223, 565, 497),
  LeavingField('lastClass', 'Last class studied', 827, 565, 480),
  LeavingField('section', 'Section', 186, 587, 335),
  LeavingField('bodyRoll', 'Roll number (body)', 576, 587, 334),
  LeavingField('bodySession', 'Academic session (body)', 1014, 587, 293),
  LeavingField('leaving', 'Date of leaving', 225, 608, 495, required: true),
  LeavingField('lastResult', 'Last exam / result', 831, 608, 476),
  LeavingField('promoted', 'Promoted to class', 240, 630, 480),
  LeavingField('conduct', 'Conduct & character', 842, 630, 465),
  LeavingField('attendance', 'Attendance', 207, 651, 513),
  LeavingField('reason', 'Reason for leaving', 833, 651, 474, required: true),
  LeavingField('dues', 'Fee / dues clearance', 252, 673, 468),
  LeavingField('library', 'Library clearance', 826, 673, 481),
  LeavingField('remarks', 'Remarks / academic performance', 320, 694, 987),
];

String leavingDate(DateTime date) => date.toIso8601String().substring(0, 10);
DateTime? parseLeavingDate(String value) {
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) return null;
  final d = DateTime.tryParse(value);
  return d != null && leavingDate(d) == value ? d : null;
}

String _numberWords(int n) {
  const small = ['zero','one','two','three','four','five','six','seven','eight','nine',
    'ten','eleven','twelve','thirteen','fourteen','fifteen','sixteen','seventeen','eighteen','nineteen'];
  const tens = ['', '', 'twenty','thirty','forty','fifty','sixty','seventy','eighty','ninety'];
  if (n < 20) return small[n];
  if (n < 100) return tens[n ~/ 10] + (n % 10 == 0 ? '' : '-' + small[n % 10]);
  final unit = n < 1000 ? 100 : 1000;
  return _numberWords(n ~/ unit) + (unit == 100 ? ' hundred' : ' thousand') +
      (n % unit == 0 ? '' : ' ' + _numberWords(n % unit));
}

String leavingBirthWords(String date) {
  final d = parseLeavingDate(date);
  if (d == null || d.year < 1) return '';
  const days = ['', 'First','Second','Third','Fourth','Fifth','Sixth','Seventh','Eighth',
    'Ninth','Tenth','Eleventh','Twelfth','Thirteenth','Fourteenth','Fifteenth',
    'Sixteenth','Seventeenth','Eighteenth','Nineteenth','Twentieth','Twenty-first',
    'Twenty-second','Twenty-third','Twenty-fourth','Twenty-fifth','Twenty-sixth',
    'Twenty-seventh','Twenty-eighth','Twenty-ninth','Thirtieth','Thirty-first'];
  const months = ['January','February','March','April','May','June','July','August',
    'September','October','November','December'];
  return days[d.day] + ' ' + months[d.month - 1] + ' ' + _numberWords(d.year);
}

typedef LeavingDraft = ({Map<String, String> values, List<String> warnings});

// A global counter never resets by year. The serial is stable across
// reprints, and the certificate number includes the recorded issue year.
String leavingSerial(int sequence) => 'SHS-SLC-' + sequence.toString().padLeft(6, '0');
String leavingCertificateNumber(int sequence, String issued) =>
    'SLC-' + issued.substring(0, 4) + '-' + sequence.toString().padLeft(6, '0');

class IssuedLeavingCertificate {
  const IssuedLeavingCertificate(this.sequence, this.values,{this.branding});
  final RegisteredPrintIdentity? branding;
  final int sequence;
  final Map<String, String> values;
  factory IssuedLeavingCertificate.fromData(Map<String, dynamic> data) {
    final sequence = data['sequence'];
    final raw = data['values'];
    if (sequence is! int || sequence < 1 || raw is! Map ||
        raw.values.any((v) => v is! String)) {
      throw StateError('Invalid saved certificate. Contact the administrator.');
    }
    final values = Map<String,String>.from(raw);
    final issued = values['issued'] ?? '';
    if (parseLeavingDate(issued) == null) throw StateError('Invalid saved issue date.');
    final branding=data['branding'];
    if(branding is Map){
      final identity=RegisteredPrintIdentity.fromData(Map<String,dynamic>.from(branding));
      final num=sequence.toString().padLeft(6,'0');
      if(values['certificateNo']!=leavingCertificateNumber(sequence,issued)||values['serialNo']!='MVS-SLC-'+num)throw StateError('Invalid school certificate sequence.');
      return IssuedLeavingCertificate(sequence,Map.unmodifiable(values),branding:identity);
    }
    values['certificateNo'] = leavingCertificateNumber(sequence, issued);
    values['serialNo'] = leavingSerial(sequence);
    return IssuedLeavingCertificate(sequence, Map.unmodifiable(values));
  }
}

class LeavingCertificateRepository {
  LeavingCertificateRepository({FirebaseFirestore? db,this.tenant}) : _db = db ?? FirebaseFirestore.instance;
  final SchoolTenantScope? tenant;
  CollectionReference<Map<String,dynamic>> _collection(String name)=>tenant?.collection(name)??_db.collection(name);
  Future<Map<String,dynamic>> _tenantRequest(String action,Map<String,dynamic> values){
    final t=tenant;
    if(t==null||!SchoolTenantScope.certificateEnabled||!SchoolTenantScope.studentExitEnabled||t.uid!=FirebaseAuth.instance.currentUser?.uid)throw StateError('School certificate access unavailable.');
    return SchoolAdminClient().request(action,values,t.schoolId);
  }
  IssuedLeavingCertificate _tenantRecord(Map<String,dynamic> data){
    final saved=IssuedLeavingCertificate.fromData(data);
    if(saved.branding==null)throw StateError('Registered school certificate identity missing.');
    return saved;
  }
  final FirebaseFirestore _db;
  static const _server = GetOptions(source: Source.server);

  static const _records = 'school_leaving_certificates';
  static const _control = 'school_leaving_certificate_control';

  Future<List<IssuedLeavingCertificate>> issuedFor(String studentId, {required String role}) async {
    if (!canManageStudentDocuments(role)) throw StateError('Certificate access denied.');
    if(tenant!=null){
      final result=await _tenantRequest('leavingCertificateHistory',{'id':studentId});
      return (result['rows'] as List).map((v)=>_tenantRecord(Map<String,dynamic>.from(v as Map))).toList();
    }
    final query = await _db.collection(_records).where('studentId', isEqualTo: studentId)
        .limit(101).get(_server).timeout(const Duration(seconds: 20));
    if (query.metadata.isFromCache || query.metadata.hasPendingWrites || query.docs.length > 100) {
      throw StateError('Cannot verify certificate history. Contact the administrator.');
    }
    return query.docs.map((d) => IssuedLeavingCertificate.fromData(d.data())).toList()
      ..sort((a,b) => b.sequence.compareTo(a.sequence));
  }

  Future<Map<String,dynamic>> _verifiedClearance(String id)async{
    final result=tenant==null?await SchoolAdminClient().request('studentExitGet',{'id':id}):await _tenantRequest('studentExitGet',{'id':id});
    final raw=result['case'],balances=result['balances'];
    if(raw is! Map||balances is! Map||raw['state']!='approved'||
      raw['approvedStatusChangeId']!=result['lastChangeId']||raw['target']!=result['currentStatus']){
      throw StateError('Complete the approved Student exit clearance before issuing a new leaving certificate.');
    }
    if(['feeMinor','materialMinor','advanceMinor'].any((k)=>balances[k]!=0)){
      throw StateError('The student no longer has financial clearance. Reconcile the outstanding balances before issuing a certificate.');
    }
    final library=result['library'];
    if(library is! Map||library['outstandingCount']!=0){
      throw StateError('Verify library clearance and resolve any outstanding books before issuing a certificate.');
    }
    return Map<String,dynamic>.from(raw);
  }

  Future<IssuedLeavingCertificate> issue(StudentDocumentFolder student,
      Map<String,String> input, {required String role}) async {
    if (!canManageStudentDocuments(role)) throw StateError('Certificate access denied.');
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) throw StateError('Sign in again.');
    final values = <String,String>{
      for (final f in leavingFields)
        if (f.key != 'certificateNo' && f.key != 'serialNo')
          f.key: (input[f.key] ?? '').trim(),
    };
    final date = values['leaving']!, issued = values['issued']!;
    if (parseLeavingDate(date) == null || parseLeavingDate(issued) == null ||
        values['reason']!.isEmpty || date.compareTo(issued) > 0) {
      throw StateError('Enter a verified leaving date, issue date and reason.');
    }
    if(tenant!=null){
      final result=await _tenantRequest('leavingCertificateIssue',{'id':student.id,'values':values});
      return _tenantRecord(Map<String,dynamic>.from(result['record'] as Map));
    }
    final recordId = student.id + '_' + date;
    final record = _db.collection(_records).doc(recordId);
    final counter = _db.collection(_control).doc('sequence');
    final profile = _db.collection('students').doc(student.id);
    final prior=await record.get(_server).timeout(const Duration(seconds:20));
    if(prior.exists)return IssuedLeavingCertificate.fromData(prior.data()!);
    final clearance=await _verifiedClearance(student.id);
    if(date!=clearance['effectiveDate']||values['dues']!='Cleared'||values['library']!='Cleared')throw StateError('Use the approved exit date and clearance values. Reload the certificate.');
    // A competing issuance can make a proposed counter stale before the
    // emulator/Firestore checks its rules. SDK retries ABORTED, but a stale
    // counter can also surface as permission-denied. Retry that only when
    // a fresh server read proves the sequence actually advanced.
    for (var attempt = 0; attempt < 4; attempt++) {
      int? observedSequence;
      try {
        return await _db.runTransaction<IssuedLeavingCertificate>((tx) async {
      final existing = await tx.get(record);
      // The exact same departure always reprints the immutable original.
      if (existing.exists) return IssuedLeavingCertificate.fromData(existing.data()!);
      final current = (await tx.get(profile)).data();
      final control = await tx.get(counter);
      if (current == null || current['status'] == 'draft' ||
          current['fullName'] != values['name'] || current['admissionNo'] != values['admissionNo']) {
        throw StateError('Student identity changed or is incomplete. Reload the certificate.');
      }
      final previous = control.exists ? control.data()!['lastSequence'] : 0;
      if (previous is! int || previous < 0 || previous >= 999999999) {
        throw StateError('Certificate sequence is invalid. Contact the administrator.');
      }
      observedSequence = previous;
      final next = previous + 1;
      final data = <String,dynamic>{
        'studentId': student.id, 'leavingDate': date, 'sequence': next,
        'values': values, 'issuedBy': uid, 'issuedAt': FieldValue.serverTimestamp(),
      };
      tx.set(counter, {'lastSequence': next, 'lastId': recordId,
        'updatedAt': FieldValue.serverTimestamp()});
      tx.set(record, data);
      return IssuedLeavingCertificate.fromData(data);
    });
      } on FirebaseException catch (error) {
        if (error.code != 'permission-denied' || observedSequence == null ||
            attempt == 3 || FirebaseAuth.instance.currentUser?.uid != uid) {
          rethrow;
        }
        final latest = await counter.get(_server).timeout(const Duration(seconds: 15));
        final sequence = latest.data()?['lastSequence'];
        if (latest.metadata.isFromCache || latest.metadata.hasPendingWrites ||
            sequence is! int || sequence <= observedSequence!) {
          rethrow;
        }
        // Re-run all reads including the immutable issuance record; a
        // competing issue of the same departure returns the saved snapshot.
      }
    }
    throw StateError('Certificate issuance could not be completed. Retry online.');
  }


  Future<LeavingDraft> load(StudentDocumentFolder folder, {required String role}) async {
    if (!canManageStudentDocuments(role)) throw StateError('Certificate access denied.');
    final snapshot = await _collection('students').doc(folder.id).get(_server)
        .timeout(const Duration(seconds: 20));
    final data = snapshot.data();
    if (data == null || data['status'] == 'draft' ||
        snapshot.metadata.isFromCache || snapshot.metadata.hasPendingWrites) {
      throw StateError('A verified saved student record is required.');
    }
    final clearance=await _verifiedClearance(folder.id);
    final warnings = <String>[];
    final details = StudentPromotionRepository.map(data['details']);
    final student = StudentPromotionRepository.map(details['student']);
    final academic = StudentPromotionRepository.map(details['academic']);
    final guardian = StudentPromotionRepository.map(details['guardian']);
    String s(Object? value) => (value ?? '').toString().trim();
    final classId = s(data['classId']);
    final now = DateTime.now().toUtc().add(const Duration(hours: 5));
    final values = <String,String>{
      'name': s(data['fullName']), 'admissionNo': s(data['admissionNo']),
      'roll': s(data['rollNo']), 'bodyRoll': s(data['rollNo']),
      'session': s(academic['academicYear']), 'bodySession': s(academic['academicYear']),
      'issued': leavingDate(now), 'leaving':s(clearance['effectiveDate']), 'dues':'Cleared','library':'Cleared', 'dob': s(student['dateOfBirth']),
      'gender': s(student['gender']) == 'Not specified' ? '' : s(student['gender']),
      'nationality': s(student['nationality']), 'birthplace': s(student['placeOfBirth']),
      'religion': s(student['religion']), 'admitted': s(academic['admissionDate']),
      if (['B-Form', 'National ID'].contains(student['idType'])) 'id': s(student['idNumber']),
      if (['Father','Mother'].contains(guardian['relationship'])) 'parent': s(data['guardianName']),
    };
    values['dobWords'] = leavingBirthWords(values['dob']!);
    // Independent optional reads. Failure leaves a field editable, not fabricated.
    await Future.wait<void>([
      () async {
        if (classId.isEmpty) return;
        try {
          final c = (await _collection('classes').doc(classId).get(_server)
              .timeout(const Duration(seconds: 12))).data();
          if (c != null) {
            values['class'] = s(c['name']); values['lastClass'] = s(c['name']);
            values['section'] = s(c['section']);
          }
        } catch (_) { warnings.add('Class lookup unavailable. Enter verified class and section.'); }
      }(),
      () async {
        try {
          final history = await StudentPromotionRepository(db: _db,tenant:tenant).history(folder.id)
              .timeout(const Duration(seconds: 15));
          if (history.isNotEmpty) values['firstClass'] = s(history.last['fromClassName']);
        } catch (_) { warnings.add('Enrollment history unavailable. Check class admitted.'); }
      }(),
      if(tenant==null) () async {
        try {
          final invoice = StudentInvoiceRepository(firestore: _db);
          final bills = (await invoice.loadBills({folder.id})
              .timeout(const Duration(seconds: 20)))[folder.id] ?? [];
          final materials = (await invoice.loadMaterialDues({folder.id})
              .timeout(const Duration(seconds: 20)))[folder.id] ?? 0;
          final due = bills.fold<int>(0, (n, b) => n + (b.remainingMinor > 0 ? b.remainingMinor : 0)) + materials;
          if(due>0)warnings.add('Financial balance changed after approval. Issuance will recheck the balances.');
        } catch (_) { warnings.add('Fee balances unavailable. Verify dues manually.'); }
      }(),
      if(tenant==null) () async {
        try {
          final report = await SearchReportRepository(firestore: _db)
              .attendance(SearchReportPeriod(now.year, 0), folder.id, folder.name, owner: role == 'owner')
              .timeout(const Duration(seconds: 20));
          final rate = report.metrics['Attendance'];
          if (rate != null && rate != '—') values['attendance'] = now.year.toString() + ': $rate (recorded days)';
        } catch (_) { warnings.add('Attendance unavailable. Check the attendance report.'); }
      }(),
      if(tenant==null) () async {
        try {
          final report = await SearchReportRepository(firestore: _db)
              .studentResults(SearchReportPeriod(now.year, 0), folder.id, folder.name, owner: role == 'owner')
              .timeout(const Duration(seconds: 25));
          if (report.rows.isNotEmpty) {
            final row = report.rows.last;
            values['lastResult'] = row[1] + ' / ' + row[3] + ': ' + row[4] + '/' + row[5] + ' (' + row[0] + ')';
          }
        } catch (_) { warnings.add('Released exam records unavailable. Check results manually.'); }
      }(),
    ]);
    if(tenant!=null)warnings.add('Attendance and latest released result require manual verification until their school-specific modules are connected.');
    return (values: values, warnings: warnings);
  }
}

// Use formal wording that certifies enrollment without claiming a passing
// result, good conduct, or financial clearance that was not verified.
String leavingCertificationStatement(Map<String,String> values) {
  final name = (values['name'] ?? '').trim();
  final subject = name.isEmpty ? 'the student named below' : name;
  return 'This is to certify that ' + subject +
      ' was enrolled at The Suffah High School, Sakhra, Swat.';
}

const leavingCertificationDetail =
    'The following particulars are certified in accordance with the official school records.';

class LeavingCertificatePdf {
  static Future<Uint8List> buildRegistered(IssuedLeavingCertificate saved)async{
    final branding=saved.branding;
    if(branding==null)throw StateError('Registered school identity missing.');
    final font=await rootBundle.load('assets/fonts/NotoSans-Regular.ttf');
    final bold=await rootBundle.load('assets/fonts/NotoSans-Bold.ttf');
    final arabic=await rootBundle.load('assets/fonts/NotoSansArabic-Regular.ttf');
    final doc=pw.Document(title:'School Leaving Certificate',author:branding.name,theme:pw.ThemeData.withFont(base:pw.Font.ttf(font),bold:pw.Font.ttf(bold),fontFallback:[pw.Font.ttf(arabic)]));
    final values=saved.values;
    final fields=leavingFields.where((f)=>!['bodyRoll','bodySession'].contains(f.key)).toList();
    const navy=PdfColor.fromInt(0xff102b50);
    pw.Widget cell(LeavingField f)=>pw.Expanded(child:pw.Container(height:21,padding:const pw.EdgeInsets.symmetric(horizontal:4,vertical:2),child:pw.Row(children:[
      pw.Text(f.label+': ',style:pw.TextStyle(fontSize:8,fontWeight:pw.FontWeight.bold)),
      pw.Expanded(child:pw.Container(alignment:pw.Alignment.centerLeft,decoration:const pw.BoxDecoration(border:pw.Border(bottom:pw.BorderSide(color:PdfColors.grey500,width:.4))),child:(values[f.key]??'').trim().isEmpty?pw.SizedBox(width:1,height:9):pw.FittedBox(fit:pw.BoxFit.scaleDown,alignment:pw.Alignment.centerLeft,child:pw.Text(values[f.key]!,style:const pw.TextStyle(fontSize:9)))))
    ])));
    doc.addPage(pw.Page(pageFormat:PdfPageFormat.a4.landscape,margin:const pw.EdgeInsets.all(24),build:(_)=>pw.Container(
      padding:const pw.EdgeInsets.all(16),decoration:pw.BoxDecoration(border:pw.Border.all(color:navy,width:1.6)),child:pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.stretch,children:[
      pw.Center(child:pw.Text(branding.name,style:pw.TextStyle(fontSize:20,fontWeight:pw.FontWeight.bold,color:navy))),
      pw.Center(child:pw.Text([branding.address,branding.phones,branding.email].where((s)=>s.isNotEmpty).join(' | '),style:const pw.TextStyle(fontSize:9))),
      pw.Divider(color:navy),pw.Center(child:pw.Text('SCHOOL LEAVING CERTIFICATE',style:pw.TextStyle(fontSize:17,fontWeight:pw.FontWeight.bold,color:navy))),
      pw.SizedBox(height:8),pw.Text('This is to certify that '+(values['name']??'')+' was enrolled at '+branding.name+'.',style:const pw.TextStyle(fontSize:11)),
      pw.Text(leavingCertificationDetail,style:const pw.TextStyle(fontSize:9)),pw.SizedBox(height:9),
      for(var i=0;i<fields.length;i+=2)pw.Row(children:[for(final f in fields.skip(i).take(2))cell(f),if(i+1==fields.length)pw.Expanded(child:pw.SizedBox())]),
      pw.Spacer(),pw.Row(mainAxisAlignment:pw.MainAxisAlignment.spaceBetween,children:[pw.Text('Class teacher: __________________'),pw.Text('Principal: __________________'),pw.Text('School stamp: __________________')])
    ]))));
    return doc.save();
  }
  static Future<Uint8List> build(Map<String,String> values, Uint8List background) async {
    final font = await rootBundle.load('assets/fonts/NotoSans-Regular.ttf');
    final arabic = await rootBundle.load('assets/fonts/NotoSansArabic-Regular.ttf');
    return compute(_renderLeaving, (
      values: Map<String,String>.of(values), background: background,
      font: Uint8List.fromList(font.buffer.asUint8List(font.offsetInBytes, font.lengthInBytes)),
      arabic: Uint8List.fromList(arabic.buffer.asUint8List(arabic.offsetInBytes, arabic.lengthInBytes)),
    ));
  }
}

typedef _LeavingJob = ({Map<String,String> values, Uint8List background, Uint8List font, Uint8List arabic});
Future<Uint8List> _renderLeaving(_LeavingJob job) async {
  final decoded = img.decodeImage(job.background);
  if (decoded == null || decoded.width < 700 || decoded.height < 500 ||
      (decoded.width / decoded.height - 1448 / 1024).abs() > .015) {
    throw StateError('Choose the original landscape School Leaving Certificate template.');
  }
  // Use the original PNG directly to avoid re-encoding the high-resolution asset.
  final background = pw.MemoryImage(job.background);
  final doc = pw.Document(theme: pw.ThemeData.withFont(
    base: pw.Font.ttf(ByteData.sublistView(job.font)),
    fontFallback: [pw.Font.ttf(ByteData.sublistView(job.arabic))],
  ));
  final page = PdfPageFormat.a4.landscape;
  final sx = page.width / 1448, sy = page.height / 1024;
  doc.addPage(pw.Page(pageFormat: page, margin: pw.EdgeInsets.zero,
    build: (_) => pw.Stack(children: [
      pw.Image(background, width: page.width, height: page.height, fit: pw.BoxFit.fill),
      // Repeated low-opacity student-name watermark, behind the field overlays.
      // Keep the header, signatures and border readable.
      if ((job.values['name'] ?? '').trim().isNotEmpty)
        for (var row = 0; row < 5; row++)
          for (var col = 0; col < 3; col++)
            pw.Positioned(
              left: (105 + col * 410 + (row.isOdd ? 22 : 0)) * sx,
              top: (413 + row * 64) * sy,
              child: pw.SizedBox(width: 350 * sx, height: 65 * sy,
                child: pw.Center(child: pw.Transform.rotate(
                  angle: -math.pi / 12,
                  child: pw.Opacity(opacity: .085, child: pw.SizedBox(width: 320 * sx, height: 24,
                    child: pw.FittedBox(fit: pw.BoxFit.scaleDown,
                      child: pw.Text(job.values['name']!.trim(),
                        style: const pw.TextStyle(fontSize: 20, color: PdfColor.fromInt(0xff174078)))))),
                ))),
            ),
      // The supplied artwork has an unused band between the registration
      // metadata and the first student detail. Keep the text inside that band.
      for (final (index, line) in [
        leavingCertificationStatement(job.values),
        leavingCertificationDetail,
      ].indexed)
        pw.Positioned(
          left: 140 * sx,
          top: (365 + index * 23) * sy,
          child: pw.SizedBox(width: 1167 * sx, height: 21 * sy,
            child: pw.Align(alignment: pw.Alignment.centerLeft,
              child: pw.FittedBox(fit: pw.BoxFit.scaleDown,
                alignment: pw.Alignment.centerLeft,
                child: pw.Text(line, maxLines: 1,
                  style: pw.TextStyle(fontSize: index == 0 ? 11 : 9,
                    color: const PdfColor.fromInt(0xff102b50)))))),
        ),
      for (final field in leavingFields)
        if ((job.values[field.key] ?? '').trim().isNotEmpty)
          pw.Positioned(
            left: (field.x + 3) * sx,
            top: (field.y - 17) * sy,
            child: pw.SizedBox(
              width: (field.width - 6) * sx,
              height: 15 * sy,
              child: pw.Align(
                alignment: field.key == 'serialNo' ? pw.Alignment.centerRight : pw.Alignment.centerLeft,
                child: pw.FittedBox(
                  fit: pw.BoxFit.scaleDown,
                  alignment: field.key == 'serialNo' ? pw.Alignment.centerRight : pw.Alignment.centerLeft,
                  child: pw.Text(
                    field.key == 'serialNo' ? 'Serial No.: ' + job.values[field.key]!.trim() : job.values[field.key]!.trim(),
                    maxLines: 1,
                    style: pw.TextStyle(
                      fontSize: field.key == 'serialNo' ? 10 : 8,
                      color: const PdfColor.fromInt(0xff102b50),
                    ),
                  ),
                ),
              ),
            ),
          ),
    ])));
  return doc.save();
}
