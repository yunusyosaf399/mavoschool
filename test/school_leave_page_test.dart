import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/screens/school_leave_page.dart';
void main(){
 testWidgets('parent submits linked-child leave and sees history',(tester)async{
   final calls=<Map<String,dynamic>>[],rows=<Map<String,dynamic>>[];
   await tester.pumpWidget(MaterialApp(home:SchoolLeavePage(studentId:'a',studentName:'Child A',request:(action,data)async{
     if(action=='leaveList')return {'rows':rows,'cursor':''};
     calls.add(data);
     rows.add({'id':'r','studentName':'Child A','className':'Grade 2','fromDate':data['fromDate'],'toDate':data['toDate'],'reason':data['reason'],'status':'pending'});
     return {};
   })));
   await tester.pumpAndSettle();
   await tester.tap(find.text('Request leave'));await tester.pumpAndSettle();
   await tester.enterText(find.byType(TextFormField),'Family appointment');
   await tester.tap(find.text('Submit request'));await tester.pumpAndSettle();
   expect(calls.single['studentId'],'a');expect(calls.single['reason'],'Family appointment');
   expect(calls.single['requestId'],matches(RegExp(r'^[a-f0-9]{32}$')));
   expect(find.text('Reason: Family appointment'),findsOneWidget);
   expect(tester.takeException(),isNull);
 });
 testWidgets('reviewer approves request only after confirmation',(tester)async{
   final calls=<Map<String,dynamic>>[];
   await tester.pumpWidget(MaterialApp(home:SchoolLeavePage(reviewer:true,request:(action,data)async{
     if(action=='leaveList')return {'rows':calls.isEmpty?[{'id':'r','studentName':'Child','fromDate':'2026-12-03','toDate':'2026-12-04','reason':'Appointment','status':'pending'}]:[],'cursor':''};
     calls.add(data);return {};
   })));
   await tester.pumpAndSettle();await tester.tap(find.text('Approve'));await tester.pumpAndSettle();
   expect(calls,isEmpty);await tester.tap(find.text('Confirm decision'));await tester.pumpAndSettle();
   expect(calls.single['decision'],'approved');expect(calls.single['id'],'r');
   expect(tester.takeException(),isNull);
 });
}
