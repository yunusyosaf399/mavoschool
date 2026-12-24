import 'dart:typed_data';
import 'school_print_assets.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'finance_models.dart';
import 'student_documents_repository.dart';
import 'student_invoice_repository.dart';
import 'school_print_identity.dart';
import 'student_id_cards.dart';

const _school = 'Suffah High School';
const _navy = PdfColor.fromInt(0xff193354);
const _muted = PdfColor.fromInt(0xff536478);
const _pale = PdfColor.fromInt(0xffeef3f8);
const _rule = PdfColor.fromInt(0xffc8d3df);

// Named, owned byte arrays are safe to transfer to the PDF worker isolate.
typedef _PrintFonts = ({Uint8List regular, Uint8List bold, Uint8List arabic});

class StudentPrintDocuments {
  // Local, licensed Unicode fonts: no network request is needed to print.
  static Future<Uint8List> _assetBytes(String path) async {
    final data = await SchoolPrintAssets.load(path);
    if (data.lengthInBytes == 0) {
      throw StateError('Empty print asset: $path');
    }
    // Copy only the asset's visible byte range, not its backing buffer.
    return Uint8List.fromList(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
    );
  }

  static Future<Uint8List> _fontBytes(String path) async {
    final bytes = await _assetBytes(path);
    if (bytes.length < 12 ||
        ByteData.sublistView(bytes).getUint32(0) != 0x00010000) {
      throw StateError('Invalid TrueType print font: $path');
    }
    return bytes;
  }

  static Future<_PrintFonts> _fontData() async {
    final fonts=await Future.wait([
      _fontBytes('assets/fonts/NotoSans-Regular.ttf'),
      _fontBytes('assets/fonts/NotoSans-Bold.ttf'),
      _fontBytes('assets/fonts/NotoSansArabic-Regular.ttf'),
    ]);
    final regular=fonts[0],bold=fonts[1],arabic=fonts[2];
    return (regular: regular, bold: bold, arabic: arabic);
  }

  static Future<pw.Document> _newDocument() async =>
      _documentWithFonts(await _fontData());

  static pw.Document _documentWithFonts(_PrintFonts data) {
    final regular = pw.Font.ttf(ByteData.sublistView(data.regular));
    final bold = pw.Font.ttf(ByteData.sublistView(data.bold));
    final arabic = pw.Font.ttf(ByteData.sublistView(data.arabic));
    return pw.Document(theme: pw.ThemeData.withFont(
      base: regular, bold: bold, italic: regular, boldItalic: bold,
      fontFallback: [arabic],
    ));
  }

  static Future<pw.MemoryImage> _logo() async {
    return pw.MemoryImage(await _assetBytes('assets/icon/app_icon.png'));
  }
  static String _date(DateTime d) => d.toIso8601String().substring(0, 10);
  static String _money(int n) => financeMoney(n).replaceFirst('Rs ', '');
  static pw.Widget _text(String s, {double size = 9, bool bold = false,
      PdfColor color = _navy, int? maxLines}) => pw.Text(s, maxLines: maxLines,
        style: pw.TextStyle(fontSize: size, color: color,
          fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal));
  // Compact print typography is deliberately independent of ID/certificate sizing.
  static pw.Widget _small(String value, {bool bold = false,
      PdfColor color = _navy, double size = 7.5}) =>
      _text(value, bold: bold, color: color, size: size, maxLines: 1);

  static String _sum(int n) => _money(n);

  static pw.Widget _compactTable({
    required List<String> headings,
    required List<List<String>> rows,
    required List<String> subtotal,
    required Map<int, pw.TableColumnWidth> widths,
  }) {
    pw.TableRow row(List<String> cells, {bool header = false,
        bool total = false, int index = 0}) => pw.TableRow(
      decoration: pw.BoxDecoration(color: header ? _navy :
          total || index.isEven ? _pale : PdfColors.white),
      children: [
        for (var c = 0; c < cells.length; c++)
          pw.Container(
            height: header ? (cells.any((value) => value.contains('\n')) ? 23 : 12.5) : 11.5,
            alignment: header && cells.length == 5 ? pw.Alignment.center
                : c == 0 ? pw.Alignment.centerLeft : pw.Alignment.centerRight,
            padding: const pw.EdgeInsets.symmetric(horizontal: 2),
            child: pw.FittedBox(fit: pw.BoxFit.scaleDown,
              child: header && cells[c].contains('\n')
                ? pw.Column(mainAxisSize: pw.MainAxisSize.min,
                    crossAxisAlignment: pw.CrossAxisAlignment.center,
                    children: [
                      for (final line in cells[c].split('\n'))
                        _small(line.trim(), size: 7, bold: true, color: PdfColors.white),
                    ])
                : _small(cells[c],
                    size: header ? 7 : 7.5,
                    bold: header || total || (cells.length == 5 && (c == 2 || c == 4)),
                    color: header ? PdfColors.white : _navy))),
      ]);
    return pw.Table(columnWidths: widths,
      border: pw.TableBorder.all(color: _rule, width: .35),
      children: [
        row(headings, header: true),
        for (var i = 0; i < rows.length; i++) row(rows[i], index: i),
        row(subtotal, total: true),
      ]);
  }

