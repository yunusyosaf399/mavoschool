import 'package:flutter/services.dart';

/// Public bundled fonts/logo only. Never cache generated PDFs or student data.
class SchoolPrintAssets {
  SchoolPrintAssets._();
  static final _pending=<String,Future<ByteData>>{};
  static Future<ByteData> load(String path)async{
    // Bounded fixed allowlist prevents accidental caching of private content.
    if(!const {
      'assets/fonts/NotoSans-Regular.ttf',
      'assets/fonts/NotoSans-Bold.ttf',
      'assets/fonts/NotoSansArabic-Regular.ttf',
      'assets/fonts/NotoSansMath-Regular.ttf',
      'assets/fonts/NotoNastaliqUrdu-Regular.ttf',
      'assets/fonts/NotoNastaliqUrdu-Bold.ttf',
      'assets/fonts/Allura-Regular.ttf',
      'assets/icon/app_icon.png',
    }.contains(path))throw ArgumentError('Unsupported print asset');
    final pending=_pending.putIfAbsent(path,()=>rootBundle.load(path));
    try{return await pending;}
    catch(_){if(identical(_pending[path],pending))_pending.remove(path);rethrow;}
  }
  static Future<({ByteData regular,ByteData bold,ByteData arabic,ByteData icon})> standard()async{
    final assets=await Future.wait([
      load('assets/fonts/NotoSans-Regular.ttf'),
      load('assets/fonts/NotoSans-Bold.ttf'),
      load('assets/fonts/NotoSansArabic-Regular.ttf'),
      load('assets/icon/app_icon.png'),
    ]);
    return (regular:assets[0],bold:assets[1],arabic:assets[2],icon:assets[3]);
  }
}
