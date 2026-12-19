import 'dart:convert';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:xml/xml.dart';
import 'syllabus_repository.dart';
import 'school_backup_repository.dart';

/// Read a plain OOXML topic sheet, not formulas, macros or external links.
List<SyllabusData> parseSyllabusWorkbook(Uint8List bytes,SyllabusData year){
  if(bytes.isEmpty||bytes.length>2*1024*1024)throw FormatException('Choose an XLSX file up to 2 MB.');
  final archive=ZipDecoder().decodeBytes(bytes);
  if(archive.files.length>200||archive.files.fold<int>(0,(n,f)=>n+f.size)>12*1024*1024)throw FormatException('Workbook is too large.');
  XmlDocument? read(String name){
    final f=archive.findFile(name);
    if(f==null)return null;
    final text=utf8.decode(f.content);
    if(text.contains('<!DOCTYPE')||text.contains('<!ENTITY'))throw FormatException('Unsupported XML declarations.');
    return XmlDocument.parse(text);
  }
  final shared=read('xl/sharedStrings.xml')?.findAllElements('si').map((e)=>e.findAllElements('t').map((t)=>t.innerText).join()).toList()??[];
  final sheet=read('xl/worksheets/sheet1.xml');
  if(sheet==null)throw FormatException('The first worksheet must contain syllabus topics.');
  final rows=<Map<int,String>>[];
  int column(String cell){
    final label=RegExp(r'^[A-Z]+').stringMatch(cell)??'';
    int n=0;for(final ch in label.codeUnits){n=n*26+ch-64;}return n-1;
  }
  for(final row in sheet.findAllElements('row')){
    final values=<int,String>{};
    for(final cell in row.findElements('c')){
      if(cell.findElements('f').isNotEmpty)throw FormatException('Formula cells are not supported. Paste values first.');
      final i=column(cell.getAttribute('r')??'');
      if(i<0||i>100)continue;
      final type=cell.getAttribute('t'),raw=cell.findElements('v').firstOrNull?.innerText??'';
      if(type=='s'){
        final index=int.tryParse(raw);
        if(index==null||index<0||index>=shared.length)throw FormatException('Invalid shared text.');
        values[i]=shared[index].trim();
      }else if(type=='inlineStr'){values[i]=cell.findAllElements('t').map((t)=>t.innerText).join().trim();}
      else{values[i]=raw.trim();}
    }
    if(values.values.any((v)=>v.isNotEmpty))rows.add(values);
    if(rows.length>101)throw FormatException('Import at most 100 topics.');
  }
  if(rows.length<2)throw FormatException('Add a header row and at least one topic.');
  final header={for(final e in rows.first.entries)e.value.toLowerCase():e.key};
  if(!['chapter','topic','periods'].every(header.containsKey))throw FormatException('Required columns: chapter, topic, periods. Optional: pages, objective, term, due.');
  final result=<SyllabusData>[];
  for(var i=1;i<rows.length;i++){
    String v(String name)=>rows[i][header[name]]??'';
    final n=int.tryParse(v('periods')),due=v('due'),term=v('term');
    final date=DateTime.tryParse(due);
    if(v('chapter').isEmpty||v('topic').isEmpty||n==null||n<1||n>300||
      ['chapter','topic','pages','objective'].any((k)=>v(k).length>500)||
      (term.isNotEmpty&&!(year['terms'] as List? ?? []).contains(term))||
      (due.isNotEmpty&&(date==null||syllabusDate(date)!=due||due.compareTo(syllabusText(year['start']))<0||due.compareTo(syllabusText(year['end']))>0))){
      throw FormatException('Invalid topic in data row '+(i+1).toString()+'. Use 1–300 periods, a configured term and a text date YYYY-MM-DD within this year.');
    }
    result.add({'chapter':v('chapter'),'topic':v('topic'),'periods':n,'pages':v('pages'),'objective':v('objective'),'term':term,'due':due});
  }
  return result;
}
Uint8List syllabusImportTemplate()=>buildSchoolBackup([
  const BackupDocument('topics/example',{'chapter':'Unit 1','topic':'Example topic','periods':5,'pages':'1-5','objective':'Learning objective','term':'','due':''})
],'xlsx');
