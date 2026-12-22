import 'dart:typed_data';
import 'school_print_assets.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'syllabus_repository.dart';
import 'examination_repository.dart';
import 'academic_timetable_repository.dart';
import 'timetable_matrix.dart';
import 'school_print_identity.dart';
import 'search_report_repository.dart';

typedef _AcademicPrintAssets=({ByteData regular,ByteData bold,ByteData arabic,ByteData icon});

class AcademicPrintDocuments{
  static const navy=PdfColor.fromInt(0xff193354);
  static (pw.Document,pw.MemoryImage) _setup(_AcademicPrintAssets assets){
    final (regular:regular,bold:bold,arabic:arabic,icon:icon)=assets;
    final doc=pw.Document(theme:pw.ThemeData.withFont(base:pw.Font.ttf(regular),bold:pw.Font.ttf(bold),
      fontFallback:[pw.Font.ttf(arabic)]));
    final logo=pw.MemoryImage(icon.buffer.asUint8List(icon.offsetInBytes,icon.lengthInBytes));
    return (doc,logo);
  }
  static pw.Widget _header(pw.MemoryImage? logo,String title,String subtitle,{RegisteredPrintIdentity? branding})=>pw.Column(
    crossAxisAlignment:pw.CrossAxisAlignment.start,children:[
      pw.Row(children:[if(logo!=null)...[pw.Image(logo,width:42,height:42,fit:pw.BoxFit.contain),pw.SizedBox(width:10)],
        pw.Expanded(child:pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[
          pw.Text(branding?.name??'Suffah High School',style:pw.TextStyle(color:navy,fontSize:18,fontWeight:pw.FontWeight.bold)),
          pw.Text(title,style:pw.TextStyle(fontSize:13,fontWeight:pw.FontWeight.bold)),
          pw.Text(subtitle,style:const pw.TextStyle(fontSize:9)),
        ]))]),
      pw.Divider(color:navy),pw.SizedBox(height:6),
    ]);
  static pw.Widget _footer(pw.Context c)=>pw.Align(alignment:pw.Alignment.centerRight,child:pw.Text(
    'Page '+c.pageNumber.toString()+' of '+c.pagesCount.toString(),style:const pw.TextStyle(fontSize:8)));

  /// Landscape class/period matrix, using exactly the authorized rows
  /// from the caller. Wide schedules are split into consecutive slot bands,
  /// repeating the class column only for unusually wide schedules.
  static Future<Uint8List> timetable(List<SyllabusData> periods,SyllabusData year,{
    Map<String,String> teacherNames=const {},String scope='',bool groupByClass=true,TimetableSchedule schedule=TimetableSchedule.legacy,RegisteredPrintIdentity? branding,Uint8List? registeredLogo,
  })async{
    if(periods.isEmpty)throw ArgumentError('No published timetable periods to print.');
    return compute(_renderTimetable,(periods:periods,year:year,teacherNames:teacherNames,scope:scope,schedule:schedule,assets:await SchoolPrintAssets.standard(),branding:branding,registeredLogo:registeredLogo),debugLabel:'school-timetable');
  }
  static Future<Uint8List> _renderTimetable(({List<SyllabusData> periods,SyllabusData year,Map<String,String> teacherNames,String scope,TimetableSchedule schedule,_AcademicPrintAssets assets,RegisteredPrintIdentity? branding,Uint8List? registeredLogo}) input)async{
    final (periods:periods,year:year,teacherNames:teacherNames,scope:scope,schedule:schedule,assets:assets,branding:branding,registeredLogo:registeredLogo)=input;
    final setup=_setup(assets),doc=setup.$1,logo=branding==null?setup.$2:registeredLogo==null?null:pw.MemoryImage(registeredLogo);
    // The Friday cutoff is annotated in the repeating daily grid instead
    // of printing a second copy of the same timetable.
    final days=schedule.daily?<int>[0]:TimetableMatrix.days(periods,schedule);
    const perBand=12;
    for(final day in days){
      final matrix=TimetableMatrix(periods,schedule,day:day);
      if(matrix.slots.isEmpty)continue;
      final bands=(matrix.slots.length/perBand).ceil();
      for(var offset=0;offset<matrix.slots.length;offset+=perBand){
        final slots=matrix.slots.skip(offset).take(perBand).toList();
        final band=offset~/perBand+1;
        String subjectAndTeacher(SyllabusData p){
          final staffId=syllabusText(p['staffId']);
          return syllabusText(p['subject'])+'\n'+(teacherNames[staffId]??staffId)+
            (day==0&&schedule.days.contains(5)&&!schedule.actualDays(p).contains(5)?' *':'');
        }
        final cellSize=slots.length>=10?6.5:slots.length>=8?7.0:8.0;
        doc.addPage(pw.MultiPage(pageFormat:PdfPageFormat.a4.landscape,margin:const pw.EdgeInsets.all(15),maxPages:100,
          header:(_)=>pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[
            pw.Row(crossAxisAlignment:pw.CrossAxisAlignment.center,children:[
              if(logo!=null)...[pw.Image(logo,width:34,height:34,fit:pw.BoxFit.contain),pw.SizedBox(width:8)],
              pw.Expanded(child:pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[
                pw.Text(branding?.name??SchoolPrintIdentity.name,style:pw.TextStyle(fontSize:15,fontWeight:pw.FontWeight.bold,color:navy)),
                pw.Text(branding==null?SchoolPrintIdentity.address+'  |  '+SchoolPrintIdentity.phones:[branding.address,branding.phones].where((s)=>s.isNotEmpty).join(' | '),style:const pw.TextStyle(fontSize:8)),
                pw.Text(branding?.email??SchoolPrintIdentity.email,style:const pw.TextStyle(fontSize:8)),
              ])),
              pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.end,children:[
                pw.Text(schedule.label,style:pw.TextStyle(fontSize:12,fontWeight:pw.FontWeight.bold,color:navy)),
                pw.Text(syllabusText(year['title']),style:const pw.TextStyle(fontSize:9)),
                pw.Text(schedule.status=='active'?'Active schedule':'Archived schedule',style:const pw.TextStyle(fontSize:9)),
              ]),
            ]),
            pw.Divider(color:navy),
            pw.Text(TimetableMatrix.dayLabel(day)+(scope.isNotEmpty?' · '+scope:'')+(bands>1?' · Slot group $band of $bands':''),style:pw.TextStyle(fontSize:10,fontWeight:pw.FontWeight.bold,color:navy)),
            if(schedule.daily)pw.Text('Repeats: '+schedule.recurrence,style:const pw.TextStyle(fontSize:9)),
            pw.SizedBox(height:4),
          ]),footer:_footer,
          build:(_)=>[
            pw.TableHelper.fromTextArray(
              headers:['Class\nSection',for(var i=0;i<slots.length;i++)TimetableMatrix.slotLabel(slots[i])+'\nSlot '+(offset+i+1).toString()],
              data:[for(final klass in matrix.classes)[klass.value,for(final slot in slots)
                matrix.cell(klass.key,slot).isEmpty?'—':matrix.cell(klass.key,slot).map(subjectAndTeacher).join('\n\n')]],
              columnWidths:{0:const pw.FixedColumnWidth(64),for(var i=1;i<=slots.length;i++)i:const pw.FlexColumnWidth()},
              headerStyle:pw.TextStyle(color:PdfColors.white,fontWeight:pw.FontWeight.bold,fontSize:cellSize),
              headerDecoration:const pw.BoxDecoration(color:navy),
              cellStyle:pw.TextStyle(fontSize:cellSize),
              cellPadding:const pw.EdgeInsets.symmetric(horizontal:2,vertical:3),
              oddRowDecoration:const pw.BoxDecoration(color:PdfColors.grey100),
              border:pw.TableBorder.all(color:PdfColors.grey400,width:.5),
            ),
            pw.SizedBox(height:8),
            pw.Text('—  No published period in this time range. All times are Pakistan school time.',style:const pw.TextStyle(fontSize:9)),
            if(schedule.daily&&day==0&&schedule.days.contains(5)&&schedule.fridayEnd>0)
              pw.Text('* Not on Friday. Friday closes at '+timetableClock(schedule.fridayEnd)+'.',style:const pw.TextStyle(fontSize:8)),
          ]));
      }
    }
    return doc.save();
  }

  static Future<Uint8List> searchReport(SearchReport report)async{
    if(!report.printable||report.rows.isEmpty)throw StateError('No report records to print.');
    return compute(_renderSearchReport,(report:report,assets:await SchoolPrintAssets.standard()),debugLabel:'school-report');
  }
  static Future<Uint8List> _renderSearchReport(({SearchReport report,_AcademicPrintAssets assets}) input)async{
    final report=input.report;
    final setup=_setup(input.assets),doc=setup.$1,logo=setup.$2;
    // Keep reports paginated instead of imposing an unreadable single sheet.
    doc.addPage(pw.MultiPage(pageFormat:PdfPageFormat.a4.landscape,margin:const pw.EdgeInsets.all(24),maxPages:1000,
      header:(_)=>pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[
        _header(logo,report.title,report.subtitle),
        pw.Text(SchoolPrintIdentity.address+' · '+SchoolPrintIdentity.phones+' · '+SchoolPrintIdentity.email,style:const pw.TextStyle(fontSize:8)),
        pw.SizedBox(height:6),
      ]),footer:_footer,
      build:(_)=>[
        pw.Text(report.metrics.entries.map((e)=>e.key+': '+e.value).join('   |   '),style:pw.TextStyle(fontSize:10,fontWeight:pw.FontWeight.bold)),
        pw.SizedBox(height:8),
        pw.TableHelper.fromTextArray(headers:report.columns,data:report.rows,
          headerStyle:pw.TextStyle(color:PdfColors.white,fontWeight:pw.FontWeight.bold,fontSize:9),
          headerDecoration:const pw.BoxDecoration(color:navy),cellStyle:const pw.TextStyle(fontSize:8),
          cellPadding:const pw.EdgeInsets.all(4),oddRowDecoration:const pw.BoxDecoration(color:PdfColors.grey100)),
        pw.SizedBox(height:8),pw.Text(report.note,style:const pw.TextStyle(fontSize:8)),
      ]));
    return doc.save();
  }

  static Future<Uint8List> syllabus(SyllabusData plan,SyllabusData year,{RegisteredPrintIdentity? branding,Uint8List? registeredLogo})async{
    return compute(_renderSyllabus,(plan:plan,year:year,assets:await SchoolPrintAssets.standard(),branding:branding,registeredLogo:registeredLogo),debugLabel:'school-syllabus');
  }
  static Future<Uint8List> _renderSyllabus(({SyllabusData plan,SyllabusData year,_AcademicPrintAssets assets,RegisteredPrintIdentity? branding,Uint8List? registeredLogo}) input)async{
    final plan=input.plan,year=input.year;
    final setup=_setup(input.assets),doc=setup.$1,logo=input.branding==null?setup.$2:input.registeredLogo==null?null:pw.MemoryImage(input.registeredLogo!);
    final topics=syllabusRows(plan['topics']);
    final subtitle=syllabusText(plan['className'])+' | '+syllabusText(year['title'])+' | '+(plan['published']==true?'Published':'Draft');
    doc.addPage(pw.MultiPage(pageFormat:PdfPageFormat.a4,margin:const pw.EdgeInsets.all(32),maxPages:200,
      header:(_)=>_header(logo,syllabusText(plan['subject'])+' syllabus',subtitle,branding:input.branding),footer:_footer,
      build:(_)=>[
        if(syllabusText(plan['book']).isNotEmpty)pw.Padding(padding:const pw.EdgeInsets.only(bottom:10),
          child:pw.Text('Textbook: '+syllabusText(plan['book']))),
        for(var i=0;i<topics.length;i++)pw.Container(padding:const pw.EdgeInsets.symmetric(vertical:7),
          decoration:const pw.BoxDecoration(border:pw.Border(bottom:pw.BorderSide(color:PdfColors.grey300))),
          child:pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[
            pw.Text((i+1).toString()+'. '+syllabusText(topics[i]['chapter'])+' — '+syllabusText(topics[i]['topic']),
              style:pw.TextStyle(fontWeight:pw.FontWeight.bold,fontSize:11)),
            pw.Text([syllabusText(topics[i]['term']),if(syllabusText(topics[i]['due']).isNotEmpty)'Due '+syllabusText(topics[i]['due']),
              syllabusText(topics[i]['periods'])+' periods',if(syllabusText(topics[i]['pages']).isNotEmpty)'Pages '+syllabusText(topics[i]['pages'])].where((v)=>v.isNotEmpty).join(' | '),
              style:const pw.TextStyle(fontSize:9)),
            if(syllabusText(topics[i]['objective']).isNotEmpty)pw.Text(syllabusText(topics[i]['objective']),style:const pw.TextStyle(fontSize:9)),
          ])),
      ]));
    return doc.save();
  }
  static Future<Uint8List> dateSheet(List<SyllabusData> papers,{RegisteredPrintIdentity? branding,Uint8List? registeredLogo})async{
    if(papers.isEmpty)throw ArgumentError('No published papers to print.');
    return compute(_renderDateSheet,(papers:papers,assets:await SchoolPrintAssets.standard(),branding:branding,registeredLogo:registeredLogo),debugLabel:'school-date-sheet');
  }
  static Future<Uint8List> _renderDateSheet(({List<SyllabusData> papers,_AcademicPrintAssets assets,RegisteredPrintIdentity? branding,Uint8List? registeredLogo}) input)async{
    final papers=input.papers;
    final setup=_setup(input.assets),doc=setup.$1,logo=input.branding==null?setup.$2:input.registeredLogo==null?null:pw.MemoryImage(input.registeredLogo!);
    final sorted=[...papers]..sort((a,b){
      final klass=syllabusText(a['className']??a['classId']).compareTo(syllabusText(b['className']??b['classId']));
      return klass!=0?klass:syllabusText(a['examDate']).compareTo(syllabusText(b['examDate']));
    });
    final title=syllabusText(sorted.first['sessionTitle']??sorted.first['title']);
    final groups=<String,List<SyllabusData>>{};
    for(final paper in sorted){groups.putIfAbsent(syllabusText(paper['className']??paper['classId']),()=>[]).add(paper);}
    for(final group in groups.entries){
      final range=scheduledExamDates(group.value.map((p)=>syllabusText(p['examDate'])));
      doc.addPage(pw.MultiPage(pageFormat:PdfPageFormat.a4,margin:const pw.EdgeInsets.all(32),maxPages:100,
        header:(_)=>_header(logo,title,group.key+' | '+(range==null?'Date sheet':range.$1+' – '+range.$2),branding:input.branding),
        footer:_footer,build:(_)=>[
          pw.TableHelper.fromTextArray(
            headers:['Date','Subject / Paper','Time (PKT)','Marks'],
            data:[for(final p in group.value)[syllabusText(p['examDate']),syllabusText(p['subject'])+' / '+syllabusText(p['paperType']),
              examTiming(p),syllabusText(p['maxMarks'])]],
            headerStyle:pw.TextStyle(color:PdfColors.white,fontWeight:pw.FontWeight.bold,fontSize:10),
            headerDecoration:const pw.BoxDecoration(color:navy),
            cellStyle:const pw.TextStyle(fontSize:10),
            cellPadding:const pw.EdgeInsets.all(7),
          ),
          pw.SizedBox(height:12),pw.Text('Dates and times are based on the published timetable. Check the latest school notice for any rescheduling.',style:const pw.TextStyle(fontSize:9)),
        ]));
    }
    return doc.save();
  }
}
