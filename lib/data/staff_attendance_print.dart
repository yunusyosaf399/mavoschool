import 'dart:typed_data';
import 'package:flutter/foundation.dart' show compute;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'analytics_period.dart';
import 'school_print_assets.dart';
import 'school_print_identity.dart';
import 'staff_attendance_analytics.dart';
import 'staff_repository.dart';

/// Snapshot of the authorized, completed analytics response. A personal
/// report never includes another staff member's figures or the school trend.
class StaffAttendancePrintReport {
  StaffAttendancePrintReport(StaffAttendanceReport report,AnalyticsPeriod period,String category,{
    String? staffId,DateTime? generatedAt,
  }):period=period.label,category=category=='all'?'All staff':staffTypes[category]??category,
      generatedAt=(generatedAt??DateTime.now()).toUtc().add(const Duration(hours:5)).toIso8601String().substring(0,16).replaceFirst('T',' '),
      individual=staffId!=null,
      people=List.unmodifiable(report.staff.where((p)=>staffId==null||p.id==staffId)),
      trend=Map.unmodifiable(staffId==null?report.trend(monthly:period.scope!=AnalyticsScope.month):<String,StaffAttendanceCounts>{}),
      trendLabel=period.scope==AnalyticsScope.month?'Daily attendance breakdown':'Monthly attendance breakdown',
      recordedDates=staffId==null?report.days.length:null {
    if(people.isEmpty||total.marked==0)throw StateError('No saved attendance records to print.');
    if(individual&&people.length!=1)throw StateError('Select one staff member.');
  }
  final String period,category,generatedAt,trendLabel;
  final bool individual;
  final List<StaffAttendancePerson> people;
  final Map<String,StaffAttendanceCounts> trend;
  final int? recordedDates;
  StaffAttendanceCounts get total=>people.fold(const StaffAttendanceCounts(),(sum,p)=>sum+p.counts);
  String get title=>individual?'Individual staff attendance report':'Staff attendance report';
  static String percent(double? rate)=>rate==null?'Not available':'${(rate*100).toStringAsFixed(1)}%';
  List<List<String>> get staffRows=>[
    for(var i=0;i<people.length;i++)[
      '${i+1}',people[i].name,people[i].staffNo.isEmpty?people[i].id:people[i].staffNo,
      staffTypes[people[i].role]??people[i].role,
      ...countCells(people[i].counts),
    ],
  ];
  static List<String> countCells(StaffAttendanceCounts c)=>[
    '${c.present}','${c.absent}','${c.late}','${c.leave}','${c.marked}',percent(c.rate),
  ];
  List<List<String>> get trendRows=>[
    for(final e in trend.entries)[e.key,...countCells(e.value)],
  ];
}
typedef _PrintAssets=({ByteData regular,ByteData bold,ByteData arabic,ByteData icon});

abstract final class StaffAttendancePrint {
  static const _navy=PdfColor.fromInt(0xff193354);
  static const _green=PdfColor.fromInt(0xff237447);
  static const _red=PdfColor.fromInt(0xffa92d32);
  static const _amber=PdfColor.fromInt(0xff9a5d14);
  static const _blue=PdfColor.fromInt(0xff496a9a);
  static Future<Uint8List> build(StaffAttendancePrintReport report,{RegisteredPrintIdentity? branding,Uint8List? registeredLogo})async=>
    compute(_render,(report:report,assets:await SchoolPrintAssets.standard(),branding:branding,registeredLogo:registeredLogo),debugLabel:'staff-attendance-report');

