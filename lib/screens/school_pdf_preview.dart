import 'dart:typed_data';
import 'dart:collection';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'dart:ui' as ui;
import 'package:pdfrx/pdfrx.dart';

/// Encoded preview page, independent of the native PDF document lifetime.
class SchoolPdfPreviewPage {
  const SchoolPdfPreviewPage({required this.png,required this.page,required this.count,required this.landscape});
  final Uint8List png;
  final int page,count;
  final bool landscape;
}
typedef SchoolPdfPreviewLoader=Future<SchoolPdfPreviewPage> Function(Uint8List bytes,int page);

/// Bounded, wizard-local encoded preview cache. The caller must clear it
/// whenever the PDF bytes change. No generated documents are stored globally.
class SchoolPdfPageCache {
  SchoolPdfPageCache({this.maxPages=3,this.maxBytes=12*1024*1024,this.onEvict})
    :assert(maxPages>0&&maxBytes>0);
  final int maxPages,maxBytes;
  final void Function(SchoolPdfPreviewPage)? onEvict;
  final _pages=LinkedHashMap<int,SchoolPdfPreviewPage>();
  int _bytes=0;
  int get retainedBytes=>_bytes;
  int get length=>_pages.length;
  SchoolPdfPreviewPage? get(int page){
    final frame=_pages.remove(page);
    if(frame!=null)_pages[page]=frame;
    return frame;
  }
  void put(SchoolPdfPreviewPage frame){
    final previous=_pages.remove(frame.page);
    _bytes-=previous?.png.length??0;
    if(previous!=null&&!identical(previous,frame))onEvict?.call(previous);
    if(frame.png.length>maxBytes)return;
    _pages[frame.page]=frame;
    _bytes+=frame.png.length;
    while(_pages.length>maxPages||_bytes>maxBytes){
      final removed=_pages.remove(_pages.keys.first)!;
      _bytes-=removed.png.length;onEvict?.call(removed);
    }
  }
  void clear(){
    for(final frame in _pages.values){onEvict?.call(frame);}
    _pages.clear();_bytes=0;
  }
}


Future<PdfDocument> openSchoolPdf(Uint8List bytes)async{
  await pdfrxFlutterInitialize(dismissPdfiumWasmWarnings:true);
  return PdfDocument.openData(bytes,useProgressiveLoading:false,allowDataOwnershipTransfer:false);
}

/// Only the requested page is rendered. All native resources belong to this
/// operation, not to a viewer widget that may be removed during rendering.
Future<SchoolPdfPreviewPage> loadSchoolPdfPreview(Uint8List bytes,int requestedPage)async{
  if(_nativeWindows){
    final frame=await renderWindowsPdf(bytes,requestedPage);
    return SchoolPdfPreviewPage(png:frame.toBmp(),page:frame.page,count:frame.count,landscape:frame.landscape);
  }
  final document=await openSchoolPdf(bytes);
  try{
    final count=document.pages.length;
    if(count==0)throw StateError('The PDF has no pages.');
    final number=requestedPage.clamp(1,count).toInt();
    final page=document.pages[number-1];
    final scale=1400/(page.width>page.height?page.width:page.height);
    final width=(page.width*scale).round().clamp(1,1400).toInt();
    final height=(page.height*scale).round().clamp(1,1400).toInt();
    final rendered=await page.render(width:width,height:height,fullWidth:width.toDouble(),
      fullHeight:height.toDouble(),backgroundColor:0xffffffff);
    if(rendered==null)throw StateError('Could not render page $number.');
    late final Uint8List pixels;
    final imageWidth=rendered.width,imageHeight=rendered.height;
    try{pixels=Uint8List.fromList(rendered.pixels);}finally{rendered.dispose();}
    final buffer=await ui.ImmutableBuffer.fromUint8List(pixels);
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    ui.Image? image;
    try{
      descriptor=ui.ImageDescriptor.raw(buffer,width:imageWidth,height:imageHeight,pixelFormat:ui.PixelFormat.bgra8888);
      codec=await descriptor.instantiateCodec();
      image=(await codec.getNextFrame()).image;
      final data=await image.toByteData(format:ui.ImageByteFormat.png);
      if(data==null)throw StateError('Could not encode the preview page.');
      return SchoolPdfPreviewPage(png:Uint8List.fromList(data.buffer.asUint8List(data.offsetInBytes,data.lengthInBytes)),
        page:number,count:count,landscape:page.width>page.height);
    }finally{
      image?.dispose();codec?.dispose();descriptor?.dispose();buffer.dispose();
    }
  }finally{await document.dispose();}
}

