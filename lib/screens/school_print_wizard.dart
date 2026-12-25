import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'school_pdf_preview.dart';

/// Local page preview and direct printing. The preview never owns a native
/// PDF handle, and cannot reparent a PDF viewer's internal GlobalKeys.
class SchoolPrintWizard extends StatefulWidget {
  const SchoolPrintWizard({super.key,required this.bytes,required this.name,this.finishPaper=false,
    this.paperFontSize=11,this.rebuildPaper,this.onPaperFontSizeChanged,this.previewLoader=loadSchoolPdfPreview,this.idCardLayout,this.idCardFlip='long',this.beforeExport});
  final Uint8List bytes;
  final String name;
  final bool finishPaper;
  final String? idCardLayout;
  final String idCardFlip;
  final double paperFontSize;
  final Future<Uint8List> Function(double)? rebuildPaper;
  final ValueChanged<double>? onPaperFontSizeChanged;
  final SchoolPdfPreviewLoader previewLoader;
  final Future<void> Function()? beforeExport;
  @override State<SchoolPrintWizard> createState()=>_SchoolPrintWizardState();
}
class _SchoolPrintWizardState extends State<SchoolPrintWizard>{
  static const _channel=MethodChannel('suffah/print');
  static const _androidPrint=MethodChannel('suffah/android_print');
  bool get _windows=>!kIsWeb&&defaultTargetPlatform==TargetPlatform.windows;
  bool get _android=>!kIsWeb&&defaultTargetPlatform==TargetPlatform.android;
  List<Map<String,dynamic>> _printers=[];
  String? _printer,_printerError,_error,_progress,_previewError;
  bool _loading=false,_printing=false,_saving=false,_all=true,_paperExported=false,_regenerating=false,_previewLoading=false;
  bool get _busy=>_printing||_saving||_regenerating||_previewLoading;
  late Uint8List _bytes=widget.bytes;
  late double _fontSize=widget.paperFontSize,_requestedFontSize=widget.paperFontSize;
  int _previewAttempt=0,_printDpi=300;
  SchoolPdfPreviewPage? _frame;
  final _previewCache=SchoolPdfPageCache(onEvict:_evictPreviewImage);
  static void _evictPreviewImage(SchoolPdfPreviewPage frame){
    unawaited(MemoryImage(frame.png).evict());
  }
  int get _pages=>_frame?.count??0;
  bool get _landscape=>_frame?.landscape??false;
  final _copies=TextEditingController(text:'1');
  final _from=TextEditingController(text:'1');
  final _to=TextEditingController(text:'1');

