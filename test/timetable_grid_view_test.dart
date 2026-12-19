import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/academic_timetable_repository.dart';
import 'package:suffah_high_school/data/syllabus_repository.dart';
import 'package:suffah_high_school/screens/timetable_grid_view.dart';

void main(){
  testWidgets('timetable grid adapts to a phone and desktop and selects Friday',(tester)async{
    const schedule=TimetableSchedule(id:'d',mode:'daily',status:'active',fridayEnd:560);
    final rows=<SyllabusData>[
      {'classId':'a','className':'Grade 1','staffId':'t1','subject':'English','weekday':1,'startMinute':480,'endMinute':520},
      {'classId':'a','className':'Grade 1','staffId':'t1','subject':'Math','weekday':1,'startMinute':520,'endMinute':560},
      {'classId':'b','className':'Grade 2','staffId':'t2','subject':'Science','weekday':1,'startMinute':560,'endMinute':600},
    ];
    await tester.binding.setSurfaceSize(const Size(360,720));
    addTearDown(()=>tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:TimetableGridView(periods:rows,schedule:schedule,teacherNames:const {'t1':'Teacher A','t2':'Teacher B'}))));
    await tester.pumpAndSettle();
    expect(tester.takeException(),isNull);
    expect(find.text('Grade 1'),findsOneWidget);
    await tester.tap(find.text('Friday'));
    await tester.pumpAndSettle();
    expect(find.text('Science'),findsNothing);
    expect(tester.takeException(),isNull);
    await tester.binding.setSurfaceSize(const Size(1280,800));
    await tester.pumpAndSettle();
    expect(find.text('English'),findsOneWidget);
    expect(tester.takeException(),isNull);
  });
}