/// Native Windows page raster, also used by the direct printer.
class WindowsPdfRaster {
  const WindowsPdfRaster({required this.pixels,required this.width,required this.height,required this.page,required this.count,
    required this.pointsWidth,required this.pointsHeight});
  final Uint8List pixels;
  final int width,height,page,count;
  final double pointsWidth,pointsHeight;
  bool get landscape=>pointsWidth>pointsHeight;
  factory WindowsPdfRaster.fromMap(Map<dynamic,dynamic> map){
    final pixels=map['pixels'] as Uint8List;
    final width=map['width'] as int,height=map['height'] as int;
    final page=map['page'] as int,count=map['count'] as int;
    final pw=(map['pointsWidth'] as num).toDouble(),ph=(map['pointsHeight'] as num).toDouble();
    if(width<1||height<1||width>6000||height>6000||pixels.length!=width*height*4||
       count<1||page<1||page>count||!pw.isFinite||!ph.isFinite||pw<=0||ph<=0){
      throw StateError('Invalid Windows PDF raster.');
    }
    return WindowsPdfRaster(pixels:pixels,width:width,height:height,page:page,count:count,pointsWidth:pw,pointsHeight:ph);
  }
  /// Encode as a top-down 32-bit BMP without a native image codec or GPU
  /// readback. BI_RGB ignores the fourth byte, so opaque BGR is preserved.
  Uint8List toBmp(){
    final out=Uint8List(54+pixels.length);
    final header=ByteData.sublistView(out);
    out[0]=0x42;out[1]=0x4d;
    header.setUint32(2,out.length,Endian.little);
    header.setUint32(10,54,Endian.little);
    header.setUint32(14,40,Endian.little);
    header.setInt32(18,width,Endian.little);
    header.setInt32(22,-height,Endian.little);
    header.setUint16(26,1,Endian.little);
    header.setUint16(28,32,Endian.little);
    header.setUint32(34,pixels.length,Endian.little);
    out.setRange(54,out.length,pixels);
    return out;
  }
}
const _windowsRenderer=MethodChannel('suffah/pdf_render');
bool get _nativeWindows=>!kIsWeb&&defaultTargetPlatform==TargetPlatform.windows;

/// Native worker never calls Flutter from its worker thread: the platform
/// channel returns immediately, then Flutter polls for completion.
Future<WindowsPdfRaster> renderWindowsPdf(Uint8List bytes,int page,{int dpi=0})async{
  final id=await _windowsRenderer.invokeMethod<int>('start',{'bytes':bytes,'page':page,'longEdge':1400,'dpi':dpi})
    .timeout(const Duration(seconds:5));
  if(id==null)throw StateError('Windows PDF renderer did not start.');
  final clock=Stopwatch()..start();
  while(clock.elapsed<const Duration(seconds:18)){
    final result=await _windowsRenderer.invokeMapMethod<dynamic,dynamic>('poll',{'id':id})
      .timeout(const Duration(seconds:3));
    if(result!=null)return WindowsPdfRaster.fromMap(result);
    await Future<void>.delayed(const Duration(milliseconds:80));
  }
  throw StateError('Windows PDF rendering did not finish. Retry after the native worker completes.');
}