  static String _shortMonth(String month) {
    const names = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final index = int.parse(month.substring(5, 7)) - 1;
    return names[index];
  }

  static pw.Widget _monthlyTable(InvoicePrintPart part) {
    final months = part.months;
    return _compactTable(
      headings: ['Month', 'Tuition\npaid', 'Tuition\ndue', 'Transport\npaid', 'Transport\ndue'],
      widths: const {
        0: pw.FlexColumnWidth(.95), 1: pw.FlexColumnWidth(1),
        2: pw.FlexColumnWidth(1), 3: pw.FlexColumnWidth(1),
        4: pw.FlexColumnWidth(1),
      },
      rows: [
        for (final m in months) [
          _shortMonth(m.month),
          m.hasTuition ? _sum(m.tuitionPaid) : '-',
          m.hasTuition ? _sum(m.tuitionDue) : '-',
          m.hasTransport ? _sum(m.transportPaid) : '-',
          m.hasTransport ? _sum(m.transportDue) : '-',
        ],
      ],
      subtotal: [
        'Subtotal',
        _sum(months.fold<int>(0, (n, m) => n + m.tuitionPaid)),
        _sum(months.fold<int>(0, (n, m) => n + part.monthlyTuitionDue(m))),
        _sum(months.fold<int>(0, (n, m) => n + m.transportPaid)),
        _sum(months.fold<int>(0, (n, m) => n + part.monthlyTransportDue(m))),
      ],
    );
  }

  static pw.Widget _otherTable(InvoicePrintPart part) => _compactTable(
    headings: ['Fee / arrears', 'Dues'],
    widths: const {0: pw.FlexColumnWidth(1.65), 1: pw.FlexColumnWidth(1)},
    rows: [
      for (final fee in part.extras) [fee.key, _sum(fee.value)],
      if (part.extras.isEmpty) ['None', '-'],
    ],
    subtotal: [
      'Subtotal',
      _sum(part.additionalDue),
    ],
  );

