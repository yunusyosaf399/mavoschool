import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;
import '../data/document_studio_local_library.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import '../data/document_studio_model.dart';
import '../data/document_studio_render.dart';
import '../data/school_errors.dart';
import 'school_print_wizard.dart';

class DocumentStudioPage extends StatefulWidget{
  const DocumentStudioPage({super.key,required this.role});
  final String role;
  @override State<DocumentStudioPage> createState()=>_DocumentStudioPageState();
}
class _DocumentStudioPageState extends State<DocumentStudioPage> with AutomaticKeepAliveClientMixin{
  StudioDocument doc=StudioDocument();
  final _screenRevision=ValueNotifier<int>(0);
  final _fullScreenMessenger=GlobalKey<ScaffoldMessengerState>();
  bool _fullScreen=false;

  // A single editor session owns the document in both presentations.
  void _update(VoidCallback change){
    setState(change);
    if(_fullScreen)_screenRevision.value++;
  }
  Future<void> _openFullScreen()async{
    if(busy||_fullScreen||!mounted)return;
    endDrag();
    final navigator=Navigator.of(context,rootNavigator:true);
    _update(()=>_fullScreen=true);
    final route=MaterialPageRoute<void>(
      fullscreenDialog:true,
      builder:(context)=>ScaffoldMessenger(
        key:_fullScreenMessenger,
        child:Scaffold(body:SafeArea(child:ValueListenableBuilder<int>(
          valueListenable:_screenRevision,
          builder:(context,_,child)=>mounted?_editor(context,fullScreen:true):const SizedBox.shrink(),
        ))),
      ),
    );
    try{
      await navigator.push<void>(route);
      await route.completed;
    }finally{
      if(mounted)_update(()=>_fullScreen=false);
    }
  }
  final images=<String,ui.Image>{};
  final undo=<String>[],redo=<String>[];
  int pageIndex=0,selected=-1,revision=0;
  bool busy=false,dirty=false,dragging=false;
  StudioElement? movable,dragOrigin,tableSizeTarget;
  bool get tableSizing=>item!=null&&item!.kind=='table'&&identical(item,tableSizeTarget);
  ({bool columns,int index,Offset point})? dragDivider;
  bool get moveMode=>item!=null&&identical(item,movable);
  int dragHandle=-1;
  bool dragRecorded=false;
  Offset dragDelta=Offset.zero,doubleTapPoint=Offset.zero;

