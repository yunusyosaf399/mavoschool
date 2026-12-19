import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/main.dart';

void main(){
  testWidgets('startup draws loading UI before initialization finishes',(tester)async{
    final pending=Completer<void>();
    await tester.pumpWidget(SchoolStartup(initialize:()=>pending.future));
    await tester.pump();
    expect(find.text('Suffah High School'),findsOneWidget);
    expect(find.byType(CircularProgressIndicator),findsOneWidget);
    await tester.pump(const Duration(seconds:21));
    expect(find.textContaining('Startup is taking longer'),findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(),isNull);
  });
  testWidgets('startup initialization error is visible and retryable',(tester)async{
    var attempts=0;
    final pending=Completer<void>();
    await tester.pumpWidget(SchoolStartup(initialize:()async{
      if(++attempts==1)throw StateError('Initialization failed');
      await pending.future;
    }));
    await tester.pump();
    expect(find.text('Unable to start the application.'),findsOneWidget);
    await tester.tap(find.text('Retry startup'));
    await tester.pump();
    expect(attempts,2);
    expect(find.byType(CircularProgressIndicator),findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(),isNull);
  });
}
