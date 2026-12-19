import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:suffah_high_school/data/student_id_cards.dart';
import 'package:suffah_high_school/data/student_documents_repository.dart';

void main(){
  TestWidgetsFlutterBinding.ensureInitialized();
  final issued=DateTime(2026,12,7),valid=DateTime(2027,12,7);
  final students=List.generate(7,(i)=>StudentDocumentFolder(id:'private-$i',name:'Student $i محمد',registrationNo:'ST-2026-$i',guardianName:'Guardian',rollNo:'1000$i',classLabel:'Grade 5 – A',dateOfBirth:'2015-03-12',campus:'Main'));
  int pages(Uint8List bytes)=>RegExp(r'/Type\s*/Page\b').allMatches(String.fromCharCodes(bytes)).length;
  test('six exact portrait cards fit and reflect across each chosen paper edge',(){
    expect(StudentIdGeometry.width/PdfPageFormat.mm,closeTo(54,.001));
    expect(StudentIdGeometry.height/PdfPageFormat.mm,closeTo(85.6,.001));
    for(var i=0;i<6;i++){
      final front=StudentIdGeometry.slot(i);
      final long=StudentIdGeometry.slot(i,back:true);
      final short=StudentIdGeometry.slot(i,back:true,flip:StudentIdFlip.shortEdge);
      expect(front.x+long.x+StudentIdGeometry.width,closeTo(PdfPageFormat.a4.width,.0001));
      expect(front.y,long.y);
      expect(front.y+short.y+StudentIdGeometry.height,closeTo(PdfPageFormat.a4.height,.0001));
      expect(front.x,short.x);
      expect(front.x,greaterThan(0));expect(front.y,greaterThan(0));
      expect(front.x+StudentIdGeometry.width,lessThan(PdfPageFormat.a4.width));
      expect(front.y+StudentIdGeometry.height,lessThan(PdfPageFormat.a4.height));
    }
    expect(StudentIdGeometry.slot(0,back:true),StudentIdGeometry.slot(1));
    expect(StudentIdGeometry.pageCount(1,StudentIdLayout.a4Duplex),2);
    expect(StudentIdGeometry.pageCount(6,StudentIdLayout.a4Duplex),2);
    expect(StudentIdGeometry.pageCount(7,StudentIdLayout.a4Duplex),4);
  });
  test('QR includes only admission reference and script font is bundled',()async{
    expect(studentIdQr(students.first),'SUFFAH-ID:ST-2026-0');
    expect(studentIdQr(students.first),isNot(contains('private')));
    final font=await rootBundle.load('assets/fonts/Allura-Regular.ttf');
    expect(font.lengthInBytes,greaterThan(10000));
    expect(font.getUint32(0),0x00010000);
  });
  test('render individual front/back and six-card sheet plus partial sheet',()async{
    final single=await StudentIdCards.build([students.first],options:StudentIdOptions(issued:issued,validUntil:valid,principalName:'Principal Example'));
    expect(pages(single),2);
    final batch=await StudentIdCards.build(students,options:StudentIdOptions(issued:issued,validUntil:valid,layout:StudentIdLayout.a4Duplex));
    expect(pages(batch),4);
    final short=await StudentIdCards.build(students.take(3).toList(),options:StudentIdOptions(issued:issued,validUntil:valid,layout:StudentIdLayout.a4Duplex,flip:StudentIdFlip.shortEdge));
    expect(pages(short),2);
    final output=Platform.environment['ID_CARD_FIXTURE_DIR'];
    if(output!=null){
      await Directory(output).create(recursive:true);
      await File('$output/individual.pdf').writeAsBytes(single);
      await File('$output/a4-long.pdf').writeAsBytes(batch);
      await File('$output/a4-short.pdf').writeAsBytes(short);
    }
  });
  test('reject duplicates, archived students and invalid validity',()async{
    final opts=StudentIdOptions(issued:issued,validUntil:valid);
    await expectLater(StudentIdCards.build([students.first,students.first],options:opts),throwsArgumentError);
    await expectLater(StudentIdCards.build([const StudentDocumentFolder(id:'archived',name:'Archived',registrationNo:'A',active:false)],options:opts),throwsArgumentError);
    await expectLater(StudentIdCards.build([students.first],options:StudentIdOptions(issued:issued,validUntil:DateTime(2025))),throwsArgumentError);
  });
}
