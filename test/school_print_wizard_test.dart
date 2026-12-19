import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/screens/school_pdf_preview.dart';
import 'package:suffah_high_school/screens/school_print_wizard.dart';

final _png=base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jr6sAAAAASUVORK5CYII=');
SchoolPdfPreviewPage _frame(int page)=>SchoolPdfPreviewPage(png:_png,page:page,count:2,landscape:false);
void main(){
  testWidgets('font selection regenerates; failed render preserves last successful PDF and can retry',(tester)async{
    tester.view.physicalSize=const Size(1280,800);
    tester.view.devicePixelRatio=1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final initial=Uint8List.fromList([11]);
    Completer<SchoolPdfPreviewPage>? pending;
    var updated=11.0;
    var builds=0;
    await tester.pumpWidget(MaterialApp(home:SchoolPrintWizard(
      bytes:initial,name:'Test paper',
      rebuildPaper:(size)async{builds++;return Uint8List.fromList([size.toInt()]);},
      onPaperFontSizeChanged:(size)=>updated=size,
      previewLoader:(bytes,page)async{
        if(bytes.first==11)return _frame(page);
        pending=Completer<SchoolPdfPreviewPage>();
        return pending!.future;
      },
    )));
    await tester.pumpAndSettle();
    expect(find.text('Page 1 of 2'),findsOneWidget);
    expect(find.text('Current PDF: 11 pt. School branding stays fixed.'),findsOneWidget);
    await tester.tap(find.byType(DropdownButtonFormField<double>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('9 pt').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds:400));
    expect(builds,1);
    expect(find.text('Regenerating paper…'),findsOneWidget);
    expect(find.text('Page 1 of 2'),findsOneWidget);
    pending!.completeError(StateError('Simulated render failure'));
    await tester.pumpAndSettle();
    expect(updated,11);
    expect(find.text('Current PDF: 11 pt. School branding stays fixed.'),findsOneWidget);
    expect(find.textContaining('Could not open the preview'),findsOneWidget);
    await tester.tap(find.widgetWithText(OutlinedButton,'Reload preview'));
    await tester.pump();
    expect(builds,2);
    pending!.complete(_frame(1));
    await tester.pumpAndSettle();
    expect(updated,9);
    expect(find.text('Current PDF: 9 pt. School branding stays fixed.'),findsOneWidget);
    expect(tester.takeException(),isNull);
  });
  testWidgets('initial loading times out, retry succeeds, and stale work cannot update a closed route',(tester)async{
    tester.view.physicalSize=const Size(1280,800);
    tester.view.devicePixelRatio=1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final requests=<Completer<SchoolPdfPreviewPage>>[];
    await tester.pumpWidget(MaterialApp(home:Builder(builder:(context)=>Scaffold(body:TextButton(
      onPressed:()=>Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>SchoolPrintWizard(
        bytes:Uint8List.fromList([11]),name:'Paper',
        previewLoader:(bytes,page){final c=Completer<SchoolPdfPreviewPage>();requests.add(c);return c.future;},
      ))),child:const Text('Open print'),
    )))));
    await tester.tap(find.text('Open print'));await tester.pump();await tester.pump(const Duration(milliseconds:400));
    expect(requests.length,1);
    await tester.pump(const Duration(seconds:21));await tester.pump();
    expect(find.textContaining('Preview timed out'),findsOneWidget);
    await tester.tap(find.text('Retry preview'));
    await tester.pump();
    expect(requests.length,2);
    requests[1].complete(_frame(1));await tester.pumpAndSettle();
    expect(find.text('Page 1 of 2'),findsOneWidget);
    requests[0].complete(_frame(2));await tester.pumpAndSettle();
    expect(find.text('Page 1 of 2'),findsOneWidget);
    await tester.tap(find.byTooltip('Next PDF page'));await tester.pump();
    expect(requests.length,3);
    await tester.tap(find.byTooltip('Back'));await tester.pumpAndSettle();
    expect(find.text('Open print'),findsOneWidget);
    requests[2].complete(_frame(2));await tester.pumpAndSettle();
    expect(tester.takeException(),isNull);
  });
  testWidgets('recent preview navigation reuses pages, explicit reload renders again',(tester)async{
    tester.view.physicalSize=const Size(1280,800);
    tester.view.devicePixelRatio=1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final calls=<int>[];
    await tester.pumpWidget(MaterialApp(home:SchoolPrintWizard(
      bytes:Uint8List.fromList([11]),name:'Preview cache',
      previewLoader:(bytes,page)async{calls.add(page);return _frame(page);},
    )));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Next PDF page'));await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Previous PDF page'));await tester.pumpAndSettle();
    expect(calls,[1,2]);
    expect(find.text('Page 1 of 2'),findsOneWidget);
    await tester.tap(find.byTooltip('Retry PDF preview'));await tester.pumpAndSettle();
    expect(calls,[1,2,1]);
  });
  test('preview cache bounds count and bytes, evicts LRU and clears on rebuild',(){
    final cache=SchoolPdfPageCache(maxPages:2,maxBytes:8);
    SchoolPdfPreviewPage frame(int page,int size)=>SchoolPdfPreviewPage(
      png:Uint8List(size),page:page,count:5,landscape:false);
    cache.put(frame(1,3));cache.put(frame(2,3));
    expect(cache.get(1)?.page,1);
    cache.put(frame(3,3));
    expect(cache.get(2),isNull);expect(cache.length,2);expect(cache.retainedBytes,6);
    cache.put(frame(4,7));expect(cache.length,1);expect(cache.retainedBytes,7);
    cache.put(frame(5,9));expect(cache.get(5),isNull);expect(cache.retainedBytes,7);
    cache.clear();expect(cache.length,0);expect(cache.retainedBytes,0);
  });
  test('Windows raster validates data and encodes a top-down BMP',(){
    final pixels=Uint8List.fromList([0,0,0,255,255,255,255,255]);
    final raster=WindowsPdfRaster.fromMap({
      'pixels':pixels,'width':1,'height':2,'page':1,'count':2,
      'pointsWidth':10.0,'pointsHeight':20.0,
    });
    final bmp=raster.toBmp(),header=ByteData.sublistView(bmp);
    expect(bmp.take(2),[0x42,0x4d]);
    expect(header.getUint32(2,Endian.little),bmp.length);
    expect(header.getInt32(18,Endian.little),1);
    expect(header.getInt32(22,Endian.little),-2);
    expect(bmp.sublist(54),pixels);
    expect(raster.landscape,isFalse);
    expect(()=>WindowsPdfRaster.fromMap({
      'pixels':pixels,'width':9,'height':2,'page':1,'count':2,
      'pointsWidth':10.0,'pointsHeight':20.0,
    }),throwsStateError);
  });
  testWidgets('Windows preview calls native renderer rather than pdfrx',(tester)async{
    debugDefaultTargetPlatformOverride=TargetPlatform.windows;
    addTearDown(()=>debugDefaultTargetPlatformOverride=null);
    const channel=MethodChannel('suffah/pdf_render');
    final messenger=TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls=<String>[];
    messenger.setMockMethodCallHandler(channel,(call)async{
      calls.add(call.method);
      if(call.method=='start'){
        expect(call.arguments['page'],1);
        return 1;
      }
      return {'pixels':Uint8List.fromList([0,0,0,255]),'width':1,'height':1,
        'page':1,'count':2,'pointsWidth':10.0,'pointsHeight':20.0};
    });
    addTearDown(()=>messenger.setMockMethodCallHandler(channel,null));
    final frame=await loadSchoolPdfPreview(Uint8List.fromList([1]),1);
    expect(calls,['start','poll']);
    expect(frame.count,2);
    expect(frame.png.take(2),[0x42,0x4d]);
    debugDefaultTargetPlatformOverride=null;
  });

}
