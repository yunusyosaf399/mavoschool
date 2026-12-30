import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/tenant_teacher_documents.dart';
void main(){
 const staff='EMP-2026-0001',version='00000000-0000-4000-8000-000000000001';
 final data=<String,dynamic>{'staffId':staff,'name':'Teacher','designation':'Science','branding':{'name':'School A'},'contractVersion':version,'logoVersion':''};
 TeacherDocumentIdentity parse(Map<String,dynamic> d)=>TeacherDocumentIdentity.fromData(d,staffId:staff);
 test('registered identity is mandatory and foreign staff or paths are denied',(){
  expect(parse(data).branding.name,'School A');
  expect(()=>parse({...data,'staffId':'EMP-2026-0002'}),throwsStateError);
  expect(()=>parse({...data,'branding':<String,dynamic>{}}),throwsStateError);
  expect(()=>parse({...data,'contractVersion':'schools/b/secret'}),throwsStateError);
 });
 test('version and branding changes invalidate the corresponding export',(){
  final a=parse(data);
  expect(a.matches(parse(data),contract:true),isTrue);
  expect(a.matches(parse({...data,'contractVersion':''}),contract:true),isFalse);
  expect(a.matches(parse({...data,'branding':{'name':'School B'}}),contract:false),isFalse);
  expect(a.matches(parse({...data,'logoVersion':version}),contract:false),isFalse);
 });
 test('document byte validation distinguishes PDF and PNG and rejects oversized bytes',(){
  final pdf=Uint8List.fromList([37,80,68,70,45]);
  final png=Uint8List(33)..setAll(0,[137,80,78,71,13,10,26,10]);
  expect(TenantTeacherDocuments.validFile(pdf,contract:true),isTrue);
  expect(TenantTeacherDocuments.validFile(pdf,contract:false),isFalse);
  expect(TenantTeacherDocuments.validFile(png,contract:false),isTrue);
  expect(TenantTeacherDocuments.validFile(Uint8List(5242881),contract:true),isFalse);
 });
}
