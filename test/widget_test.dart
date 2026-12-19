import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/screens/sign_in_page.dart';
import 'package:suffah_high_school/screens/school_legal_links.dart';

void main() {
  test('public legal URLs use the school HTTPS website',(){
    expect(Uri.parse(SchoolLegalUrls.privacy).host,'www.suffahhighschool.ifree.page');
    expect(Uri.parse(SchoolLegalUrls.privacy).scheme,'https');
    expect(Uri.parse(SchoolLegalUrls.deletion).scheme,'https');
    expect(Uri.parse(SchoolLegalUrls.privacy).path,'/privacy.html');
    expect(Uri.parse(SchoolLegalUrls.deletion).path,'/delete-data.html');
  });
  testWidgets('legal links are present in the compact sign-in layout',(tester)async{
    tester.view.physicalSize=const Size(390,844);
    tester.view.devicePixelRatio=1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const MaterialApp(home:SignInPage()));
    final privacy=find.byKey(const Key('school_privacy_policy_link'));
    await tester.ensureVisible(privacy);
    expect(privacy,findsOneWidget);
    expect(find.byKey(const Key('school_data_deletion_link')),findsOneWidget);
    expect(tester.takeException(),isNull);
  });
  testWidgets('Sign-in form presents accessible fields and actions', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: SignInPage()));
    expect(find.text('Welcome Back'), findsOneWidget);
    expect(find.byType(TextFormField), findsNWidgets(2));
    expect(find.text('Sign In'), findsOneWidget);
    expect(find.text('Forgot password?'), findsOneWidget);
    expect(find.byKey(const Key('school_privacy_policy_link')),findsOneWidget);
    expect(find.byKey(const Key('school_data_deletion_link')),findsOneWidget);
  });
}
