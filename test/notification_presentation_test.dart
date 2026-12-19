import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/notification_presentation.dart';
import 'package:suffah_high_school/data/notification_reply.dart';

void main(){
 test('message previews and priority preserve private bounded content',(){
   final msg=SchoolNotificationPresentation.message({'title':'Teacher','detail':'Please review the exam.'});
   expect(msg.title,'Teacher');expect(msg.detail,'Please review the exam.');expect(msg.important,isTrue);
   final important=SchoolNotificationPresentation.notice({'title':'Exam rescheduled','detail':'Maths at 10 AM','priority':'high'});
   expect(important.important,isTrue);expect(important.detail,'Maths at 10 AM');
   expect(SchoolNotificationPresentation.notice({}).important,isFalse);
   expect(SchoolNotificationPresentation.message({'detail':List.filled(500,'x').join()}).detail.length,320);
 });
 test('inline replies require active current account and original incoming message',(){
   final parent=<String,dynamic>{'role':'parent','active':true};
   final alert=<String,dynamic>{'threadUid':'p','senderUid':'office','fromSchool':true};
   final message=<String,dynamic>{'senderUid':'office','fromSchool':true};
   expect(notificationReplyAllowed(parent,alert,message,'p','p'),isTrue);
   expect(notificationReplyAllowed(parent,alert,message,'other','p'),isFalse);
   expect(notificationReplyAllowed({...parent,'permissions':{'messages':false}},alert,message,'p','p'),isFalse);
   expect(notificationReplyAllowed({...parent,'active':false},alert,message,'p','p'),isFalse);
   expect(notificationReplyAllowed(parent,alert,{...message,'deleted':true},'p','p'),isFalse);
   expect(notificationReplyAllowed(parent,{...alert,'senderUid':'p'},message,'p','p'),isFalse);
   expect(notificationReplyAllowed({'role':'owner','active':true},{'threadUid':'p','senderUid':'p','fromSchool':false},{'senderUid':'p','fromSchool':false},'office','p'),isTrue);
   expect(notificationReplyText('  hello  '),'hello');expect(notificationReplyText('   '),isNull);
   expect(notificationReplyText(List.filled(2001,'a').join()),isNull);
 });
}
