import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/school_startup_sequence.dart';

void main(){
  test('independent startup work starts concurrently; remembered session stays signed in',()async{
    final firebase=Completer<void>(),preferences=Completer<bool>(),appearance=Completer<void>();
    final started=<String>[],finished=<String>[];
    final result=prepareSchoolStartup(
      initializeFirebase:(){started.add('firebase');return firebase.future;},
      readRememberSession:(){started.add('preferences');return preferences.future;},
      loadAppearance:(){started.add('appearance');return appearance.future;},
      signOut:()async{fail('Remembered session must not sign out');},
      onTiming:(phase,ms)=>finished.add(phase),
    );
    expect(started,['firebase','preferences','appearance']);
    preferences.complete(true);appearance.complete();firebase.complete();
    await result;
    expect(finished.toSet(),{'firebase','preferences','appearance'});
  });
  test('non-remembered login awaits native initialization and sign-out before gate release',()async{
    final firebase=Completer<void>(),signedOut=Completer<void>();
    var signingOut=false,ready=false;
    final result=prepareSchoolStartup(
      initializeFirebase:()=>firebase.future,
      readRememberSession:()async=>false,
      loadAppearance:()async{},
      signOut:(){signingOut=true;return signedOut.future;},
    ).then((_)=>ready=true);
    await Future<void>.delayed(Duration.zero);
    expect(signingOut,isFalse);expect(ready,isFalse);
    firebase.complete();
    await Future<void>.delayed(Duration.zero);
    expect(signingOut,isTrue);expect(ready,isFalse);
    signedOut.complete();await result;expect(ready,isTrue);
  });
  test('unavailable login preferences prevent release of the auth gate',()async{
    await expectLater(prepareSchoolStartup(
      initializeFirebase:()async{},
      readRememberSession:()async=>throw StateError('Unavailable'),
      loadAppearance:()async{},
      signOut:()async=>fail('Sign-out must not run with an unknown preference'),
    ),throwsStateError);
  });
  test('sign-out failure prevents gate release',()async{
    await expectLater(prepareSchoolStartup(
      initializeFirebase:()async{},
      readRememberSession:()async=>false,
      loadAppearance:()async{},
      signOut:()async=>throw StateError('Sign-out unavailable'),
    ),throwsStateError);
  });
}