  static pw.Widget _compactHeader(pw.MemoryImage? logo, String title,RegisteredPrintIdentity? branding) =>
      pw.Row(children: [
        if(logo!=null)...[pw.Image(logo, width: 24, height: 24,fit:pw.BoxFit.contain),pw.SizedBox(width: 5)],
        pw.Expanded(child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.FittedBox(fit: pw.BoxFit.scaleDown,child:_small(branding?.name??SchoolPrintIdentity.name,size:10,bold:true)),
            _small(title,size:7.5,bold:true,color:_muted),
            _small(branding?.address??SchoolPrintIdentity.address,size:6.5,color:_muted),
          ])),
      ]);

  static pw.Widget _invoiceContacts(RegisteredPrintIdentity? branding)=>pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[
    if((branding?.phones??SchoolPrintIdentity.phones).trim().isNotEmpty)pw.FittedBox(fit:pw.BoxFit.scaleDown,child:_small(branding?.phones??SchoolPrintIdentity.phones,size:7,color:_muted))else pw.SizedBox(height:7),
    if((branding?.email??SchoolPrintIdentity.email).trim().isNotEmpty)pw.FittedBox(fit:pw.BoxFit.scaleDown,child:_small(branding?.email??SchoolPrintIdentity.email,size:7,color:_muted))else pw.SizedBox(height:7),
  ]);

  static pw.Widget _compactIdentity(StudentDocumentFolder s) => pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
      _small(s.name, size: 9, bold: true),
      _small('Admission: ' + s.registrationNo + ' | Class: ' + s.classLabel),
      _small('Guardian: ' + s.guardianName),
      _small('Roll: ' + s.rollNo + ' | DOB: ' + s.dateOfBirth +
          (s.campus.isEmpty ? '' : ' | Campus: ' + s.campus)),
    ]);

  static pw.Widget _compactLine(String label, int amount) => pw.Padding(
    padding: const pw.EdgeInsets.symmetric(vertical: 2),
    child: pw.Row(children: [
      pw.Expanded(child: _small(label, color: _muted)),
      pw.SizedBox(width: 3),
      pw.FittedBox(fit: pw.BoxFit.scaleDown, child: _small(_sum(amount), bold: true)),
    ]));

  static pw.Widget _compactTotal(StudentFeeInvoice invoice) => pw.Container(
    color: _navy, padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4),
    child: pw.Row(children: [
      pw.Expanded(child: _small('TOTAL DUE', bold: true, color: PdfColors.white)),
      pw.FittedBox(fit: pw.BoxFit.scaleDown,
        child: _small(financeMoney(invoice.totalDue), size: 11,
          color: PdfColors.white, bold: true)),
    ]));

  // PDF vector cutting guides: use the measured layout size rather than a
  // fixed number of dashes, so short and long invoice slips remain aligned.
  static void _drawCutLine(PdfGraphics canvas, double x1, double y1,
      double x2, double y2) {
    canvas
      ..saveContext()
      ..setStrokeColor(_muted)
      ..setLineWidth(.65)
      ..setLineDashPattern([4, 3])
      ..drawLine(x1, y1, x2, y2)
      ..strokePath()
      ..restoreContext();
  }

  // Fit the slip to its actual content; keep the A4 half-page slots for cutting.
  static pw.Widget _invoiceSlip(pw.MemoryImage? logo, StudentDocumentFolder student,
      StudentFeeInvoice invoice, InvoicePrintPart part, DateTime issued,RegisteredPrintIdentity? branding) {
    final reference = student.registrationNo + '-' + invoice.throughMonth;
    final pageLabel = 'Part ' + part.number.toString() + '/' + part.count.toString();
    return pw.Container(
      padding: const pw.EdgeInsets.all(7),
      decoration: pw.BoxDecoration(border: pw.Border.all(color: _navy, width: 1)),
      child: pw.CustomPaint(
        foregroundPainter: (canvas, size) {
          // The two columns use flex 7:3 and a 12-point gap.
          final x = (size.x - 12) * .7 + 6;
          _drawCutLine(canvas, x, 0, x, size.y);
        },
        child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Expanded(flex: 7, child: pw.Column(
          mainAxisSize: pw.MainAxisSize.min,
          crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
            _compactHeader(logo, 'FEE INVOICE / STUDENT COPY',branding),
            _invoiceContacts(branding),
            pw.SizedBox(height: 4),
            pw.Container(color: _pale, padding: const pw.EdgeInsets.all(4),
              child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                pw.Expanded(flex: 3, child: _compactIdentity(student)),
                pw.SizedBox(width: 3),
                pw.Expanded(flex: 2, child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                    _small('Ref: ' + reference, bold: true),
                    _small('Issued: ' + _date(issued)),
                    _small('Through: ' + financeMonthLabel(invoice.throughMonth)),
                    _small(part.count > 1 ? pageLabel + ' | PKR' : 'PKR', color: _muted),
                  ])),
              ])),
            pw.SizedBox(height: 4),
            pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              pw.Expanded(flex: 67, child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
                  _small('MONTHLY FEES (12 MONTHS)', bold: true, size: 8),
                  pw.SizedBox(height: 3),
                  if (part.months.isNotEmpty) ...[
                    _monthlyTable(part),
                  ] else _small('See Part 1 for monthly fees.', color: _muted),
                ])),
              pw.SizedBox(width: 6),
              pw.Expanded(flex: 33, child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
                  _small('ADDITIONAL DUES', bold: true, size: 8),
                  pw.SizedBox(height: 3),
                  _otherTable(part),
                  if (part.count > 1)
                    _small('Subtotal for this part.', color: _muted, size: 6.5),
                ])),
            ]),
            pw.SizedBox(height: 5),
            _compactTotal(invoice),
            if (part.count > 1)
              _small('Full invoice total, not a separate charge. See all parts.',
                color: _muted, size: 7),
            pw.SizedBox(height: 5),
            _small('Amount received: __________  Balance: __________  Signature: __________', size: 7),
          ])),
        pw.SizedBox(width: 12),
        pw.Expanded(flex: 3, child: pw.Column(mainAxisSize: pw.MainAxisSize.min,
          crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
            _compactHeader(logo, 'OFFICE COPY',branding),
            _invoiceContacts(branding),
            pw.SizedBox(height: 6),
            _compactIdentity(student),
            pw.SizedBox(height: 4),
            _small('Ref: ' + reference),
            _small(_date(issued) + (part.count > 1 ? ' | ' + pageLabel : '')),
            pw.Divider(color: _rule, height: 8),
            _compactLine('Overdue tuition', invoice.overdueTuition),
            _compactLine('Tuition (12 months)', invoice.periodTuitionDue),
            _compactLine('Overdue transport', invoice.overdueTransport),
            _compactLine('Transport (12 months)', invoice.periodTransportDue),
            _compactLine('Additional fees', invoice.otherDue),
            _compactLine('Materials', invoice.materialDue),
            pw.SizedBox(height: 4),
            _compactTotal(invoice),
            if (part.count > 1) _small('Full invoice total; do not add parts.', size: 7, color: _muted),
            pw.SizedBox(height: 6),
            _small('Amount received: ______________'),
            pw.SizedBox(height: 6),
            _small('Balance: _____________________'),
            pw.SizedBox(height: 6),
            _small('Signature: ____________________'),
          ])),
      ])));
  }

  static Future<Uint8List> invoices(List<StudentDocumentFolder> students,
      Map<String, StudentFeeInvoice> invoices, DateTime issued,{RegisteredPrintIdentity? branding,Uint8List? registeredLogo}) async {
    // Bundle assets on the UI isolate; render and compress PDFs off it.
    final fonts = await _fontData();
    final logoData = branding==null?await _assetBytes('assets/icon/app_icon.png'):registeredLogo;
    final printStudents = [for (final s in students) StudentDocumentFolder(
      id: s.id, name: s.name, registrationNo: s.registrationNo,
      classLabel: s.classLabel, rollNo: s.rollNo, guardianName: s.guardianName,
      dateOfBirth: s.dateOfBirth, campus: s.campus,
    )];
    return compute(_renderInvoices, (students: printStudents, invoices: invoices,
      issued: issued, fonts: fonts, logoData: logoData,branding:branding), debugLabel: 'school-invoices');
  }

  static Future<Uint8List> _renderInvoices(({
    List<StudentDocumentFolder> students, Map<String, StudentFeeInvoice> invoices,
    DateTime issued, _PrintFonts fonts, Uint8List? logoData,RegisteredPrintIdentity? branding,
  }) input) async {
    final students = input.students;
    final invoices = input.invoices;
    final issued = input.issued;
    final logo = input.logoData==null?null:pw.MemoryImage(input.logoData!);
    final doc = _documentWithFonts(input.fonts);
    final slips = <pw.Widget>[
      for (final student in students)
        for (final part in planInvoicePrintParts(invoices[student.id]!))
          _invoiceSlip(logo, student, invoices[student.id]!, part, issued,input.branding),
    ];
    const margin = 18.0;
    const gap = 10.0;
    final slipHeight = (PdfPageFormat.a4.height - 2 * margin - gap) / 2;
    for (var i = 0; i < slips.length; i += 2) {
      final first = slips[i];
      final second = i + 1 < slips.length ? slips[i + 1] : null;
      doc.addPage(pw.Page(pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(margin),
        build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            pw.SizedBox(height: slipHeight, child: pw.Align(alignment: pw.Alignment.topCenter, child: first)),
            pw.CustomPaint(
              size: PdfPoint(PdfPageFormat.a4.width - 2 * margin, gap),
              painter: (canvas, size) =>
                  _drawCutLine(canvas, 0, size.y / 2, size.x, size.y / 2),
            ),
            if (second != null) pw.SizedBox(height: slipHeight,
              child: pw.Align(alignment: pw.Alignment.topCenter, child: second)),
          ])));
    }
    return doc.save();
  }
  static Future<Uint8List> idCard(StudentDocumentFolder student,{Uint8List? photo}) {
    final now=DateTime.now();
    return StudentIdCards.build([student],options:StudentIdOptions(issued:now,validUntil:DateTime(now.year+1,now.month,now.day)),photos:{if(photo!=null)student.id:photo});
  }
  static Future<Uint8List> certificate(StudentDocumentFolder student, DateTime issued) async {
    final logo = await _logo();
    final doc = await _newDocument();
    doc.addPage(pw.Page(pageFormat: PdfPageFormat.a4.landscape,
      margin: const pw.EdgeInsets.all(30),
      build: (_) => pw.Container(padding: const pw.EdgeInsets.all(35),
        decoration: pw.BoxDecoration(border: pw.Border.all(color: _navy, width: 2)),
        child: pw.Column(mainAxisAlignment: pw.MainAxisAlignment.center, children: [
          pw.Image(logo, width: 65, height: 65),
          pw.SizedBox(height: 12), _text(_school, size: 25, bold: true),
          pw.SizedBox(height: 15), _text('ENROLLMENT CERTIFICATE', size: 30, bold: true),
          pw.SizedBox(height: 20), _text('This is to certify that the school records identify', size: 14),
          pw.SizedBox(height: 10), _text(student.name, size: 25, bold: true, maxLines: 2),
          pw.SizedBox(height: 10),
          _text('Admission No. ' + student.registrationNo + ' | Class ' + student.classLabel, size: 14),
          if (student.guardianName.isNotEmpty) _text('Guardian: ' + student.guardianName, size: 13),
          pw.SizedBox(height: 12),
          _text(student.active ? 'as currently enrolled at the school.' : 'as an archived student record.', size: 14),
          pw.SizedBox(height: 32),
          pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
            _text('Issued: ' + _date(issued), size: 12),
            _text('Principal / authorized signature: __________________', size: 12),
          ]),
        ]))));
    return doc.save();
  }
}
