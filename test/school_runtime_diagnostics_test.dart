import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:suffah_high_school/data/school_runtime_diagnostics.dart';

void main(){
  TestWidgetsFlutterBinding.ensureInitialized();
  test('diagnostics retain fixed categories only, bound history and clear locally',()async{
    SharedPreferences.setMockInitialValues({});
    final store=SchoolRuntimeDiagnostics();
    store.record('private message');
    store.record('framework');
    store.record('uncaught');
    expect((await store.read()).map((e)=>e['kind']),['framework','uncaught']);
    for(var i=0;i<60;i++){store.record('startup');await store.read();}
    expect((await store.read()).length,SchoolRuntimeDiagnostics.maxEvents);
    await store.clear();
    expect(await store.read(),isEmpty);
  });
  test('corrupt diagnostics are rejected and extra fields discarded',(){
    expect(SchoolRuntimeDiagnostics.decode('broken'),isEmpty);
    expect(SchoolRuntimeDiagnostics.decode('[{"kind":"framework","at":"2026-12-12T00:00:00Z","secret":"ignored"}]').single.keys.toSet(),{'kind','at'});
  });
}