  static pw.Widget _heading(String label)=>pw.Padding(padding:const pw.EdgeInsets.only(top:10,bottom:5),
    child:pw.Text(label,style:pw.TextStyle(fontSize:12,fontWeight:pw.FontWeight.bold,color:_navy)));
  static pw.Widget _table(List<String> headers,List<List<String>> rows,Map<int,pw.TableColumnWidth> widths)=>
    pw.TableHelper.fromTextArray(
      headers:headers,data:rows,columnWidths:widths,
      headerStyle:pw.TextStyle(fontSize:9,color:PdfColors.white,fontWeight:pw.FontWeight.bold),
      headerDecoration:const pw.BoxDecoration(color:_navy),
      cellStyle:const pw.TextStyle(fontSize:9),
      cellPadding:const pw.EdgeInsets.symmetric(horizontal:5,vertical:5),
      cellAlignment:pw.Alignment.centerLeft,
      oddRowDecoration:const pw.BoxDecoration(color:PdfColors.grey100),
      border:pw.TableBorder.all(color:PdfColors.grey300,width:.4),
    );
  static pw.Widget _metric(String label,String value,PdfColor color)=>pw.Expanded(child:pw.Container(
    margin:const pw.EdgeInsets.only(right:5),padding:const pw.EdgeInsets.all(8),
    decoration:pw.BoxDecoration(border:pw.Border.all(color:PdfColors.grey300,width:.6),borderRadius:pw.BorderRadius.circular(4)),
    child:pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[
      pw.Text(label,style:const pw.TextStyle(fontSize:8,color:PdfColors.grey700)),
      pw.SizedBox(height:3),pw.Text(value,style:pw.TextStyle(fontSize:16,fontWeight:pw.FontWeight.bold,color:color)),
    ])));
  static Future<Uint8List> _render(({StaffAttendancePrintReport report,_PrintAssets assets,RegisteredPrintIdentity? branding,Uint8List? registeredLogo}) input)async{
    final r=input.report,a=input.assets,c=r.total,branding=input.branding;
    final doc=pw.Document(title:r.title,author:branding?.name??SchoolPrintIdentity.name,
      theme:pw.ThemeData.withFont(base:pw.Font.ttf(a.regular),bold:pw.Font.ttf(a.bold),fontFallback:[pw.Font.ttf(a.arabic)]));
    final logo=branding==null?pw.MemoryImage(a.icon.buffer.asUint8List(a.icon.offsetInBytes,a.icon.lengthInBytes)):input.registeredLogo==null?null:pw.MemoryImage(input.registeredLogo!);
    doc.addPage(pw.MultiPage(pageFormat:PdfPageFormat.a4.landscape,margin:const pw.EdgeInsets.all(28),maxPages:1000,
      header:(_)=>pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[
        pw.Row(children:[
          if(logo!=null)...[pw.Image(logo,width:44,height:44,fit:pw.BoxFit.contain),pw.SizedBox(width:10)],
          pw.Expanded(child:pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[
            pw.Text(branding?.name??SchoolPrintIdentity.name,style:pw.TextStyle(fontSize:18,fontWeight:pw.FontWeight.bold,color:_navy)),
            pw.Text(branding==null?SchoolPrintIdentity.address+' | '+SchoolPrintIdentity.phones:[branding.address,branding.phones].where((s)=>s.isNotEmpty).join(' | '),style:const pw.TextStyle(fontSize:9)),
            pw.Text(branding?.email??SchoolPrintIdentity.email,style:const pw.TextStyle(fontSize:9)),
          ])),
          pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.end,children:[
            pw.Text(r.title,style:pw.TextStyle(fontSize:14,fontWeight:pw.FontWeight.bold,color:_navy)),
            pw.Text(r.period+' | '+r.category,style:const pw.TextStyle(fontSize:10)),
            pw.Text('Generated: '+r.generatedAt+' PKT',style:const pw.TextStyle(fontSize:8)),
          ]),
        ]),
        pw.Divider(color:_navy),pw.SizedBox(height:4),
      ]),
      footer:(context)=>pw.Column(children:[
        pw.Divider(color:PdfColors.grey300),
        pw.Row(mainAxisAlignment:pw.MainAxisAlignment.spaceBetween,children:[
          pw.Text('Confidential - internal school administration',style:const pw.TextStyle(fontSize:8,color:PdfColors.grey700)),
          pw.Text('Page ${context.pageNumber} of ${context.pagesCount}',style:const pw.TextStyle(fontSize:8)),
        ]),
      ]),
      build:(_)=>[
        if(r.individual)pw.Text(r.people.single.name+' | '+(r.people.single.staffNo.isEmpty?r.people.single.id:r.people.single.staffNo),
          style:pw.TextStyle(fontSize:13,fontWeight:pw.FontWeight.bold,color:_navy))
        else pw.Text('${r.people.length} staff with records | ${r.recordedDates} recorded dates',style:const pw.TextStyle(fontSize:10)),
        pw.SizedBox(height:8),
        pw.Row(children:[
          _metric('Attendance rate',StaffAttendancePrintReport.percent(c.rate),_navy),
          _metric('Present','${c.present}',_green),_metric('Absent','${c.absent}',_red),
          _metric('Late','${c.late}',_amber),_metric('Leave','${c.leave}',_blue),
          _metric('Marked staff-days','${c.marked}',_navy),
        ]),
        pw.SizedBox(height:8),
        pw.Row(children:[
          for(final v in [(c.present,_green),(c.absent,_red),(c.late,_amber),(c.leave,_blue)])
            if(v.$1>0)pw.Expanded(flex:v.$1,child:pw.Container(height:9,color:v.$2)),
        ]),
        _heading('Individual staff summary'),
        _table(['No.','Staff name','Employee no. / ID','Category','Present','Absent','Late','Leave','Marked','Rate'],
          r.staffRows,{0:const pw.FixedColumnWidth(28),1:const pw.FlexColumnWidth(3),2:const pw.FlexColumnWidth(2),3:const pw.FlexColumnWidth(1.7),
            for(var i=4;i<10;i++)i:const pw.FlexColumnWidth(1)}),
        if(r.trend.isNotEmpty)...[
          _heading(r.trendLabel),
          _table(['Date / month','Present','Absent','Late','Leave','Marked','Rate'],r.trendRows,
            {0:const pw.FlexColumnWidth(2),for(var i=1;i<7;i++)i:const pw.FlexColumnWidth(1)}),
        ],
        _heading('Reporting basis'),
        pw.Text('Attendance rate = (present + late) / all marked staff-days, including recorded leave. Missing and unmarked entries are excluded. This report reflects saved attendance only; it is not a payroll calculation.',
          style:const pw.TextStyle(fontSize:9)),
        if(r.individual)pw.Text('Individual totals only. Daily breakdown is not available in the individual summary.',style:const pw.TextStyle(fontSize:9)),
        pw.SizedBox(height:28),
        pw.Row(mainAxisAlignment:pw.MainAxisAlignment.spaceBetween,children:[
          pw.Text('Prepared by: __________________________',style:const pw.TextStyle(fontSize:10)),
          pw.Text('Principal / Owner: __________________________',style:const pw.TextStyle(fontSize:10)),
        ]),
      ],
    ));
    return doc.save();
  }
}
