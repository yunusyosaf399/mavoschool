/// Run independent native and local initialization together. The auth gate
/// is not released until the remember-session choice has been enforced.
Future<void> prepareSchoolStartup({
  required Future<void> Function() initializeFirebase,
  required Future<bool> Function() readRememberSession,
  required Future<void> Function() loadAppearance,
  required Future<void> Function() signOut,
  void Function(String phase,int milliseconds)? onTiming,
}) async {
  Future<T> timed<T>(String name,Future<T> Function() work)async{
    final watch=Stopwatch()..start();
    try{return await work();}
    finally{onTiming?.call(name,watch.elapsedMilliseconds);}
  }
  bool? remember;
  await Future.wait<void>([
    timed('firebase',initializeFirebase),
    timed('preferences',()async{remember=await readRememberSession();}),
    timed('appearance',loadAppearance),
  ]);
  if(remember==null)throw StateError('Sign-in preference unavailable.');
  if(!remember!)await timed('sign-out',signOut);
}
