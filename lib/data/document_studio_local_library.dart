import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:path_provider/path_provider.dart';
import 'document_studio_model.dart';

class StudioLocalDesign{
  const StudioLocalDesign({required this.id,required this.name,required this.kind,required this.revision,required this.updatedAt,required this.payload});
  final String id,name,kind,payload;
  final int revision,updatedAt;
  Map<String,dynamic> toJson()=>{'id':id,'name':name,'kind':kind,'revision':revision,'updatedAt':updatedAt,'payload':payload};
  factory StudioLocalDesign.fromJson(Map<String,dynamic> m)=>StudioLocalDesign(
    id:m['id'] as String,name:m['name'] as String,kind:m['kind'] as String,
    revision:m['revision'] as int,updatedAt:m['updatedAt'] as int,payload:m['payload'] as String);
}

/// Private app-support files, isolated by signed-in account; no network calls.
class StudioLocalLibrary{
  StudioLocalLibrary(this.uid,{this.directoryOverride});
  final String uid;
  final Directory? directoryOverride;
  static final _idPattern=RegExp(r'^[a-f0-9]{32}$');
  Future<Directory> _directory()async{
    final root=directoryOverride??await getApplicationSupportDirectory();
    final account=base64Url.encode(utf8.encode(uid));
    return Directory('${root.path}/document_studio/$account').create(recursive:true);
  }
  Future<File> _file(String id)async{
    if(!_idPattern.hasMatch(id))throw const FormatException('Invalid design ID.');
    return File('${(await _directory()).path}/$id.json');
  }
  Future<StudioLocalDesign> _read(File file)async{
    if(await file.length()>studioMaxPayload*6+4096)throw const FormatException('Saved design is too large.');
    final design=StudioLocalDesign.fromJson(Map<String,dynamic>.from(jsonDecode(await file.readAsString()) as Map));
    if(!_idPattern.hasMatch(design.id)||file.uri.pathSegments.last!='${design.id}.json'||
      !['document','template'].contains(design.kind)||design.name.isEmpty||design.name.length>100||design.revision<1){
      throw const FormatException('Invalid saved design.');
    }
    return design;
  }
  Future<List<StudioLocalDesign>> list()async{
    final rows=<StudioLocalDesign>[];
    await for(final entry in (await _directory()).list(followLinks:false)){
      if(entry is File&&entry.path.endsWith('.json'))rows.add(await _read(entry));
    }
    rows.sort((a,b)=>b.updatedAt.compareTo(a.updatedAt));
    return rows;
  }
  Future<StudioLocalDesign> load(String id)async=>_read(await _file(id));
  Future<StudioLocalDesign> save({String? id,required String name,required String kind,required int expectedRevision,required String payload})async{
    if(name.trim().isEmpty||name.length>100||!['document','template'].contains(kind))throw const FormatException('Invalid design name or type.');
    StudioDocument.decode(payload);
    final random=Random.secure();
    final key=id??List.generate(16,(_)=>random.nextInt(256).toRadixString(16).padLeft(2,'0')).join();
    final file=await _file(key);
    final exists=await file.exists();
    if((exists?(await _read(file)).revision:0)!=expectedRevision||(id!=null&&!exists)){
      throw const FormatException('Saved design changed. Reopen it before saving.');
    }
    final row=StudioLocalDesign(id:key,name:name,kind:kind,revision:expectedRevision+1,updatedAt:DateTime.now().millisecondsSinceEpoch,payload:payload);
    final temp=File('${file.path}.${DateTime.now().microsecondsSinceEpoch}.tmp');
    try{
      await temp.writeAsString(jsonEncode(row.toJson()),flush:true);
      await temp.rename(file.path);
    }finally{if(await temp.exists())await temp.delete();}
    return row;
  }
  Future<void> delete(String id)async=> (await _file(id)).delete().then<void>((_){});
}
