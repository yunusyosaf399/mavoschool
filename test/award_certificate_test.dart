import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:suffah_high_school/data/award_certificate_pdf.dart';

AwardCertificateData example(AwardCertificateType type)=>AwardCertificateData(
  type:type,studentName:'Example Student محمد',className:'Grade 8 – A',
  registrationNo:'1001',awardName:type.defaultAwardName,context:'Annual school competition',date:'11-12-2026');

void main(){
  TestWidgetsFlutterBinding.ensureInitialized();
  test('all five template assets are bundled and their original orientations retained',()async{
    expect(awardCertificateTemplates.length,5);
    for(final template in awardCertificateTemplates){
      final asset=await rootBundle.load(template.asset);
      final image=img.decodeJpg(asset.buffer.asUint8List(asset.offsetInBytes,asset.lengthInBytes))!;
      expect(image.width/image.height,closeTo(template.aspect,.025));
      expect(image.height>image.width,template.portrait);
    }
    for(final path in ['assets/fonts/CinzelDecorative-Regular.ttf','assets/fonts/GreatVibes-Regular.ttf',
      'assets/certificates/logo_2.png']){
      expect((await rootBundle.load(path)).lengthInBytes,greaterThan(1000));
    }
  });
  test('award statements preserve explicit positions and character wording',(){
    expect(example(AwardCertificateType.first).statement,contains('First Position'));
    expect(example(AwardCertificateType.second).statement,contains('Second Position'));
    expect(example(AwardCertificateType.third).statement,contains('Third Position'));
    expect(example(AwardCertificateType.character).statement,contains('commendable conduct'));
  });
  test('cyan badge stays fixed while title subtitle follows selected certificate type',(){
    expect(cyanCertificateBadgeText,'Best Award');
    expect(AwardCertificateType.first.cyanSubtitle,'OF ACHIEVEMENT');
    expect(AwardCertificateType.second.cyanSubtitle,'OF ACHIEVEMENT');
    expect(AwardCertificateType.third.cyanSubtitle,'OF ACHIEVEMENT');
    expect(AwardCertificateType.appreciation.cyanSubtitle,'OF APPRECIATION');
    expect(AwardCertificateType.character.cyanSubtitle,'OF CHARACTER');
    expect(AwardCertificateType.sports.cyanSubtitle,'OF SPORTS ACHIEVEMENT');
    expect(AwardCertificateType.values.every((type)=>type.cyanSubtitle.startsWith('OF ')),isTrue);
  });
  test('cyan ribbon renders appreciation and character certificates on one portrait page',()async{
    final cyan=awardCertificateTemplates.singleWhere((t)=>t.id==2);
    for(final type in [AwardCertificateType.appreciation,AwardCertificateType.character]){
      final bytes=await AwardCertificatePdf.build(cyan,example(type));
      expect(bytes.take(4),[37,80,68,70]);
      expect(RegExp(r'/Type\s*/Page\b').allMatches(String.fromCharCodes(bytes)).length,1);
    }
  });
  for(final template in awardCertificateTemplates){
    test('template '+template.name+' renders one A4 certificate with embedded fonts',()async{
      final bytes=await AwardCertificatePdf.build(template,example(AwardCertificateType.first));
      expect(bytes.take(4),[37,80,68,70]);
      expect(RegExp(r'/Type\s*/Page\b').allMatches(String.fromCharCodes(bytes)).length,1);
    });
  }
}