  @override void initState(){
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_){
      if(!mounted)return;
      unawaited(_requestPreview());
      if(_windows)unawaited(_loadPrinters());
    });
  }
  Future<void> _requestPreview({int? page,bool rebuild=false,bool force=false})async{
    if(_busy)return;
    final requested=page??(rebuild?1:(_frame?.page??1));
    final cached=!rebuild&&!force?_previewCache.get(requested):null;
    if(cached!=null){
      setState((){_frame=cached;_previewError=null;_error=null;if(_all)_to.text=cached.count.toString();});
      return;
    }
    final build=widget.rebuildPaper;
    final attempt=++_previewAttempt;
    final size=_requestedFontSize;
    setState((){_previewLoading=true;_regenerating=rebuild;_previewError=null;_error=null;});
    try{
      final bytes=rebuild&&build!=null?await build(size).timeout(const Duration(seconds:30)):_bytes;
      if(!mounted||attempt!=_previewAttempt)return;
      final frame=await widget.previewLoader(bytes,requested).timeout(const Duration(seconds:20));
      if(!mounted||attempt!=_previewAttempt)return;
      setState((){
        if(rebuild){
          _previewCache.clear();
          final old=_frame;if(old!=null)_evictPreviewImage(old);
        }
        _previewCache.put(frame);
        _frame=frame;
        if(rebuild){_bytes=bytes;_fontSize=size;_paperExported=false;_all=true;_from.text='1';}
        if(_all)_to.text=frame.count.toString();
      });
      if(rebuild)widget.onPaperFontSizeChanged?.call(size);
    }catch(e){
      if(mounted&&attempt==_previewAttempt)setState((){
        _previewError=e is TimeoutException?'Preview timed out. Retry or keep the last successful PDF.':'Could not open the preview: $e';
      });
    }finally{
      if(mounted&&attempt==_previewAttempt)setState((){_previewLoading=false;_regenerating=false;});
    }
  }
  void _retryPreview()=>unawaited(_requestPreview(rebuild:widget.rebuildPaper!=null&&_requestedFontSize!=_fontSize,force:true));
  void _stopWaiting(){
    if(!_previewLoading)return;
    ++_previewAttempt;
    setState((){_previewLoading=false;_regenerating=false;_previewError='Preview loading stopped. Retry when ready.';});
  }

  Future<void> _loadPrinters() async {
    if (!_windows || _loading || _printing) return;
    setState(() { _loading = true; _printerError = null; });
    try {
      final list = (await _channel.invokeListMethod<dynamic>('printers')
          .timeout(const Duration(seconds: 15)) ?? [])
          .map((p) => Map<String, dynamic>.from(p as Map)).toList();
      if (!mounted) return;
      setState(() {
        _printers = list;
        if (!list.any((p) => p['name'] == _printer)) {
          _printer = null;
          for (final p in list) {
            if (_printer == null || p['default'] == true) _printer = p['name'] as String;
          }
        }
      });
    } on MissingPluginException {
      if (mounted) setState(() => _printerError =
        'Native printer service is not loaded. Stop the app and rebuild Windows; hot reload is not enough.');
    } catch (e) {
      if (mounted) setState(() => _printerError = 'Printer discovery failed: ' + e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Widget _preview(){
    final frame=_frame;
    return Column(children:[
      if(frame!=null)Padding(padding:const EdgeInsets.symmetric(horizontal:8,vertical:4),child:Wrap(
        spacing:8,crossAxisAlignment:WrapCrossAlignment.center,children:[
          IconButton(tooltip:'Previous PDF page',onPressed:_busy||frame.page<=1?null:()=>_requestPreview(page:frame.page-1),icon:const Icon(Icons.chevron_left)),
          Text('Page '+frame.page.toString()+' of '+frame.count.toString()),
          IconButton(tooltip:'Next PDF page',onPressed:_busy||frame.page>=frame.count?null:()=>_requestPreview(page:frame.page+1),icon:const Icon(Icons.chevron_right)),
          IconButton(tooltip:'Retry PDF preview',onPressed:_busy?null:_retryPreview,icon:const Icon(Icons.refresh)),
        ])),
      if(_previewLoading)const LinearProgressIndicator(),
      if(_previewLoading)Padding(padding:const EdgeInsets.all(6),child:Wrap(spacing:8,crossAxisAlignment:WrapCrossAlignment.center,children:[Text(_regenerating?'Regenerating paper…':'Rendering PDF page…'),TextButton(onPressed:_stopWaiting,child:const Text('Stop loading'))])),
      if(_previewError!=null)Padding(padding:const EdgeInsets.all(8),child:Column(mainAxisSize:MainAxisSize.min,children:[
        Text(_previewError!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
        TextButton.icon(onPressed:_busy?null:_retryPreview,icon:const Icon(Icons.refresh),label:const Text('Retry preview')),
      ])),
      Expanded(child:ColoredBox(color:Theme.of(context).colorScheme.surfaceContainerHighest,
        child:frame==null
          ?Center(child:_previewLoading?const CircularProgressIndicator():const Text('PDF preview unavailable. You can still save the generated PDF.'))
          :InteractiveViewer(key:ValueKey(identityHashCode(frame.png)),minScale:1,maxScale:4,
            child:Center(child:Image.memory(frame.png,fit:BoxFit.contain,gaplessPlayback:true,
              errorBuilder:(_,error,stack)=>const Text('Could not display the rendered page. Retry preview.')))))),
    ]);
  }
  Future<void> _save() async {
    if(_printing||_saving||_regenerating)return;
    setState(() => _saving = true);
    try {
      await widget.beforeExport?.call();
      if(!mounted)return;
      final path = await FilePicker.platform.saveFile(
        dialogTitle: 'Save generated PDF',
        fileName: widget.name.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_') + '.pdf',
        bytes: _bytes,
      );
      if (mounted && path != null) {setState(()=>_paperExported=true);_message('PDF saved.');}
    } catch (e) {
      if (mounted) _message('Could not save PDF: $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _finishPaper()async{
    final confirm=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Complete examination paper?'),
      content:Text(_paperExported?'The PDF was saved or sent to the printer. Completing clears temporary questions.':'Save the PDF or complete printing first. Continuing now permanently discards temporary questions.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Keep editing')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Complete & clear'))]));
    if(confirm==true&&mounted)Navigator.pop(context,true);
  }

  void _message(String text) => ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(text)));

  Future<void> _printAndroid() async {
    if(_busy||_pages==0)return;
    setState((){_printing=true;_error=null;});
    try{
      await widget.beforeExport?.call();
      if(!mounted)return;
      await _androidPrint.invokeMethod<void>('printPdf',{'bytes':_bytes,'name':widget.name,'pages':_pages,'landscape':_landscape,if(widget.idCardLayout!=null)'idCardLayout':widget.idCardLayout,if(widget.idCardLayout!=null)'idCardFlip':widget.idCardFlip});
      if(mounted)_message('Android print dialog opened.');
    }catch(e){
      if(mounted)setState(()=>_error='Could not open Android printing: $e');
    }finally{if(mounted)setState(()=>_printing=false);}
  }

  Future<void> _print() async {
    if (_busy || _loading || _printer == null || _pages == 0) return;
    final bytes=_bytes;
    final copies = int.tryParse(_copies.text);
    final first = _all ? 1 : int.tryParse(_from.text);
    final last = _all ? _pages : int.tryParse(_to.text);
    if (copies == null || copies < 1 || copies > 20 ||
        first == null || last == null || first < 1 || last > _pages || first > last) {
      _message('Enter a valid page range and 1–20 copies.');
      return;
    }
    if(widget.idCardLayout!=null&&(first.isEven||last.isOdd)){
      _message('Select complete front/back pairs (odd first page, even last page).');return;
    }
    setState(() { _printing = true; _error = null; _progress = 'Preparing print job…'; });
    bool started = false;
    try {
      await widget.beforeExport?.call();
      if(!mounted)throw StateError('Print cancelled because the preview closed.');
      await _channel.invokeMethod<void>('begin', {'printer': _printer!, 'name': widget.name, 'landscape': _landscape,if(widget.idCardLayout!=null)'idCardLayout':widget.idCardLayout,if(widget.idCardLayout!=null)'idCardFlip':widget.idCardFlip});
      started = true;
      final total = (last - first + 1) * copies;
      var done = 0;
      // For single-page jobs reuse exactly one print-quality raster. Multi-page
      // jobs keep collated order without retaining a whole document in RAM.
      WindowsPdfRaster? singlePageRaster;
      for (var copy = 0; copy < copies; copy++) {
        for (var n = first; n <= last; n++) {
          if (mounted) setState(() => _progress = 'Sending page ' + (done + 1).toString() + ' of ' + total.toString() + '…');
          if(!mounted)throw StateError('Print cancelled because the preview closed.');
          final image=first==last
            ?(singlePageRaster??=await renderWindowsPdf(bytes,n,dpi:_printDpi))
            :await renderWindowsPdf(bytes,n,dpi:_printDpi);
          if(!mounted)throw StateError('Print cancelled because the preview closed.');
          if(image.page!=n)throw StateError('The PDF page range changed.');
          await _channel.invokeMethod<void>('page',{
            'width':image.width,'height':image.height,'pixels':image.pixels,
            'pointsWidth':image.pointsWidth,'pointsHeight':image.pointsHeight,
          });
          done++;
        }
      }
      await _channel.invokeMethod<void>('finish');
      started = false;
      if (mounted) {setState(()=>_paperExported=true);_message('Print job submitted to $_printer.');}
    } catch (e) {
      if (started) {
        try { await _channel.invokeMethod<void>('abort'); } catch (_) {}
      }
      if (mounted) setState(() => _error = 'Print failed: $e');
    } finally {
      if(mounted)setState((){_printing=false;_progress=null;});
    }
  }

  @override void dispose(){
    _previewAttempt++;
    _previewCache.clear();
    final old=_frame;if(old!=null)_evictPreviewImage(old);
    _copies.dispose();_from.dispose();_to.dispose();
    super.dispose();
  }
  Widget _number(TextEditingController c,String label)=>TextField(controller:c,enabled:!_busy,
    keyboardType:TextInputType.number,inputFormatters:[FilteringTextInputFormatter.digitsOnly],
    decoration:InputDecoration(labelText:label,border:const OutlineInputBorder()));
  Widget _settings()=>ListView(padding:const EdgeInsets.all(20),children:[
    Text('Print settings',style:Theme.of(context).textTheme.titleLarge),
    const SizedBox(height:12),
    Text(_pages==0?(_previewLoading?'Opening PDF…':'PDF ready to save; preview unavailable'):
      _pages.toString()+' pages • '+(widget.idCardLayout=='individual'?'54 × 85.6 mm card': 'A4 '+(_landscape?'landscape':'portrait'))),
    if(widget.idCardLayout!=null)...[
      const SizedBox(height:8),
      Text('Print front/back pairs at actual size (100%). Duplex: flip on ${widget.idCardFlip=='short'?'short':'long'} edge. Do not select Fit to page.'),
      if(widget.idCardLayout=='individual')const Text('For a dedicated card printer, save the card-sized PDF. Windows direct print centers individual cards on A4.'),
      const Text('Print a test sheet first: physical registration depends on printer and paper feed.'),
    ],
    if(widget.rebuildPaper!=null)...[
      const SizedBox(height:16),
      Text('Paper font size',style:Theme.of(context).textTheme.titleMedium),
      DropdownButtonFormField<double>(initialValue:_requestedFontSize,
        decoration:const InputDecoration(labelText:'Question and answer text (pt)',border:OutlineInputBorder()),
        items:[for(var n=8;n<=20;n++)DropdownMenuItem(value:n.toDouble(),child:Text('$n pt'))],
        onChanged:_busy?null:(v){if(v!=null){setState(()=>_requestedFontSize=v);if(v!=_fontSize)unawaited(_requestPreview(rebuild:true));}}),
      const SizedBox(height:8),
      OutlinedButton.icon(onPressed:_busy?null:_retryPreview,icon:const Icon(Icons.refresh),label:const Text('Reload preview')),
      Text('Current PDF: '+_fontSize.toStringAsFixed(0)+' pt. School branding stays fixed.'),
      if(_regenerating)const LinearProgressIndicator(),
    ],
    const SizedBox(height:16),
    if(_android)...[
      const Text('Choose a printer, copies or Save as PDF in Android print service.'),
      const SizedBox(height:12),
      FilledButton.icon(onPressed:_busy||_pages==0?null:_printAndroid,icon:const Icon(Icons.print_outlined),label:const Text('Print')),
    ]else if(!_windows)const Text('Use Save PDF on this device.')
    else...[
      Row(children:[const Expanded(child:Text('Printer')),IconButton(tooltip:'Refresh printers',onPressed:_loading||_printing?null:_loadPrinters,icon:const Icon(Icons.refresh))]),
      if(_loading)const LinearProgressIndicator()
      else if(_printerError!=null)SelectableText(_printerError!)
      else if(_printers.isEmpty)const Text('No direct-print printer found. Add a printer in Windows Settings, then refresh.')
      else DropdownButtonFormField<String>(key:ValueKey(_printer),initialValue:_printer,isExpanded:true,
        decoration:const InputDecoration(border:OutlineInputBorder()),
        items:[for(final p in _printers)DropdownMenuItem(value:p['name'] as String,child:Text(p['name'] as String,overflow:TextOverflow.ellipsis))],
        onChanged:_busy?null:(v)=>setState(()=>_printer=v)),
      const SizedBox(height:16),_number(_copies,'Copies'),
      const SizedBox(height:12),
      SwitchListTile(contentPadding:EdgeInsets.zero,title:const Text('All pages'),value:_all,onChanged:_busy?null:(v)=>setState(()=>_all=v)),
      if(!_all)Row(children:[Expanded(child:_number(_from,'From')),const SizedBox(width:8),Expanded(child:_number(_to,'To'))]),
      const SizedBox(height:16),
      DropdownButtonFormField<int>(initialValue:_printDpi,decoration:const InputDecoration(labelText:'Print quality',border:OutlineInputBorder()),
        items:const [DropdownMenuItem(value:150,child:Text('Fast • 150 dpi')),DropdownMenuItem(value:200,child:Text('Standard • 200 dpi')),DropdownMenuItem(value:300,child:Text('High • 300 dpi'))],
        onChanged:_busy?null:(v){if(v!=null)setState(()=>_printDpi=v);}),
      const SizedBox(height:8),Text(widget.idCardLayout!=null?'Actual size • $_printDpi dpi':'Fit to printable area • $_printDpi dpi'),const SizedBox(height:12),
      FilledButton.icon(onPressed:_loading||_busy||_printer==null||_pages==0?null:_print,icon:const Icon(Icons.print_outlined),label:const Text('Print')),
    ],
    if(_progress!=null)...[const SizedBox(height:16),const LinearProgressIndicator(),Text(_progress!)],
    if(_error!=null)...[const SizedBox(height:12),SelectableText(_error!,style:TextStyle(color:Theme.of(context).colorScheme.error))],
  ]);
  @override Widget build(BuildContext context)=>PopScope(
    canPop:!_printing&&!_saving,
    child:Scaffold(appBar:AppBar(title:const Text('Print wizard'),actions:[
      TextButton.icon(onPressed:_saving||_printing||_regenerating?null:_save,icon:const Icon(Icons.download_outlined),label:const Text('Save PDF')),
      if(widget.finishPaper)TextButton(onPressed:_busy||_pages==0?null:_finishPaper,child:const Text('Complete paper')),
      const SizedBox(width:8),
    ]),body:LayoutBuilder(builder:(context,constraints){
      final wide=constraints.maxWidth>=720;
      return Flex(direction:wide?Axis.horizontal:Axis.vertical,children:[
        Expanded(key:const ValueKey('pdf-preview-slot'),child:_preview()),
        SizedBox(width:wide?1:null,height:wide?null:1,child:wide?const VerticalDivider(width:1):const Divider(height:1)),
        SizedBox(key:const ValueKey('pdf-settings-slot'),width:wide?320:null,height:wide?null:constraints.maxHeight*.43,child:_settings()),
      ]);
    })),
  );
}
