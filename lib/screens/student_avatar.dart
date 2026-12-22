import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../data/admission_storage.dart';
import '../data/school_tenant_scope.dart';
import '../data/student_photo_cache.dart';
import '../data/school_repository.dart';

/// Private lazy thumbnail shared across student lists for the signed-in session.
class StudentAvatar extends StatefulWidget {
  const StudentAvatar({super.key,required this.studentId,required this.name,
    this.photoPath,this.radius=20,this.tenant});
  final SchoolTenantScope? tenant;
  final String studentId,name;
  final String? photoPath;
  final double radius;
  @override
  State<StudentAvatar> createState()=>_StudentAvatarState();
}
class _StudentAvatarState extends State<StudentAvatar> {
  Future<Uint8List?>? _photo;
  @override
  void initState(){super.initState();_load();}
  @override
  void didUpdateWidget(covariant StudentAvatar old){
    super.didUpdateWidget(old);
    if(old.studentId!=widget.studentId||old.photoPath!=widget.photoPath||old.tenant!=widget.tenant)_load();
  }
  void _load(){
    _photo=null;
    final tenant=widget.tenant;
    if(widget.studentId.isEmpty||(tenant==null&&!AdmissionStorage.isConfigured)||(tenant!=null&&AdmissionStorage.tenantWorkerUrl.trim().isEmpty))return;
    try{
      final uid=FirebaseAuth.instance.currentUser?.uid;
      if(uid==null||(tenant!=null&&tenant.uid!=uid))return;
      final id=widget.studentId,path=widget.photoPath;
      if(tenant!=null){
        if(path==null||!path.startsWith('schools/${tenant.schoolId}/student-photos/$id/'))return;
        _photo=StudentPhotoCache.shared.get(account:uid,id:'${tenant.schoolId}/$id',path:path,load:()=>_fetch(uid,id,path,tenant));
      }else{
        _photo=StudentPhotoCache.shared.get(account:uid,id:id,path:path,load:()=>_fetch(uid,id,path,null));
      }
    }catch(_){_photo=null;}
  }
  static Future<Uint8List?> _fetch(String uid,String id,String? path,SchoolTenantScope? tenant)async{
    AdmissionStorage? storage;
    try{
      if(FirebaseAuth.instance.currentUser?.uid!=uid)return null;
      storage=AdmissionStorage(tenant:tenant);
      // Admissions already has the authenticated student's current photo path.
      // Use the established file endpoint (also used by StudentProfilePage).
      // Restricted lists only have an ID and use the scoped photo-only endpoint.
      Uint8List bytes;
      if(tenant!=null){
        if(path==null||!path.startsWith('schools/${tenant.schoolId}/student-photos/$id/'))return null;
        bytes=await storage.downloadFile(path);
      } else if(path!=null && path.startsWith('student-photos/$id/')){
        try {
          bytes=await storage.downloadFile(path);
        } catch (_) {
          bytes=await storage.downloadStudentPhoto(id);
        }
      } else {
        bytes=await storage.downloadStudentPhoto(id);
      }
      if(FirebaseAuth.instance.currentUser?.uid!=uid)return null;
      return bytes;
    }catch(_){return null;}finally{storage?.close();}
  }
  @override
  Widget build(BuildContext context){
    final name=widget.name.trim();
    final initial=name.isEmpty?'?':name.characters.first.toUpperCase();
    final fallback=CircleAvatar(radius:widget.radius,child:Text(initial,
      style:const TextStyle(fontWeight:FontWeight.w700)));
    return FutureBuilder<Uint8List?>(key:ValueKey('${widget.tenant?.schoolId??"legacy"}|${widget.studentId}|${widget.photoPath??""}'),
      future:_photo,builder:(context,snapshot){
        final bytes=snapshot.data;
        if(bytes==null||bytes.isEmpty)return fallback;
        final pixels=thumbnailDecodeSize(widget.radius,MediaQuery.devicePixelRatioOf(context));
        return ClipOval(child:Image(image:ResizeImage(MemoryImage(bytes),width:pixels,height:pixels,policy:ResizeImagePolicy.fit),width:widget.radius*2,height:widget.radius*2,
          fit:BoxFit.cover,errorBuilder:(_,__,___)=>fallback));
      });
  }
}

/// Explicit repair for existing photo references. No image bytes are copied.
Future<int> syncStudentPhotoDirectory()async{
  final db=FirebaseFirestore.instance;
  QueryDocumentSnapshot<Map<String,dynamic>>? last;
  var count=0;
  while(true){
    final q=db.collection('students').orderBy(FieldPath.documentId).limit(100);
    final page=await (last==null?q:q.startAfterDocument(last)).get(const GetOptions(source:Source.server));
    if(page.docs.isEmpty)break;
    for(var i=0;i<page.docs.length;i+=5){
      final batch=db.batch();
      for(final d in page.docs.skip(i).take(5)){
        batch.set(db.collection('student_photo_directory').doc(d.id),{'photoPath':d.data()['photoPath'] as String? ?? ''});
        count++;
      }
      await batch.commit();
    }
    last=page.docs.last;
    if(page.docs.length<100)break;
  }
  StudentPhotoCache.shared.clear();
  return count;
}

/// Repair existing roster, checkout and parent list projections without
/// granting access to full admission records or copying contact details.
Future<void> syncStudentListNames()async{
  final db=FirebaseFirestore.instance;
  const server=GetOptions(source:Source.server);
  final classes=await db.collection('classes').get(server);
  final labels={for(final d in classes.docs)d.id:SchoolClass.fromSnapshot(d).label};
  QueryDocumentSnapshot<Map<String,dynamic>>? last;
  while(true){
    final q=db.collection('students').orderBy(FieldPath.documentId).limit(100);
    final page=await (last==null?q:q.startAfterDocument(last)).get(server);
    if(page.docs.isEmpty)break;
    // Small groups because security rules read the authoritative student.
    for(var i=0;i<page.docs.length;i+=4){
      final batch=db.batch();
      for(final d in page.docs.skip(i).take(4)){
        final data=d.data(),s=StudentRecord.fromSnapshot(d);
        if(s.isDraft||s.fullName.trim().isEmpty)continue;
        final fields=<String,dynamic>{'studentId':s.id,'fullName':s.fullName,
          if(data['guardianName'] is String)'guardianName':s.guardianName,
          'rollNo':s.rollNo,'classId':s.classId,'active':s.active&&s.status=='admitted','updatedAt':FieldValue.serverTimestamp()};
        if(s.classId.isNotEmpty&&!s.classId.contains('/')){
          batch.set(db.collection('class_rosters').doc(s.classId).collection('students').doc(s.id),fields,SetOptions(merge:true));
        }
        if(s.fullName.length>=2)batch.set(db.collection('inventory_student_directory').doc(s.id),fields);
        batch.set(db.collection('parent_children').doc(s.id),{'fullName':s.fullName,
          if(data['guardianName'] is String)'guardianName':s.guardianName,
          'classId':s.classId,'className':labels[s.classId]??studentClassLabel(s.classId)},SetOptions(merge:true));
      }
      await batch.commit();
    }
    last=page.docs.last;
    if(page.docs.length<100)break;
  }
}
