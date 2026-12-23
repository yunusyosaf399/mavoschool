import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'exam_paper.dart';
import 'school_tenant_scope.dart';
import 'school_admin_client.dart';

/// Private account-owned authoring records. No published exam is mutated.
String examAuthoringKey(String scope)=>base64Url.encode(utf8.encode(scope)).replaceAll('=','');
String encodeAuthoringDraft(PaperDraft draft){
  final raw=jsonEncode(draft.toJson());
  PaperDraft.parse(raw);
  if(utf8.encode(raw).length>240000)throw const FormatException('Saved paper exceeds 240 KB. Split into smaller papers.');
  return raw;
}
List<PaperQuestion> mergeAuthoringQuestions(Iterable<PaperQuestion> existing,Iterable<PaperQuestion> added){
  final unique=<String,PaperQuestion>{};
  for(final q in [...existing,...added]){
    final checked=PaperQuestion.fromJson(q.toJson());
    unique.putIfAbsent(jsonEncode(checked.toJson()),()=>checked);
    if(unique.length>200)throw const FormatException('Question bank is limited to 200 unique questions per class and subject.');
  }
  return unique.values.toList();
}
class ExamAuthoringRepository{
  ExamAuthoringRepository({FirebaseFirestore? db,FirebaseAuth? auth,this.tenant}):_db=db??FirebaseFirestore.instance,auth=auth??FirebaseAuth.instance;
  final SchoolTenantScope? tenant;
  final FirebaseFirestore _db;final FirebaseAuth auth;
  FirebaseFirestore get db=>tenant==null?_db:throw StateError('Legacy authoring database unavailable for registered schools.');
  Future<Map<String,dynamic>> _request(String action,Map<String,dynamic> data)async{
    final t=tenant!;
    if(uid!=t.uid||!SchoolTenantScope.examsEnabled||!SchoolTenantScope.examAuthoringEnabled)throw StateError('School authoring access unavailable.');
    final result=await SchoolAdminClient().request(action,data,t.schoolId);_check(t.uid);return result;
  }
  static const server=GetOptions(source:Source.server);
  String get uid=>auth.currentUser?.uid??(throw StateError('Sign in again.'));
  DocumentReference<Map<String,dynamic>> _ref(String account,String kind,String scope){
    final key=kind+'_'+examAuthoringKey(scope);
    if(key.length>1400)throw const FormatException('Paper identifier is too long.');
    return db.collection('exam_authoring').doc(account).collection('records').doc(key);
  }
  void _check(String account){if(uid!=account)throw StateError('School account changed.');}
  Future<(PaperDraft?,int)> load(String kind,String scope)async{
    if(tenant!=null){final r=await _request('examAuthorLoad',{'kind':kind,'scope':scope});return (r['payload']==null?null:PaperDraft.parse(r['payload'] as String),r['revision'] as int);}
    final account=uid;
    final row=await _ref(account,kind,scope).get(server).timeout(const Duration(seconds:15));
    _check(account);
    final data=row.data();
    if(data==null)return (null,0);
    if(data['kind']!=kind||data['scope']!=scope||data['revision'] is! int||data['payload'] is! String)throw StateError('Invalid saved authoring record.');
    return (PaperDraft.parse(data['payload'] as String),data['revision'] as int);
  }
  Future<void> saveDraft(String scope,PaperDraft draft,int expected)async{
    if(tenant!=null){await _request('examAuthorSave',{'kind':'draft','scope':scope,'payload':encodeAuthoringDraft(draft),'expected':expected});return;}
    final account=uid,ref=_ref(account,'draft',scope),payload=encodeAuthoringDraft(draft);
    await db.runTransaction((tx)async{
      final old=await tx.get(ref);
      _check(account);
      if((old.data()?['revision']??0)!=expected)throw StateError('Draft changed on another device. Reload before replacing.');
      tx.set(ref,{'kind':'draft','scope':scope,'payload':payload,'revision':expected+1,'updatedAt':FieldValue.serverTimestamp()});
    }).timeout(const Duration(seconds:30));
    _check(account);
  }
  Future<int> addQuestions(String scope,List<PaperQuestion> questions)async{
    if(tenant!=null){final result=await _request('examAuthorAdd',{'kind':'bank','scope':scope,'payload':encodeAuthoringDraft(PaperDraft(questions:questions))});return result['added'] as int;}
    final account=uid,ref=_ref(account,'bank',scope);
    return db.runTransaction<int>((tx)async{
      final old=await tx.get(ref);
      _check(account);
      final previous=old.data();
      final existing=previous==null?<PaperQuestion>[]:PaperDraft.parse(previous['payload'] as String).questions;
      final combined=mergeAuthoringQuestions(existing,questions);
      final payload=encodeAuthoringDraft(PaperDraft(questions:combined));
      tx.set(ref,{'kind':'bank','scope':scope,'payload':payload,'revision':(previous?['revision'] as int? ?? 0)+1,'updatedAt':FieldValue.serverTimestamp()});
      return combined.length-existing.length;
    }).timeout(const Duration(seconds:30));
  }
}
