/// Presentation only; server chooses recipients, content and priority.
class SchoolNotificationPresentation{
  const SchoolNotificationPresentation(this.title,this.detail,{this.important=false});
  final String title,detail;
  final bool important;
  static String _safe(dynamic value,String fallback,int limit){
    if(value is! String||value.trim().isEmpty)return fallback;
    final text=value.replaceAll(RegExp(r'[\x00-\x1f\x7f]'),' ').trim();
    if(text.isEmpty)return fallback;
    return String.fromCharCodes(text.runes.take(limit));
  }
  factory SchoolNotificationPresentation.message(Map<String,dynamic> data)=>
    SchoolNotificationPresentation(_safe(data['title'],'School message',100),
      _safe(data['detail'],'You have a new school message',320),important:true);
  factory SchoolNotificationPresentation.notice(Map<String,dynamic> data)=>
    SchoolNotificationPresentation(_safe(data['title'],'School reminder',100),
      _safe(data['detail'],'You have new school reminders',350),important:data['priority']=='high');
}
