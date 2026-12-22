import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:suffah_high_school/data/school_leaving_certificate.dart';
import 'package:suffah_high_school/data/school_print_identity.dart';
import 'package:suffah_high_school/data/finance_document_reports.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('birth date in words and invalid dates', () {
    expect(leavingBirthWords('2014-12-21'), 'Twenty-first December two thousand fourteen');
    expect(leavingBirthWords('2000-02-29'), 'Twenty-ninth February two thousand');
    expect(leavingBirthWords('2010-02-30'), '');
    expect(leavingBirthWords(''), '');
    expect(parseLeavingDate('2026-02-29'), isNull);
    expect(leavingDate(DateTime(2026, 12, 10)), '2026-12-10');
  });

  test('all template overlay positions are unique and within the page', () {
    expect(leavingFields.map((f) => f.key).toSet().length, leavingFields.length);
    for (final field in leavingFields) {
      expect(field.x, greaterThan(0));
      expect(field.y, greaterThan(17));
      expect(field.x + field.width, lessThan(1448));
      expect(field.y, lessThan(1024));
    }
  });

  test('serial stays in the upper-right header and formal wording uses student name', () {
    final serial = leavingFields.singleWhere((field) => field.key == 'serialNo');
    expect(serial.x, greaterThan(950));
    expect(serial.y, lessThan(220));
    expect(leavingCertificationStatement({'name':'Example Student'}),
      'This is to certify that Example Student was enrolled at The Suffah High School, Sakhra, Swat.');
    expect(leavingCertificationStatement({}), contains('the student named below'));
    expect(leavingCertificationDetail, contains('official school records'));
  });

  test('generates one landscape PDF with a reference-ratio image and Unicode data', () async {
    // Synthetic background avoids depending on a real student's information.
    final template = Uint8List.fromList(img.encodePng(img.Image(width: 1448, height: 1024)));
    final data = {for (final field in leavingFields) field.key: 'Sample'};
    data['name'] = 'Example Student محمد';
    data['dobWords'] = leavingBirthWords('2014-12-21');
    final bytes = await LeavingCertificatePdf.build(data, template);
    expect(bytes.take(4), [37, 80, 68, 70]);
    expect(RegExp(r'/Type\s*/Page\b').allMatches(String.fromCharCodes(bytes)).length, 1);
  });

  test('saved numbers and serials are deterministic and never reset by year', () {
    expect(leavingCertificateNumber(1, '2026-12-10'), 'SLC-2026-000001');
    expect(leavingSerial(1), 'SHS-SLC-000001');
    expect(leavingCertificateNumber(2, '2027-01-01'), 'SLC-2027-000002');
    final saved = IssuedLeavingCertificate.fromData({
      'sequence': 23,
      'values': {'issued':'2026-12-10','name':'Example Student','leaving':'2026-12-09'},
    });
    expect(saved.values['certificateNo'], 'SLC-2026-000023');
    expect(saved.values['serialNo'], 'SHS-SLC-000023');
    expect(() => saved.values['name'] = 'Changed', throwsUnsupportedError);
  });

  test('bundled original image renders with the repeated name and serial', () async {
    final asset = await rootBundle.load(leavingTemplateAsset);
    final image = asset.buffer.asUint8List(asset.offsetInBytes, asset.lengthInBytes);
    final decoded = img.decodePng(image)!;
    expect(decoded.width, greaterThan(2000));
    expect(decoded.width / decoded.height, closeTo(1448 / 1024, .015));
    final bytes = await LeavingCertificatePdf.build({
      'certificateNo':'SLC-2026-000001', 'serialNo':'SHS-SLC-000001',
      'name':'Example Student محمد', 'admissionNo':'1001',
      'issued':'2026-12-10','leaving':'2026-12-09','reason':'Transfer',
    }, image);
    expect(bytes.take(4), [37,80,68,70]);
    expect(RegExp(r'/Type\s*/Page\b').allMatches(String.fromCharCodes(bytes)).length, 1);
  });

  test('registered school certificate preserves school branding and numbers',()async{
    final saved=IssuedLeavingCertificate.fromData({
      'sequence':1,'branding':{'name':'Example Academy','address':'School address'},
      'values':{'certificateNo':'SLC-2026-000001','serialNo':'MVS-SLC-000001','issued':'2026-12-10','leaving':'2026-12-09','name':'Example Student','admissionNo':'1001','reason':'Transfer'}
    });
    expect(saved.branding?.name,'Example Academy');
    expect(saved.values['serialNo'],'MVS-SLC-000001');
    final bytes=await LeavingCertificatePdf.buildRegistered(saved);
    expect(bytes.take(4),[37,80,68,70]);
    expect(RegExp(r'/Type\s*/Page\b').allMatches(String.fromCharCodes(bytes)).length,1);
  });

  test('school-specific clearance report renders using registered identity',()async{
    final identity=RegisteredPrintIdentity.fromData({'name':'Example Academy','phone':'1234','address':'Registered address'});
    expect(identity.phones,'1234');
    expect(()=>RegisteredPrintIdentity.fromData({'name':''}),throwsStateError);
    final bytes=await FinanceReportPdf.build(const FinancePrintData(title:'Student exit clearance statement',subtitle:'Example Student',headers:['Department','Decision'],rows:[['Accounts','Cleared']]),branding:identity,registeredLogo:Uint8List.fromList(img.encodePng(img.Image(width:32,height:32))));
    expect(bytes.take(4),[37,80,68,70]);
  });

  test('rejects a portrait or unrelated aspect ratio background', () async {
    final wrong = Uint8List.fromList(img.encodePng(img.Image(width: 700, height: 1000)));
    await expectLater(LeavingCertificatePdf.build({}, wrong), throwsA(isA<StateError>()));
  });
}
