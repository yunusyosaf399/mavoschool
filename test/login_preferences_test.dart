import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:suffah_high_school/data/login_preferences.dart';

void main(){
  TestWidgetsFlutterBinding.ensureInitialized();
  test('existing installations keep the default persistent Firebase session',()async{
    SharedPreferences.setMockInitialValues({});
    final p=await LoginPreferences.load();
    expect(p.remember,isTrue);
    expect(p.email,isEmpty);
    await p.saveEmail('  school@example.com  ');
    expect(p.email,'school@example.com');
  });
  test('disabling remember me removes the saved email and stays disabled',()async{
    SharedPreferences.setMockInitialValues({'school.login.remember':true,'school.login.email':'school@example.com'});
    final p=await LoginPreferences.load();
    await p.setChoice(false);
    await p.saveEmail('another@example.com');
    final fresh=await LoginPreferences.load();
    expect(fresh.remember,isFalse);
    expect(fresh.email,isEmpty);
    expect((await SharedPreferences.getInstance()).containsKey('school.login.email'),isFalse);
  });
}
