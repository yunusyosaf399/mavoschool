import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/academic_print_documents.dart';
import 'package:suffah_high_school/data/syllabus_repository.dart';
import 'package:suffah_high_school/data/academic_timetable_repository.dart';
import 'package:suffah_high_school/data/timetable_matrix.dart';

void main(){
  TestWidgetsFlutterBinding.ensureInitialized();
  matrixTests();
  test('ten classes with ten periods and a Friday cutoff fit one landscape daily sheet',()async{
    final rows=<SyllabusData>[for(var c=0;c<10;c++)for(var p=0;p<10;p++){
      'classId':'c$c','className':'Grade $c – A','staffId':'t$c','subject':p.isEven?'Mathematics':'English','weekday':1,'startMinute':480+p*30,'endMinute':510+p*30,
    }];
    final bytes=await AcademicPrintDocuments.timetable(rows,{'title':'2026–2027'},teacherNames:{for(var c=0;c<10;c++)'t$c':'Teacher Name $c'},schedule:const TimetableSchedule(id:'d',mode:'daily',status:'active',fridayEnd:720));
    expect(RegExp(r'/Type\s*/Page\b').allMatches(String.fromCharCodes(bytes)).length,1);
  });
  test('weekly timetable PDF renders Unicode teacher names and landscape day grids',()async{
    final rows=<SyllabusData>[
      {'classId':'c1','className':'Grade 1','staffId':'t1','subject':'Urdu','weekday':1,'startMinute':480,'endMinute':520},
      {'classId':'c2','className':'Grade 2','staffId':'t1','subject':'Mathematics','weekday':5,'startMinute':560,'endMinute':600},
    ];
    final bytes=await AcademicPrintDocuments.timetable(rows,{'title':'2026–2027'},teacherNames:{'t1':'محمد · EMP-0001'});
    expect(bytes.take(4),[37,80,68,70]);
    expect(bytes.length,greaterThan(1000));
    final teacher=await AcademicPrintDocuments.timetable(rows,{'title':'2026–2027'},teacherNames:{'t1':'محمد'},scope:'My teaching periods',groupByClass:false);
    expect(teacher.take(4),[37,80,68,70]);
    final daily=await AcademicPrintDocuments.timetable([for(final row in rows){...row,'weekday':1}],{'title':'2026–2027'},schedule:const TimetableSchedule(id:'d',mode:'daily',status:'active',fridayEnd:540));
    expect(daily.take(4),[37,80,68,70]);
  });
}


// Keep the exact published ranges, including different-length periods.
void matrixTests(){
  const daily=TimetableSchedule(id:'daily',mode:'daily',status:'active',days:{1,2,3,4,5,6},fridayEnd:560);
  final rows=<SyllabusData>[
    {'classId':'a','className':'Grade 1','staffId':'t1','subject':'Urdu','weekday':1,'startMinute':480,'endMinute':520},
    {'classId':'b','className':'Grade 2','staffId':'t2','subject':'Math','weekday':1,'startMinute':480,'endMinute':520},
    {'classId':'a','className':'Grade 1','staffId':'t2','subject':'Science','weekday':1,'startMinute':520,'endMinute':560},
    {'classId':'b','className':'Grade 2','staffId':'t1','subject':'English','weekday':1,'startMinute':560,'endMinute':600},
    {'classId':'a','className':'Grade 1','staffId':'t2','subject':'Art','weekday':1,'startMinute':600,'endMinute':630},
  ];
  test('class and time matrix aligns cells and omits late Friday periods',(){
    final all=TimetableMatrix(rows,daily,day:0);
    expect(all.classes.map((c)=>c.key),['a','b']);
    expect(all.slots,[(480,520),(520,560),(560,600),(600,630)]);
    expect(all.cell('a',(480,520)).single['subject'],'Urdu');
    expect(all.cell('b',(520,560)),isEmpty);
    final friday=TimetableMatrix(rows,daily,day:5);
    expect(friday.slots,[(480,520),(520,560)]);
    expect(TimetableMatrix.days(rows,daily),[0,5]);
  });
  test('weekly matrix keeps weekdays separate',(){
    final weeklyRows=[...rows,{...rows.first,'weekday':5,'subject':'Friday subject'}];
    final grid=TimetableMatrix(weeklyRows,TimetableSchedule.legacy,day:5);
    expect(grid.slots,[(480,520)]);
    expect(grid.cell('a',(480,520)).single['subject'],'Friday subject');
    expect(TimetableMatrix.days(weeklyRows,TimetableSchedule.legacy),[1,5]);
  });
}
