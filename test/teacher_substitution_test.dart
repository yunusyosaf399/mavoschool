import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/teacher_substitution_repository.dart';
void main(){
 test('availability excludes absent staff, existing classes and overlapping coverage',(){
  final p={'staffId':'absent','startMinute':480,'endMinute':520};
  final ids=availableSubstitutes(period:p,teachers:['absent','away','busy','cover','free'],
    absent:{'absent','away'},scheduled:[{'staffId':'busy','startMinute':500,'endMinute':550}],
    covers:[{'substituteId':'cover','startMinute':470,'endMinute':500}]);
  expect(ids,['free']);
 });
 test('suggestions favor a matching subject, exclude leave and avoid overlapping cover',(){
  final periods=<Map<String,dynamic>>[
    {'periodId':'one','staffId':'away','subject':'Math','startMinute':480,'endMinute':520},
    {'periodId':'two','staffId':'away2','subject':'Math','startMinute':490,'endMinute':530},
    {'periodId':'three','staffId':'busy','subject':'English','startMinute':480,'endMinute':520},
  ];
  final covers=suggestSubstitutions(teachers:['away','away2','busy','free','other'],absent:{'away','away2'},
    scheduled:periods,covers:[],subjects:{'busy':{'math'},'free':{'math'},'other':{'english'}});
  expect(covers.length,1);
  expect(covers.single['substituteId'],'free');
 });
 test('adjacent periods do not overlap',(){
  expect(substitutionOverlap({'startMinute':480,'endMinute':520},{'startMinute':520,'endMinute':560}),isFalse);
 });
}