  double zoom=1;
  String title='Untitled document',kind='document';
  String? savedId;
  StudioPage get page=>doc.pages[pageIndex];
  StudioElement? get item=>selected>=0&&selected<page.elements.length?page.elements[selected]:null;
  @override bool get wantKeepAlive=>true;
  String get account=>FirebaseAuth.instance.currentUser?.uid??(throw StateError('Sign in again.'));
  StudioLocalLibrary library(String uid)=>StudioLocalLibrary(uid);
  void notice(String text){
    if(!mounted)return;
    final messenger=_fullScreenMessenger.currentState??ScaffoldMessenger.of(context);
    messenger.showSnackBar(SnackBar(content:Text(text)));
  }
  Future<void> run(Future<void> Function() work)async{
    if(busy)return;_update(()=>busy=true);
    try{await work();}catch(e){notice(e is FormatException?e.message:schoolErrorMessage(e));}finally{if(mounted)_update(()=>busy=false);}
  }
  void remember(){
    // The full bounded document is the undo unit, including images.
    undo.add(doc.encode());if(undo.length>15)undo.removeAt(0);redo.clear();
  }
  void change(VoidCallback work){
    if(busy)return;
    String? before;
    final oldPage=pageIndex,oldSelected=selected;
    try{
      before=doc.encode();
      work();
      doc.encode(); // Reject edits that would exceed the saved-document limit.
      undo.add(before);if(undo.length>15)undo.removeAt(0);redo.clear();
      _update(()=>dirty=true);
    }catch(e){
      if(before!=null)_update((){doc=StudioDocument.decode(before!);pageIndex=oldPage;selected=oldSelected;});
      notice(e is FormatException?e.message:schoolErrorMessage(e));
    }
  }
  Future<void> loadImages(StudioDocument value)async{
    await StudioRenderer.prepareFonts(value.pages.expand((p)=>p.elements));
    final wanted=value.pages.expand((p)=>p.elements).where((e)=>e.kind=='image'&&e.image.isNotEmpty).map((e)=>e.image).toSet();
    for(final key in wanted){
      if(images.containsKey(key))continue;
      final decoded=await StudioRenderer.decode(key);
      if(!mounted){decoded.dispose();return;}images[key]=decoded;
    }
  }
  Future<void> history(bool backwards)async=>run(()async{
    final source=backwards?undo:redo,target=backwards?redo:undo;
    if(source.isEmpty)return;
    final next=StudioDocument.decode(source.last);await loadImages(next);
    if(!mounted)return;
    target.add(doc.encode());source.removeLast();
    _update((){doc=next;pageIndex=pageIndex.clamp(0,doc.pages.length-1).toInt();selected=-1;dirty=true;});
  });
  Future<bool> discard()async{
    if(!dirty)return true;
    return await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Discard unsaved changes?'),
      content:const Text('Save the current document first if you want to keep these edits.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Discard'))]))??false;
  }
  void reset(StudioDocument value,{String name='Untitled document',String type='document',String? id,int version=0,bool modified=false}){
    _update((){doc=value;title=name;kind=type;savedId=id;revision=version;pageIndex=0;selected=-1;dirty=modified;undo.clear();redo.clear();});
  }
  Future<void> newDoc()async{if(await discard()&&mounted)reset(StudioDocument());}
  Future<void> save(String type)async{
    final controller=TextEditingController(text:title);
    final name=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(title:Text(type=='template'?'Save as template':'Save document'),
      content:TextField(controller:controller,autofocus:true,maxLength:100,decoration:const InputDecoration(labelText:'Name')),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,controller.text.trim()),child:const Text('Save'))]));
    controller.dispose();if(!mounted||name==null||name.isEmpty)return;
    await run(()async{
      final uid=account;
      final same=savedId!=null&&kind==type;
      final row=await library(uid).save(id:same?savedId:null,name:name,kind:type,
        expectedRevision:same?revision:0,payload:doc.encode());
      if(!mounted||account!=uid)return;
      _update((){savedId=row.id;revision=row.revision;title=name;kind=type;dirty=false;});
      notice(type=='template'?'Template saved on this device.':'Document saved on this device.');
    });
  }
  Future<void> openLibrary()async{
    if(!await discard()||!mounted)return;
    await run(()async{
      final uid=account,col=library(uid);
      final rows=await col.list();
      if(!mounted||account!=uid)return;
      final choice=await showDialog<(String,String)>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Local documents & templates'),
        content:SizedBox(width:460,child:rows.isEmpty?const Text('No designs saved on this device.'):ListView.builder(shrinkWrap:true,itemCount:rows.length,itemBuilder:(_,i){
          final d=rows[i],template=d.kind=='template';
          return ListTile(leading:Icon(template?Icons.dashboard_customize_outlined:Icons.description_outlined),
            title:Text(d.name),subtitle:Text(template?'Reusable template • On this device':'Saved document • On this device'),
            onTap:()=>Navigator.pop(ctx,(d.id,template?'copy':'edit')),
            trailing:PopupMenuButton<String>(onSelected:(v)=>Navigator.pop(ctx,(d.id,v)),itemBuilder:(_)=>[
              if(template)const PopupMenuItem(value:'copy',child:Text('Use template')) else const PopupMenuItem(value:'copy',child:Text('Open as copy')),
              if(template)const PopupMenuItem(value:'edit',child:Text('Edit template')),
              const PopupMenuItem(value:'delete',child:Text('Delete')),
            ]));
        })),
        actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Close'))]));
      if(choice==null||!mounted||account!=uid)return;
      if(choice.$2=='delete'){
        final yes=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Delete saved design?'),
          content:const Text('This permanently deletes the saved document or template from this device.'),
          actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),
            FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Delete'))]));
        if(yes==true){
          if(!mounted||account!=uid)throw StateError('Account changed.');
          await col.delete(choice.$1);
          if(mounted&&savedId==choice.$1)_update((){savedId=null;revision=0;dirty=true;});
          notice('Local design deleted.');
        }
        return;
      }
      final row=await col.load(choice.$1);
      final value=StudioDocument.decode(row.payload);await loadImages(value);
      if(!mounted||account!=uid)return;
      final copy=choice.$2=='copy';
      reset(value,name:copy?'${row.name} copy':row.name,type:copy?'document':row.kind,
        id:copy?null:row.id,version:copy?0:row.revision,modified:copy);
    });
  }
  void add(StudioElement e,{bool back=false}){
    if(page.elements.length>=studioMaxElements){notice('Page element limit reached. Add another page.');return;}
    change((){
      if(back){page.elements.insert(0,e.fit(doc.width,doc.height));selected=0;}
      else{page.elements.add(e.fit(doc.width,doc.height));selected=page.elements.length-1;}
    });
  }
  Future<void> addImage({bool logo=false,bool watermark=false})async{
    if(busy)return;
    await run(()async{
      Uint8List? bytes;
      if(logo){
        final b=await rootBundle.load('assets/certificates/logo_2.png');
        bytes=b.buffer.asUint8List(b.offsetInBytes,b.lengthInBytes);
      }else{
        final picked=await FilePicker.platform.pickFiles(type:FileType.image,withData:true);
        if(picked==null)return;bytes=picked.files.single.bytes;
      }
      if(bytes==null||bytes.isEmpty||bytes.length>12*1024*1024)throw StateError('Choose an image smaller than 12 MB.');
      final original=img.decodeImage(bytes);
      if(original==null)throw StateError('Unsupported image. Choose a PNG or JPEG.');
      if(bytes.length>220000||original.width>1800||original.height>1800){
        final resized=img.copyResize(original,width:original.width>=original.height?1000:null,height:original.height>original.width?1000:null);
        bytes=Uint8List.fromList(img.encodeJpg(resized,quality:78));
        if(bytes.length>220000)bytes=Uint8List.fromList(img.encodeJpg(resized,quality:50));
      }
      if(bytes.length>220000)throw StateError('Image is still too large. Choose a smaller image.');
      final data=base64Encode(bytes);
      if(!images.containsKey(data)){
        final decoded=await StudioRenderer.decode(data);
        if(!mounted){decoded.dispose();return;}images[data]=decoded;
      }
      if(!mounted)return;
      final e=watermark?StudioElement.make('image',x:0,y:0,w:doc.width,h:doc.height,image:data).copy({'opacity':.12}):
        StudioElement.make('image',w:logo?95:180,h:logo?95:130,image:data);
      if(page.elements.length>=studioMaxElements)throw StateError('Page element limit reached.');
      remember();
      _update((){if(watermark){page.elements.insert(0,e);selected=0;}else{page.elements.add(e);selected=page.elements.length-1;}dirty=true;});
      try{doc.encode();}catch(_){_update((){doc=StudioDocument.decode(undo.removeLast());selected=-1;});rethrow;}
    });
  }
  void addText({bool rtl=false}){add(StudioElement.make('text',text:rtl?'یہاں اپنا متن لکھیں':'Enter your text here',w:300,h:90).copy({'rtl':rtl,'font':rtl?'PaperNastaliq':'sans-serif','align':rtl?'right':'left'}));}
  void addColumns(){
    if(page.elements.length>studioMaxElements-2){notice('Page element limit reached.');return;}
    change((){page.columns=true;final w=(doc.width-80)/2;
      page.elements.addAll([StudioElement.make('text',x:30,y:110,w:w,h:doc.height-145,text:'Left column'),
        StudioElement.make('text',x:50+w,y:110,w:w,h:doc.height-145,text:'دائیں کالم').copy({'rtl':true,'align':'right','font':'PaperNastaliq'})]);
      selected=page.elements.length-2;});
  }
  Future<void> edit()async{
    final original=item;if(original==null||busy)return;
    final result=await showDialog<StudioElement>(context:context,builder:(_)=>_StudioInspector(element:original,width:doc.width,height:doc.height));
    if(result!=null&&mounted&&item==original){
      var ready=false;
      await run(()async{await StudioRenderer.prepareFonts([result]);ready=true;});
      if(ready&&mounted&&item==original)change(()=>page.elements[selected]=result.fit(doc.width,doc.height));
    }
  }
  void layer(int direction){
    if(item==null)return;
    final target=direction<0?0:page.elements.length-1;
    if(selected==target)return;
    change((){final e=page.elements.removeAt(selected);page.elements.insert(target,e);selected=target;});
  }
  void duplicate(){
    final e=item;if(e==null)return;
    add(e.copy({'x':e.x+12,'y':e.y+12}));
  }
  void orient(){
    change((){doc.landscape=!doc.landscape;for(final p in doc.pages){for(var i=0;i<p.elements.length;i++){p.elements[i]=p.elements[i].fit(doc.width,doc.height);}}});
  }
  Future<void> print()async=>run(()async{
    await loadImages(doc);final bytes=await StudioRenderer.pdf(doc,images,title);
    if(mounted)await Navigator.of(context,rootNavigator:_fullScreen).push<void>(MaterialPageRoute(builder:(_)=>SchoolPrintWizard(bytes:bytes,name:title)));
  });
  void selectAt(Offset point){
    if(tableSizing&&StudioRenderer.bounds(item!).contains(point))return;
    var found=-1;
    for(var i=page.elements.length-1;i>=0;i--){
      if(StudioRenderer.bounds(page.elements[i]).inflate(3).contains(point)){found=i;break;}
    }
    _update((){
      if(selected!=found){movable=null;tableSizeTarget=null;}
      selected=found;
    });
  }
  void activateMove(){
    if(tableSizing)return;
    selectAt(doubleTapPoint);
    if(item!=null)_update((){tableSizeTarget=null;movable=item;});
  }
  void tableMode(String mode){
    if(busy||item?.kind!='table')return;
    endDrag();
    _update((){
      tableSizeTarget=mode=='tracks'?item:null;
      movable=mode=='move'?item:null;
    });
  }
  void startDrag(Offset point,double scale){
    if(busy||item==null)return;
    final e=item!,bounds=StudioRenderer.bounds(e);
    dragHandle=-1;dragDivider=null;
    if(tableSizing){
      var best=18/scale;
      for(final handle in StudioRenderer.tableDividerHandles(e)){
        final distance=(point-handle.point).distance;
        if(distance<best){best=distance;dragDivider=handle;}
      }
      if(dragDivider==null)return;
    }else{
      if(!(e.kind=='table'&&moveMode)){
        var best=18/scale;
        final handles=StudioRenderer.handles(bounds);
        for(var i=0;i<handles.length;i++){
          final distance=(point-handles[i]).distance;
          if(distance<best){best=distance;dragHandle=i;}
        }
      }
      if(dragHandle<0&&(!moveMode||!bounds.contains(point)))return;
    }
    dragOrigin=e;dragDelta=Offset.zero;dragRecorded=false;dragging=true;
  }
  void move(Offset delta){
    final origin=dragOrigin,e=item;
    if(!dragging||e==null||origin==null||busy)return;
    dragDelta+=delta;
    final divider=dragDivider;
    final next=divider!=null?studioResizeTableDivider(origin,divider.columns,divider.index,divider.columns?dragDelta.dx:dragDelta.dy):
      dragHandle>=0?studioResize(origin,dragHandle,dragDelta.dx,dragDelta.dy,doc.width,doc.height):
      origin.copy({'x':origin.x+dragDelta.dx,'y':origin.y+dragDelta.dy}).fit(doc.width,doc.height);
    if(divider!=null){
      if(listEquals(studioTableWeights(next,divider.columns),studioTableWeights(e,divider.columns)))return;
    }else if(next.x==e.x&&next.y==e.y&&next.width==e.width&&next.height==e.height)return;
    if(!dragRecorded){
      try{remember();dragRecorded=true;}catch(error){notice(schoolErrorMessage(error));endDrag();return;}
    }
    _update((){
      if(moveMode)movable=next;
      if(tableSizing)tableSizeTarget=next;
      page.elements[selected]=next;dirty=true;
    });
  }
  void endDrag(){dragging=false;dragOrigin=null;dragHandle=-1;dragDivider=null;dragRecorded=false;}
  Widget tool(IconData icon,String label,VoidCallback? action)=>OutlinedButton.icon(onPressed:busy?null:action,
    style:OutlinedButton.styleFrom(visualDensity:VisualDensity.compact,padding:const EdgeInsets.symmetric(horizontal:10,vertical:8)),icon:Icon(icon,size:17),label:Text(label));
  @override Widget build(BuildContext context){
    super.build(context);
    if(!['owner','principal'].contains(widget.role))return const Center(child:Text('Only the owner and principal can use Document Studio.'));
    if(_fullScreen)return const SizedBox.expand();
    return _editor(context);
  }
  Widget _editor(BuildContext context,{bool fullScreen=false}){
    final colors=Theme.of(context).colorScheme;
    return Column(children:[
      Material(color:colors.surface,child:Padding(padding:const EdgeInsets.all(8),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Row(children:[const Icon(Icons.design_services_outlined),const SizedBox(width:8),
          Expanded(child:Text(title+(dirty?' •':''),overflow:TextOverflow.ellipsis,style:Theme.of(context).textTheme.titleMedium)),
          TextButton(onPressed:busy?null:openLibrary,child:const Text('Library')),
          IconButton(
            key:const Key('document_studio_fullscreen'),
            tooltip:fullScreen?'Exit full screen':'Open full screen',
            onPressed:fullScreen?()=>Navigator.of(context,rootNavigator:true).pop():busy?null:_openFullScreen,
            icon:Icon(fullScreen?Icons.fullscreen_exit:Icons.fullscreen),
          ),
          PopupMenuButton<String>(enabled:!busy,onSelected:(v){switch(v){case 'new':newDoc();break;case 'save':save('document');break;case 'template':save('template');break;case 'print':print();break;}},
            itemBuilder:(_)=>const [PopupMenuItem(value:'new',child:Text('New document')),PopupMenuItem(value:'save',child:Text('Save document')),
              PopupMenuItem(value:'template',child:Text('Save as template')),PopupMenuItem(value:'print',child:Text('PDF preview & print'))])]),
        SingleChildScrollView(scrollDirection:Axis.horizontal,child:Row(children:[
          tool(Icons.add,'Text',()=>addText()),tool(Icons.translate,'Urdu / RTL',()=>addText(rtl:true)),
          tool(Icons.school_outlined,'School logo',()=>addImage(logo:true)),tool(Icons.image_outlined,'Image',()=>addImage()),
          tool(Icons.water_drop_outlined,'Watermark',()=>addImage(watermark:true)),tool(Icons.rectangle_outlined,'Rectangle',()=>add(StudioElement.make('rectangle',w:120,h:80))),
          tool(Icons.circle_outlined,'Ellipse',()=>add(StudioElement.make('ellipse',w:90,h:90))),
          tool(Icons.horizontal_rule,'Line',()=>add(StudioElement.make('line',w:250,h:12))),
          tool(Icons.table_chart_outlined,'Table',()=>add(StudioElement.make('table',w:360,h:120,text:'Heading 1\tHeading 2\tHeading 3'))),
          tool(Icons.view_column_outlined,'Two columns',addColumns),
        ].expand((w)=>[w,const SizedBox(width:6)]).toList())),
        const SizedBox(height:6),
        SingleChildScrollView(scrollDirection:Axis.horizontal,child:Row(children:[
          tool(Icons.undo,'Undo',undo.isEmpty?null:()=>history(true)),tool(Icons.redo,'Redo',redo.isEmpty?null:()=>history(false)),
          tool(Icons.edit_outlined,'Properties',item==null?null:edit),tool(Icons.copy,'Duplicate',item==null?null:duplicate),
          tool(Icons.vertical_align_top,'Front',item==null?null:()=>layer(1)),tool(Icons.vertical_align_bottom,'Back',item==null?null:()=>layer(-1)),
          tool(Icons.delete_outline,'Delete',item==null?null:()=>change((){page.elements.removeAt(selected);selected=-1;})),
          tool(Icons.rotate_90_degrees_ccw,'Orientation',orient),
          tool(Icons.grid_on,'Column guides',()=>change(()=>page.columns=!page.columns)),
          tool(Icons.format_color_fill,'Page color',()=>showDialog<int>(context:context,builder:(_)=>_StudioColorDialog(initial:page.background,allowTransparent:false)).then((v){if(v!=null&&mounted)change(()=>page.background=v|0xff000000);})),
        ].expand((w)=>[w,const SizedBox(width:6)]).toList())),
      ]))),
      if(busy)const LinearProgressIndicator(),
      if(item?.kind=='table')Material(color:colors.surface,child:Padding(
        padding:const EdgeInsets.symmetric(horizontal:8,vertical:2),
        child:SingleChildScrollView(scrollDirection:Axis.horizontal,child:Row(children:[
          ChoiceChip(key:const Key('studio_table_tracks'),label:const Text('Rows / columns'),avatar:const Icon(Icons.table_chart_outlined,size:17),selected:tableSizing,onSelected:busy?null:(_)=>tableMode('tracks')),
          const SizedBox(width:6),
          ChoiceChip(key:const Key('studio_table_move'),label:const Text('Move table'),avatar:const Icon(Icons.open_with,size:17),selected:moveMode,onSelected:busy?null:(_)=>tableMode('move')),
          const SizedBox(width:6),
          ChoiceChip(key:const Key('studio_table_resize'),label:const Text('Resize table'),avatar:const Icon(Icons.aspect_ratio,size:17),selected:!tableSizing&&!moveMode,onSelected:busy?null:(_)=>tableMode('resize')),
        ]))),
      ),
      Padding(padding:const EdgeInsets.symmetric(horizontal:8,vertical:4),child:Text(
        tableSizing?'Drag ↔ at the top for columns or ↕ at the left for rows. Table position and outer size are locked.':
        moveMode&&item?.kind=='table'?'Drag inside the table to move it. Choose another mode to resize.':
        moveMode?'Move mode: drag inside or resize using any handle. Tap blank space to scroll.':
        item!=null?'Drag a corner or edge handle to resize. Double-tap to move. Properties to edit.':
        'Tap an object to select it. Double-tap to move it.',
        style:Theme.of(context).textTheme.bodySmall)),
      Expanded(child:LayoutBuilder(builder:(context,c){
        final fit=((c.maxWidth-24)/doc.width).clamp(.15,1.3).toDouble(),scale=fit*zoom;
        final physics=item!=null?const NeverScrollableScrollPhysics():null;
        return ColoredBox(color:colors.surfaceContainerHighest,child:SingleChildScrollView(physics:physics,
          child:SingleChildScrollView(physics:physics,scrollDirection:Axis.horizontal,child:Padding(padding:const EdgeInsets.all(12),
            child:Center(child:Material(elevation:3,color:Colors.white,child:GestureDetector(
              behavior:HitTestBehavior.opaque,
              dragStartBehavior:DragStartBehavior.down,
              onTapUp:busy?null:(d)=>selectAt(d.localPosition/scale),
              onDoubleTapDown:busy?null:(d)=>doubleTapPoint=d.localPosition/scale,
              onDoubleTap:busy?null:activateMove,
              onPanStart:busy||item==null?null:(d)=>startDrag(d.localPosition/scale,scale),
              onPanUpdate:busy||item==null?null:(d)=>move(d.delta/scale),
              onPanEnd:busy||item==null?null:(_)=>endDrag(),onPanCancel:busy||item==null?null:endDrag,
              child:CustomPaint(size:Size(doc.width*scale,doc.height*scale),painter:StudioCanvasPainter(doc,page,images,selected,moveMode:moveMode,tableSizing:tableSizing)),
            )))))));
      })),
      Material(color:colors.surface,child:Padding(padding:const EdgeInsets.symmetric(horizontal:8,vertical:4),child:Wrap(alignment:WrapAlignment.center,crossAxisAlignment:WrapCrossAlignment.center,spacing:2,runSpacing:2,children:[
        IconButton(visualDensity:VisualDensity.compact,padding:const EdgeInsets.all(4),constraints:const BoxConstraints(minWidth:36,minHeight:36),tooltip:'Previous page',onPressed:busy||pageIndex==0?null:()=>_update((){pageIndex--;selected=-1;}),icon:const Icon(Icons.chevron_left)),
        Text('${pageIndex+1} / ${doc.pages.length}'),
        IconButton(visualDensity:VisualDensity.compact,padding:const EdgeInsets.all(4),constraints:const BoxConstraints(minWidth:36,minHeight:36),tooltip:'Next page',onPressed:busy||pageIndex>=doc.pages.length-1?null:()=>_update((){pageIndex++;selected=-1;}),icon:const Icon(Icons.chevron_right)),
        IconButton(visualDensity:VisualDensity.compact,padding:const EdgeInsets.all(4),constraints:const BoxConstraints(minWidth:36,minHeight:36),tooltip:'Add page',onPressed:busy||doc.pages.length>=studioMaxPages?null:()=>change((){doc.pages.add(StudioPage());pageIndex=doc.pages.length-1;selected=-1;}),icon:const Icon(Icons.note_add_outlined)),
        IconButton(visualDensity:VisualDensity.compact,padding:const EdgeInsets.all(4),constraints:const BoxConstraints(minWidth:36,minHeight:36),tooltip:'Remove page',onPressed:busy||doc.pages.length<=1?null:()=>change((){doc.pages.removeAt(pageIndex);pageIndex=pageIndex.clamp(0,doc.pages.length-1).toInt();selected=-1;}),icon:const Icon(Icons.delete_outline)),
        const SizedBox(width:8),
        IconButton(visualDensity:VisualDensity.compact,padding:const EdgeInsets.all(4),constraints:const BoxConstraints(minWidth:36,minHeight:36),tooltip:'Zoom out',onPressed:busy?null:()=>_update(()=>zoom=(zoom-.25).clamp(.75,2).toDouble()),icon:const Icon(Icons.zoom_out)),
        Text('${(zoom*100).round()}%'),
        IconButton(visualDensity:VisualDensity.compact,padding:const EdgeInsets.all(4),constraints:const BoxConstraints(minWidth:36,minHeight:36),tooltip:'Zoom in',onPressed:busy?null:()=>_update(()=>zoom=(zoom+.25).clamp(.75,2).toDouble()),icon:const Icon(Icons.zoom_in)),
      ]))),
    ]);
  }
  @override void dispose(){
    _screenRevision.dispose();
    for(final image in images.values){image.dispose();}
    super.dispose();
  }
}
class _StudioColorDialog extends StatefulWidget{
  const _StudioColorDialog({this.initial=0xff172332,this.allowTransparent=true});
  final int initial;
  final bool allowTransparent;
  @override State<_StudioColorDialog> createState()=>_StudioColorDialogState();
}
class _StudioColorDialogState extends State<_StudioColorDialog>{
  late int value=widget.initial;
  late final hex=TextEditingController(text:_hex(value));
  String _hex(int color)=>'#${(color&0xffffff).toRadixString(16).padLeft(6,'0').toUpperCase()}';
  int? get parsed{
    final raw=hex.text.trim().replaceFirst('#','');
    return RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(raw)?0xff000000|int.parse(raw,radix:16):null;
  }
  void setColor(int color){
    setState((){value=color;hex.text=_hex(color);});
  }
  Widget channel(String label,int shift)=>Row(children:[
    SizedBox(width:22,child:Text(label)),
    Expanded(child:Slider(min:0,max:255,divisions:255,value:((value>>shift)&255).toDouble(),
      onChanged:(v)=>setColor((value&~(255<<shift))|(v.round()<<shift)|0xff000000))),
    SizedBox(width:32,child:Text('${(value>>shift)&255}')),
  ]);
  @override Widget build(BuildContext context)=>AlertDialog(title:const Text('Choose color'),
    content:SizedBox(width:340,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
      Wrap(spacing:8,runSpacing:8,children:[
        for(final color in studioColors.where((c)=>widget.allowTransparent||c!=0))
          InkWell(onTap:()=>setColor(color),child:Container(width:36,height:36,
            decoration:BoxDecoration(color:Color(color),border:Border.all(color:Theme.of(context).colorScheme.outline),borderRadius:BorderRadius.circular(8)),
            child:color==0?const Icon(Icons.format_color_reset):null)),
      ]),
      const SizedBox(height:12),
      Container(height:36,width:double.infinity,alignment:Alignment.center,
        decoration:BoxDecoration(color:Color(value),border:Border.all(color:Theme.of(context).colorScheme.outline),borderRadius:BorderRadius.circular(8)),
        child:value==0?const Text('Transparent'):null),
      const SizedBox(height:8),
      TextField(controller:hex,decoration:InputDecoration(labelText:'Custom HEX color',hintText:'#123ABC',
        errorText:parsed==null?'Enter six hexadecimal digits':null),onChanged:(_)=>setState((){if(parsed!=null)value=parsed!;})),
      channel('R',16),channel('G',8),channel('B',0),
      if(widget.allowTransparent)TextButton(onPressed:()=>setColor(0),child:const Text('No fill / transparent')),
    ]))),
    actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancel')),
      FilledButton(onPressed:parsed==null?null:()=>Navigator.pop(context,value),child:const Text('Apply color'))]);
  @override void dispose(){hex.dispose();super.dispose();}
}
class _StudioInspector extends StatefulWidget{
  const _StudioInspector({required this.element,required this.width,required this.height});
  final StudioElement element;final double width,height;
  @override State<_StudioInspector> createState()=>_StudioInspectorState();
}
class _StudioInspectorState extends State<_StudioInspector>{
  late final data=Map<String,dynamic>.from(widget.element.data);
  late final text=TextEditingController(text:widget.element.text);
  late final fields={for(final key in ['x','y','w','h','size','stroke','rows','columns'])key:TextEditingController(text:(data[key] as num).toStringAsFixed(key=='stroke'?1:0))};
  bool get textual=>['text','table'].contains(widget.element.kind);
  bool get table=>widget.element.kind=='table';
  late int rowCount=widget.element.data['rows'] as int,columnCount=widget.element.data['columns'] as int;
  late List<List<String>> grid=studioTable(widget.element);
  late List<double> rowWeights=studioTableWeights(widget.element,false),columnWeights=studioTableWeights(widget.element,true);
  late Map<String,Map<String,int>> styles=studioCellStyles(widget.element);
  int cellRow=0,cellColumn=0;
  late final cellText=TextEditingController(text:table?grid[0][0]:'');
  String get cellLabel=>studioCellLabel(cellRow,cellColumn);
  void selectCell(int row,int column){
    setState((){cellRow=row;cellColumn=column;cellText.text=grid[row][column];});
  }
  void resizeGrid(int rows,int columns){
    setState((){
      grid=List.generate(rows,(r)=>List.generate(columns,(c)=>r<rowCount&&c<columnCount?grid[r][c]:''));
      rowWeights=studioResizeTrackCount(rowWeights,rows);
      columnWeights=studioResizeTrackCount(columnWeights,columns);
      rowCount=rows;columnCount=columns;
      final valid={for(var r=0;r<rows;r++)for(var c=0;c<columns;c++)studioCellLabel(r,c)};
      styles.removeWhere((key,_)=>!valid.contains(key));
      cellRow=cellRow.clamp(0,rows-1).toInt();cellColumn=cellColumn.clamp(0,columns-1).toInt();
      cellText.text=grid[cellRow][cellColumn];
    });
  }
  Future<void> cellColor(String key)async{
    final label=cellLabel;
    final result=await showDialog<int>(context:context,builder:(_)=>_StudioColorDialog(initial:styles[label]?[key]??data[key] as int,allowTransparent:key=='fill'));
    if(result!=null&&mounted)setState(()=>styles.putIfAbsent(label,()=>{})[key]=result);
  }
  Widget dimension(String label,int value,int max,ValueChanged<int> update)=>Expanded(child:DropdownButtonFormField<int>(
    initialValue:value,isExpanded:true,decoration:InputDecoration(labelText:label,border:const OutlineInputBorder()),
    items:[for(var i=1;i<=max;i++)DropdownMenuItem(value:i,child:Text('$i'))],
    onChanged:(v){if(v!=null)update(v);}));
  Widget tableEditor()=>Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Row(children:[dimension('Rows',rowCount,30,(v)=>resizeGrid(v,columnCount)),const SizedBox(width:8),
      dimension('Columns',columnCount,12,(v)=>resizeGrid(rowCount,v))]),
    const SizedBox(height:12),
    DropdownButtonFormField<String>(key:ValueKey('cell-$rowCount-$columnCount-$cellLabel'),initialValue:cellLabel,isExpanded:true,
      decoration:const InputDecoration(labelText:'Select table cell',border:OutlineInputBorder()),
      items:[for(var r=0;r<rowCount;r++)for(var c=0;c<columnCount;c++)DropdownMenuItem(value:studioCellLabel(r,c),child:Text(studioCellLabel(r,c)))],
      onChanged:(v){if(v!=null)selectCell(int.parse(v.substring(1))-1,v.codeUnitAt(0)-65);}),
    const SizedBox(height:8),
    TextField(controller:cellText,minLines:2,maxLines:5,maxLength:16000,
      textDirection:data['rtl']==true?TextDirection.rtl:TextDirection.ltr,
      decoration:InputDecoration(labelText:'Cell $cellLabel content',border:const OutlineInputBorder()),
      onChanged:(v)=>setState(()=>grid[cellRow][cellColumn]=v)),
    Wrap(spacing:6,children:[
      OutlinedButton.icon(onPressed:()=>cellColor('color'),icon:Icon(Icons.circle,color:Color(styles[cellLabel]?['color']??data['color'] as int)),label:const Text('Cell font color')),
      OutlinedButton.icon(onPressed:()=>cellColor('fill'),icon:Icon(Icons.circle,color:Color(styles[cellLabel]?['fill']??data['fill'] as int)),label:const Text('Cell fill')),
      TextButton(onPressed:()=>setState(()=>styles.remove(cellLabel)),child:const Text('Reset cell colors')),
    ]),
    const SizedBox(height:8),
    const Text('Table-wide formatting applies unless a cell has its own colors.'),
    const SizedBox(height:12),
  ]);
  Widget number(String key,String label)=>SizedBox(width:105,child:TextField(controller:fields[key],keyboardType:const TextInputType.numberWithOptions(decimal:true),
    decoration:InputDecoration(labelText:label,border:const OutlineInputBorder(),isDense:true)));
  Widget choice(String key,String label,List<String> options)=>DropdownButtonFormField<String>(initialValue:data[key] as String,
    decoration:InputDecoration(labelText:label,border:const OutlineInputBorder()),isExpanded:true,
    items:options.map((v)=>DropdownMenuItem(value:v,child:Text(key=='font'?studioFontLabel(v):v))).toList(),onChanged:(v){if(v!=null)setState(()=>data[key]=v);});
  void marker(String m){
    final selection=text.selection;
    if(!selection.isValid||selection.isCollapsed)return;
    final start=selection.start,end=selection.end;
    text.value=TextEditingValue(text:text.text.replaceRange(start,end,m+text.text.substring(start,end)+m),
      selection:TextSelection(baseOffset:start+m.length,extentOffset:end+m.length));
  }
  Future<void> color(String key)async{
    final result=await showDialog<int>(context:context,builder:(_)=>_StudioColorDialog(initial:(data[key]??data['color']) as int,allowTransparent:key=='fill'));
    if(result!=null&&mounted)setState(()=>data[key]=result);
  }
  @override Widget build(BuildContext context)=>AlertDialog(title:Text('Edit ${widget.element.kind}'),content:SizedBox(width:560,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
    if(textual)...[
      if(table)tableEditor() else TextField(controller:text,minLines:4,maxLines:9,maxLength:16000,textDirection:data['rtl']==true?TextDirection.rtl:TextDirection.ltr,
        decoration:const InputDecoration(labelText:'Content',border:OutlineInputBorder())),
      Wrap(spacing:4,children:[
        for(final v in [('bold',Icons.format_bold),('italic',Icons.format_italic),('underline',Icons.format_underlined)])
          FilterChip(label:Icon(v.$2),selected:data[v.$1]==true,onSelected:(b)=>setState(()=>data[v.$1]=b)),
        FilterChip(label:const Text('RTL'),selected:data['rtl']==true,onSelected:(b)=>setState((){data['rtl']=b;data['align']=b?'right':'left';if(b)data['font']='PaperNastaliq';})),
      ]),
      if(!table)Wrap(spacing:4,children:[TextButton(onPressed:()=>marker('**'),child:const Text('Bold selection')),
        TextButton(onPressed:()=>marker('*'),child:const Text('Italic selection')),
        TextButton(onPressed:()=>marker('__'),child:const Text('Underline selection'))]),
      choice('font','Font family',studioFonts),const SizedBox(height:8),
      const Text('Arial and Times New Roman use compatible open fonts. New fonts are downloaded once and cached; the school signature fonts are bundled.'),const SizedBox(height:8),
      choice('align','Alignment',['left','center','right','justify']),const SizedBox(height:8),
      if(widget.element.kind=='text')choice('bullet','Bullets / numbering',studioBullets),
      const SizedBox(height:8),
    ],
    Wrap(spacing:8,runSpacing:8,children:[number('x','Left (pt)'),number('y','Top (pt)'),number('w','Width (pt)'),number('h','Height (pt)'),
      if(textual)number('size','Font size'),if(widget.element.kind!='image')number('stroke','Line width')]),
    const SizedBox(height:8),
    Wrap(spacing:8,children:[if(widget.element.kind!='image')OutlinedButton.icon(onPressed:()=>color('color'),icon:Icon(Icons.circle,color:Color(data['color'] as int)),label:Text(textual?'Font color':'Stroke color')),
      if(table)OutlinedButton.icon(onPressed:()=>color('borderColor'),icon:Icon(Icons.circle,color:Color((data['borderColor']??data['color']) as int)),label:const Text('Table border color')),
      if(widget.element.kind!='image')OutlinedButton.icon(onPressed:()=>color('fill'),icon:Icon(Icons.circle,color:Color(data['fill'] as int)),label:const Text('Fill color'))]),
    Text('Opacity ${((data['opacity'] as num)*100).round()}%'),
    Slider(value:(data['opacity'] as num).toDouble(),onChanged:(v)=>setState(()=>data['opacity']=v)),
  ]))),actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancel')),FilledButton(onPressed:(){
    for(final e in fields.entries){final value=double.tryParse(e.value.text);if(value!=null&&value.isFinite)data[e.key]=value;}
    if(table){
      if(grid.expand((r)=>r).fold<int>(0,(sum,v)=>sum+v.length)>16000){
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content:Text('Table content is too long. Maximum 16,000 characters.')));
        return;
      }
      data.addAll({'rows':rowCount,'columns':columnCount,'cells':grid,'cellStyles':styles,'rowWeights':rowWeights,'columnWeights':columnWeights,'text':''});
    }else{data['text']=text.text;}
    Navigator.pop(context,StudioElement.decode(data,widget.width,widget.height));
  },child:const Text('Apply'))]);
  @override void dispose(){text.dispose();cellText.dispose();for(final c in fields.values){c.dispose();}super.dispose();}
}
