import 'dart:typed_data';
import '../data/student_photo_cache.dart' show thumbnailDecodeSize;
import '../data/account_picture_cache.dart';
import '../data/teacher_portal_repository.dart';
import 'school_voice_message.dart';
import 'call_audio.dart';
import 'incoming_call_notifications.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart' show FirebaseException;
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';

class AccountPicture extends StatelessWidget {
  const AccountPicture({super.key,required this.uid,required this.name,this.radius=18});
  final String uid,name;
  final double radius;
  @override
  Widget build(BuildContext context){
    final fallback=CircleAvatar(radius:radius,child:Text(name.trim().isEmpty?'?':name.trim().characters.first.toUpperCase()));
    // Constrain the avatar even if authentication or image loading is unavailable.
    return SizedBox.square(dimension:radius*2,child:uid.isEmpty?fallback:
      _PictureStream(key:ValueKey(uid),uid:uid,radius:radius,fallback:fallback));
  }
}
class _PictureStream extends StatefulWidget {
  const _PictureStream({super.key,required this.uid,required this.radius,required this.fallback});
  final String uid;
  final double radius;
  final Widget fallback;
  @override
  State<_PictureStream> createState()=>_PictureStreamState();
}
class _PictureStreamState extends State<_PictureStream>{
  final _cache=AccountPictureCache.shared;
  Future<Uint8List?>? _picture;
  String? _account;
  int _revision=-1;
  bool _queued=false;
  // Avatars are optional decoration: a missing Firebase app or session
  // must not prevent the surrounding account screen from rendering.
  String? _currentAccount(){
    try{return FirebaseAuth.instance.currentUser?.uid;}
    on FirebaseException{return null;}
  }
  void _load(){
    _account=_currentAccount();
    _revision=_cache.revision(widget.uid);
    final account=_account;
    _picture=account==null?null:_cache.get(account,widget.uid);
  }
  void _changed(){
    if(!mounted||_queued||_revision==_cache.revision(widget.uid)&&_account==_currentAccount())return;
    _queued=true;
    WidgetsBinding.instance.addPostFrameCallback((_){
      _queued=false;
      if(mounted)setState(_load);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }
  @override
  void initState(){super.initState();_cache.addListener(_changed);_load();}
  @override
  void dispose(){_cache.removeListener(_changed);super.dispose();}
  @override
  Widget build(BuildContext context)=>FutureBuilder<Uint8List?>(
    future:_picture,builder:(context,snapshot){
      final bytes=snapshot.data;
      if(_account==null||_account!=_currentAccount()||_revision!=_cache.revision(widget.uid)||
          snapshot.connectionState!=ConnectionState.done||snapshot.hasError||bytes==null)return widget.fallback;
      final pixels=thumbnailDecodeSize(widget.radius,MediaQuery.devicePixelRatioOf(context));
      return ClipOval(child:Image(image:ResizeImage(MemoryImage(bytes),width:pixels,height:pixels,policy:ResizeImagePolicy.fit),width:widget.radius*2,height:widget.radius*2,
        fit:BoxFit.cover,errorBuilder:(_,__,___)=>widget.fallback));
    });
}
class AccountPicturePage extends StatefulWidget{
  const AccountPicturePage({super.key,this.fromMessages=false});
  final bool fromMessages;
  @override
  State<AccountPicturePage> createState()=>_AccountPicturePageState();
}
class _AccountPicturePageState extends State<AccountPicturePage>{
  bool busy=false;
  SchoolMessageRepository? messageRepo;
  Future<bool>? ownerAccess;
  @override
  void initState(){
    super.initState();
    if(widget.fromMessages){
      try{
        messageRepo=SchoolMessageRepository();
        ownerAccess=messageRepo!.isOwner();
      }catch(_){}
    }
  }
  Future<void> change(bool remove)async{
    if(busy)return;
    setState(()=>busy=true);
    try{
      final uid=FirebaseAuth.instance.currentUser?.uid;
      if(uid==null)throw StateError('Sign in first.');
      final ref=FirebaseFirestore.instance.collection('account_pictures').doc(uid);
      if(remove){await ref.delete();AccountPictureCache.shared.invalidate(uid);return;}
      final picked=await FilePicker.platform.pickFiles(type:FileType.image,withData:true);
      final bytes=picked?.files.single.bytes;
      if(bytes==null)return;
      Uint8List? compressed;
      for(final quality in [75,50,30,15]){
        try{
          final b=await FlutterImageCompress.compressWithList(bytes,minWidth:256,minHeight:256,quality:quality,format:CompressFormat.jpeg);
          if(b.isNotEmpty&&b.length<=102400){compressed=b;break;}
        }catch(_){break;}
      }
      // Windows plugin availability varies. Small original images also work.
      if(compressed==null&&bytes.length<=102400)compressed=bytes;
      if(compressed==null)throw StateError('Choose a smaller image (100 KB or less), or compress it first.');
      if(FirebaseAuth.instance.currentUser?.uid!=uid)throw StateError('School account changed.');
      await ref.set({'image':Blob(compressed),'updatedAt':FieldValue.serverTimestamp()});
      AccountPictureCache.shared.invalidate(uid);
    }catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString())));}
    finally{if(mounted)setState(()=>busy=false);}
  }
  @override
  Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:Text(widget.fromMessages?'Message profile':'Account picture')),
    body:Center(child:SingleChildScrollView(padding:const EdgeInsets.all(20),child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:520),child:Column(mainAxisSize:MainAxisSize.min,children:[
      AccountPicture(uid:FirebaseAuth.instance.currentUser?.uid??'',name:'Me',radius:60),
      const SizedBox(height:20),
      FilledButton.icon(onPressed:busy?null:()=>change(false),icon:const Icon(Icons.photo_library_outlined),label:const Text('Upload or replace picture')),
      TextButton(onPressed:busy?null:()=>change(true),child:const Text('Remove picture')),
      if(busy)const CircularProgressIndicator(),
      if(widget.fromMessages)Card(child:ListTile(leading:const Icon(Icons.music_note),title:const Text('Call ringtone'),subtitle:const Text('Choose your own ringing sound'),trailing:const Icon(Icons.chevron_right),onTap:()=>SchoolCallAudio.choose(context))),
      if(widget.fromMessages&&IncomingCallNotifications.android)Card(child:ListTile(leading:const Icon(Icons.phone_in_talk_outlined),title:const Text('Full-screen incoming calls'),subtitle:const Text('Allow Android to show calls when the phone is locked'),trailing:const Icon(Icons.settings_outlined),onTap:()=>IncomingCallNotifications.requestFullScreen(context))),
      if(widget.fromMessages&&IncomingCallNotifications.android)FutureBuilder<Map<dynamic,dynamic>>(future:IncomingCallNotifications.status(FirebaseAuth.instance.currentUser?.uid??''),builder:(context,s){final d=s.data;if(d==null||d.isEmpty)return const SizedBox.shrink();return ListTile(leading:Icon(d['fullScreen']==true&&d['notifications']==true&&d['channelHigh']==true?Icons.check_circle_outline:Icons.warning_amber_rounded),title:const Text('Android call notification status'),subtitle:Text('Notifications: ${d['notifications']==true?'Allowed':'Blocked'} · Full screen: ${d['fullScreen']==true?'Allowed':'Blocked'} · Ringtone channel: ${d['channelHigh']==true?'High priority':'Restricted'}'),onTap:()=>IncomingCallNotifications.requestFullScreen(context));}),
      if(widget.fromMessages&&messageRepo!=null)FutureBuilder<bool>(future:ownerAccess,builder:(context,access){
        if(access.data!=true)return const SizedBox.shrink();
        final repo=messageRepo!;
        return Padding(padding:const EdgeInsets.only(top:24),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          const Divider(),
          Text('Message settings',style:Theme.of(context).textTheme.titleLarge),
          const SizedBox(height:8),
          Card(child:StreamBuilder<DocumentSnapshot<Map<String,dynamic>>>(stream:repo.voiceSettings.snapshots(),builder:(context,s){
            final mode=s.data?.data()?['mode']??'14days';
            final description=s.hasError?'Settings unavailable':!s.hasData?'Loading…':mode=='7days'?'Delete after 7 days':mode=='14days'?'Delete after 14 days':'Delete after recipient finishes playback';
            return ListTile(leading:const Icon(Icons.auto_delete_outlined),title:const Text('Automatic voice message deletion'),subtitle:Text(description),trailing:const Icon(Icons.chevron_right),onTap:()=>showVoiceRetention(context,repo));
          })),
          const Text('School-wide setting for new voice messages. Only the owner can change it.'),
        ]));
      }),
    ])))));
}
