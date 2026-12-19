import 'package:flutter/material.dart';
import '../data/school_admin_client.dart';

String schoolStorageSize(num bytes){
  const units=['B','KiB','MiB','GiB','TiB'];
  var n=bytes.toDouble(),i=0;
  while(n>=1024&&i<units.length-1){n/=1024;i++;}
  return n.toStringAsFixed(i==0?0:2)+' '+units[i];
}
class SchoolStoragePage extends StatefulWidget{
  const SchoolStoragePage({super.key,this.request});
  final Future<Map<String,dynamic>> Function(String,Map<String,dynamic>)? request;
  @override State<SchoolStoragePage> createState()=>_SchoolStoragePageState();
}
class _SchoolStoragePageState extends State<SchoolStoragePage>{
  final _client=SchoolAdminClient();
  bool _loading=false,_cleaning=false;
  Map<String,dynamic>? _metrics;
  String? _metricError,_bucketError,_cleanupStatus;
  int _bytes=0,_objects=0;
  bool _bucketComplete=false;
  Future<Map<String,dynamic>> _request(String action,[Map<String,dynamic> values=const {}])=>
    widget.request?.call(action,values)??_client.request(action,values);
  @override void initState(){super.initState();_refresh();}
  Future<void> _refresh()async{
    if(_loading||_cleaning)return;
    setState((){_loading=true;_metricError=null;_bucketError=null;_metrics=null;_bytes=0;_objects=0;_bucketComplete=false;});
    Future<void> metrics()async{
      try{final data=await _request('storageMetrics');if(mounted)setState(()=>_metrics=data);}
      catch(e){if(mounted)setState(()=>_metricError=e.toString());}
    }
    Future<void> bucket()async{
      try{
        var cursor='';
        for(var i=0;i<1000;i++){
          if(!mounted)return;
          final result=await _request('storageBucketPage',{'cursor':cursor});
          if(!mounted)return;
          final next=result['cursor']?.toString()??'';
          setState((){_bytes+=(result['bytes'] as num).toInt();_objects+=(result['objects'] as num).toInt();_bucketComplete=next.isEmpty;});
          if(next.isEmpty)return;
          if(next==cursor)throw StateError('Bucket cursor did not advance.');
          cursor=next;
        }
        throw StateError('Bucket scan limit reached. Partial total shown.');
      }catch(e){if(mounted)setState(()=>_bucketError=e.toString());}
    }
    await Future.wait([metrics(),bucket()]);
    if(mounted)setState(()=>_loading=false);
  }
  Future<void> _cleanup()async{
    if(_loading||_cleaning)return;
    final yes=await showDialog<bool>(context:context,builder:(context)=>AlertDialog(
      title:const Text('Delete all stored notifications?'),
      content:const Text('Permanently removes existing academic, automatic and message push notification records for all accounts, including unread notices. New notifications are kept. Conversations, student files, fees and device registrations are not deleted. Existing reminders may be generated again.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(context,false),child:const Text('Cancel')),
        FilledButton(onPressed:()=>Navigator.pop(context,true),child:const Text('Delete notifications'))]));
    if(yes!=true||!mounted||_cleaning)return;
    var deleted=0,skipped=0;
    setState((){_cleaning=true;_cleanupStatus='Starting notification cleanup…';});
    try{
      const confirmation='DELETE NOTIFICATIONS';
      final start=await _request('notificationCleanupStart',{'confirm':confirmation});
      for(final group in (start['groups'] as List).cast<String>()){
        var cursor='';
        for(var i=0;i<10000;i++){
          if(!mounted)return;
          final page=await _request('notificationCleanupPage',{'confirm':confirmation,'cutoff':start['cutoff'],'group':group,'cursor':cursor});
          deleted+=(page['deleted'] as num).toInt();skipped+=(page['skipped'] as num).toInt();
          if(!mounted)return;
          setState(()=>_cleanupStatus='$deleted notifications deleted · $skipped skipped');
          final next=page['cursor']?.toString()??'';
          if(next.isEmpty)break;
          if(next==cursor||i==9999)throw StateError('Cleanup page limit reached. Run cleanup again.');
          cursor=next;
        }
      }
      if(mounted)setState(()=>_cleanupStatus='Cleanup completed: $deleted deleted, $skipped skipped. Storage metrics may take time to update.');
    }catch(e){if(mounted)setState(()=>_cleanupStatus='Cleanup interrupted after $deleted deletions. $e You can run it again.');}
    finally{if(mounted)setState(()=>_cleaning=false);}
  }
  Widget _metric(String title,String key){
    final value=_metrics?[key];
    final size=value is Map?value['bytes']:null;
    final measured=value is Map?value['measuredAt']:null;
    final error=value is Map?value['error']:null;
    return ListTile(title:Text(title),subtitle:Text(size is num?'Reported: $measured':error?.toString()??_metricError??'Not available'),
      trailing:Text(size is num?schoolStorageSize(size):'—',style:Theme.of(context).textTheme.titleMedium));
  }
  @override Widget build(BuildContext context)=>Scaffold(
    appBar:AppBar(title:const Text('Storage & notifications'),actions:[
      IconButton(tooltip:'Refresh storage',onPressed:_loading||_cleaning?null:_refresh,icon:const Icon(Icons.refresh)),
    ]),
    body:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:760),child:ListView(
      padding:const EdgeInsets.all(16),children:[
        if(_loading||_cleaning)const LinearProgressIndicator(),
        Text('Firestore storage',style:Theme.of(context).textTheme.titleLarge),
        const Text('Default database · reported data and indexes, separate backups and recovery storage. Metrics can be delayed.'),
        Card(child:Column(children:[
          _metric('Data and indexes','firestore'),const Divider(height:1),_metric('Backup storage','backups'),
          const Divider(height:1),_metric('Point-in-time recovery','pitr'),
        ])),
        const SizedBox(height:20),
        Text('Cloudflare R2 storage',style:Theme.of(context).textTheme.titleLarge),
        Card(child:ListTile(leading:const Icon(Icons.cloud_outlined),title:Text(schoolStorageSize(_bytes)),
          subtitle:Text('suffah-school-files · $_objects objects\n'+(_bucketComplete?'Completed object listing':_bucketError??'Partial total · scanning object metadata')),
        )),
        const Text('R2 total includes all objects in the configured school bucket, not other Cloudflare accounts or billing overhead.'),
        const SizedBox(height:24),
        Text('Notification cleanup',style:Theme.of(context).textTheme.titleLarge),
        const Text('Remove stored notifications for all users without deleting underlying messages or school records. This action is permanent.'),
        const SizedBox(height:12),
        FilledButton.icon(onPressed:_loading||_cleaning?null:_cleanup,icon:const Icon(Icons.delete_sweep_outlined),label:const Text('Delete all stored notifications')),
        if(_cleanupStatus!=null)Padding(padding:const EdgeInsets.all(12),child:SelectableText(_cleanupStatus!)),
        const SizedBox(height:12),
        const Text('Only the school owner can perform these operations. Keep this screen open while scanning or deleting.'),
      ],
    ))),
  );
}
