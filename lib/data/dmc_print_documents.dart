import 'dart:typed_data';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart' show compute;
import 'school_print_assets.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'grade_policy.dart';
import 'school_print_identity.dart';
import 'authorization_storage.dart';

class DmcPrintDocuments{
  static const navy=PdfColor.fromInt(0xff193354);
  static const gold=PdfColor.fromInt(0xffa47a32);
  // Mirrored vector filigree: crisp at every print resolution.
  static pw.Widget _corner(bool right,bool bottom){
    final transform='translate(${right?100:0} ${bottom?100:0}) scale(${right?-1:1} ${bottom?-1:1})';
    return pw.SvgImage(width:47,height:47,svg:'''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">
      <g transform="$transform">
        <path d="M3 96 V3 H96 L84 12 H22 L12 22 V84 Z" fill="#193354"/>
        <path d="M7 87 V7 H87 M17 74 V24 Q17 17 24 17 H74" fill="none" stroke="#b78c42" stroke-width="2"/>
        <path d="M20 64 C20 38 44 42 44 28 C44 20 35 17 31 24 C27 30 34 34 38 29 M64 20 C38 20 42 44 28 44 C20 44 17 35 24 31 C30 27 34 34 29 38" fill="none" stroke="#b78c42" stroke-width="2.3"/>
        <path d="M23 52 Q38 40 54 23 Q54 38 43 43 Q38 54 23 52 M24 24 L31 19 L38 24 L31 31 Z" fill="#b78c42"/>
        <path d="M9 96 L13 88 L17 96 L13 100 Z M96 9 L88 13 L96 17 L100 13 Z" fill="#b78c42"/>
      </g>
    </svg>''');
  }
  static pw.Widget _frame(pw.MemoryImage? logo,pw.Widget content)=>pw.Stack(children:[
    pw.Positioned.fill(child:pw.Container(decoration:pw.BoxDecoration(border:pw.Border.all(color:navy,width:1.2)),margin:const pw.EdgeInsets.all(2))),
    pw.Positioned.fill(child:pw.Container(decoration:pw.BoxDecoration(border:pw.Border.all(color:gold,width:.5)),margin:const pw.EdgeInsets.all(6))),
    if(logo!=null)pw.Positioned.fill(child:pw.Center(child:pw.Opacity(opacity:.30,child:pw.Image(logo,width:235,height:235,fit:pw.BoxFit.contain)))),
    pw.Positioned(top:0,left:0,child:_corner(false,false)),
    pw.Positioned(top:0,right:0,child:_corner(true,false)),
    pw.Positioned(bottom:0,left:0,child:_corner(false,true)),
    pw.Positioned(bottom:0,right:0,child:_corner(true,true)),
    pw.Padding(padding:const pw.EdgeInsets.all(21),child:content),
  ]);
  static String _position(dynamic rank,dynamic count)=>rank is int&&count is int?'$rank / $count':'Not recorded';


  /// Exactly one certificate badge for every DMC; at most one winner badge.
  /// If both ranks qualify, show the better rank, preferring school on a tie.
  static List<int> badgeKinds(dynamic classRank,dynamic schoolRank){
    final ranks=[classRank,schoolRank].whereType<int>().where((n)=>n>=1&&n<=3).toList()..sort();
    return [0,if(ranks.isNotEmpty)ranks.first];
  }

  // Asset names may contain spaces, underscores, hyphens, or mixed case.
  static int? badgeKindForPath(String path){
    if(!path.toLowerCase().startsWith('assets/exame/'))return null;
    final file=path.split('/').last.toLowerCase();
    final dot=file.lastIndexOf('.');
    if(dot<0||!['png','jpg','jpeg','webp','svg'].contains(file.substring(dot+1)))return null;
    final stem=file.substring(0,dot).replaceAll(RegExp(r'[^a-z0-9]'),'');
    if(stem.contains('certificate')||stem.contains('certification')||stem=='cert')return 0;
    for(final entry in {1:['1st','first','winner1','badge1'],2:['2nd','second','winner2','badge2'],3:['3rd','third','winner3','badge3']}.entries){
      if(entry.value.any(stem.contains))return entry.key;
    }
    return null;
  }

  static Future<Map<int,List<({Uint8List? bytes,String? svg})>>> _loadBadges()async{
    final badges=<int,List<({Uint8List? bytes,String? svg})>>{};
    final manifest=await AssetManifest.loadFromAssetBundle(rootBundle);
    final paths=manifest.listAssets().where((p)=>p.toLowerCase().startsWith('assets/exame/')).toList();
    // Use only the school's own assets; prefer raster artwork if duplicates exist.
    paths.sort((a,b){
      final aSvg=a.toLowerCase().endsWith('.svg'),bSvg=b.toLowerCase().endsWith('.svg');
      return aSvg==bSvg?a.compareTo(b):aSvg?1:-1;
    });
    for(final path in paths){
      final kind=badgeKindForPath(path);
      if(kind==null)continue;
      try{
        if(path.toLowerCase().endsWith('.svg')){
          badges.putIfAbsent(kind,()=>[]).add((bytes:null,svg:await rootBundle.loadString(path)));
        }else{
          final data=await rootBundle.load(path);
          badges.putIfAbsent(kind,()=>[]).add((bytes:data.buffer.asUint8List(data.offsetInBytes,data.lengthInBytes),svg:null));
        }
      }catch(_){/* Try the next asset for the same badge. */}
    }
    return badges;
  }
  static pw.Widget _badge(int kind,Map<int,({pw.MemoryImage? image,String? svg})> badges,double size,{bool registeredSchool=false}){
    if(registeredSchool)return pw.Container(width:size,height:size,alignment:pw.Alignment.center,decoration:pw.BoxDecoration(shape:pw.BoxShape.circle,border:pw.Border.all(color:gold,width:2)),child:_text(kind==0?'CERTIFICATE':const ['','1st','2nd','3rd'][kind],size:kind==0?7:15,bold:true,color:navy));
    final asset=badges[kind];
    final image=asset?.image,svg=asset?.svg;
    return pw.Column(mainAxisSize:pw.MainAxisSize.min,children:[
      if(image!=null)pw.Image(image,width:size,height:size,fit:pw.BoxFit.contain)
      else if(svg!=null)pw.SvgImage(svg:svg,width:size,height:size)
      else _text('Badge image unavailable',size:7,color:navy),

    ]);
  }
  static pw.Widget _awards(Map<String,dynamic> card,Map<int,({pw.MemoryImage? image,String? svg})> badges,double size,{bool registeredSchool=false}){
    final kinds=badgeKinds(card['classPosition'],card['schoolPosition']);
    final winner=kinds.length>1?kinds.last:null;
    return pw.Row(mainAxisAlignment:pw.MainAxisAlignment.center,children:[
      if(winner!=null)...[_badge(winner,badges,size,registeredSchool:registeredSchool),pw.SizedBox(width:38)],
      _badge(0,badges,size,registeredSchool:registeredSchool),
    ]);
  }
  static pw.Widget _photo(Uint8List? bytes){
    pw.MemoryImage? image;
    if(bytes!=null&&bytes.isNotEmpty){try{image=pw.MemoryImage(bytes);}catch(_){}}
    return pw.Container(width:58,height:67,alignment:pw.Alignment.center,decoration:pw.BoxDecoration(border:pw.Border.all(color:gold,width:.8)),
      child:image==null?_text('No photo',size:7):pw.Image(image,fit:pw.BoxFit.cover,width:56,height:65));
  }
  static pw.Widget _text(String value,{double size=10,bool bold=false,PdfColor? color})=>pw.Text(value,style:pw.TextStyle(fontSize:size,fontWeight:bold?pw.FontWeight.bold:pw.FontWeight.normal,color:color));
  static String _score(dynamic data){
    final s=GradeScore.parse(data);return s==null?'—':gradeNumber(s.obtained)+' / '+gradeNumber(s.maximum);
  }
  static String _number(dynamic v)=>v is num?gradeNumber(v):'—';
  static pw.Widget _header(pw.MemoryImage? logo,String title,String serial,{RegisteredPrintIdentity? branding})=>pw.Column(children:[
    pw.Row(children:[if(logo!=null)...[pw.Image(logo,width:55,height:55,fit:pw.BoxFit.contain),pw.SizedBox(width:12)],pw.Expanded(child:pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[
      _text(branding?.name??SchoolPrintIdentity.name,size:19,bold:true,color:navy),
      _text(branding==null?SchoolPrintIdentity.address+' · '+SchoolPrintIdentity.phones:[branding.address,branding.phones].where((s)=>s.isNotEmpty).join(' · '),size:8),
      _text(branding?.email??SchoolPrintIdentity.email,size:8),
      _text(title,size:14,bold:true),
    ]))]),
    pw.Divider(color:navy),pw.Align(alignment:pw.Alignment.centerRight,child:_text('Serial: '+serial,size:9,bold:true)),pw.SizedBox(height:8),
  ]);
  static pw.Widget _table(List<String> columns,List<List<String>> rows,{double size=8,double padding=4})=>pw.TableHelper.fromTextArray(headers:columns,data:rows,
    headerDecoration:const pw.BoxDecoration(color:navy),
    headerStyle:pw.TextStyle(fontSize:size,color:PdfColors.white,fontWeight:pw.FontWeight.bold),
    cellStyle:pw.TextStyle(fontSize:size),cellPadding:pw.EdgeInsets.all(padding),
    oddRowDecoration:const pw.BoxDecoration(color:PdfColors.grey100),border:pw.TableBorder.all(color:PdfColors.grey400,width:.4));
  static void _validateSignature(AppliedAuthorization authorization,String role){
    if(authorization.badge!=null||authorization.badgeBytes!=null)throw ArgumentError('DMC badges use the existing school assets only.');
    if((authorization.signature==null)!=(authorization.signatureBytes==null))throw ArgumentError('Signature metadata and image must be supplied together.');
    if(authorization.signature!=null&&(authorization.signature!.kind!='signature'||authorization.signature!.role!=role||authorization.signatureBytes!.isEmpty))throw ArgumentError('Select the authorized '+role+' signature.');
  }
  static pw.Widget _signatureBlock(String role,AuthorizationImage? signer,pw.MemoryImage? image)=>pw.Expanded(child:pw.Column(
    mainAxisSize:pw.MainAxisSize.min,crossAxisAlignment:pw.CrossAxisAlignment.center,children:[
      if(image!=null)pw.Image(image,width:128,height:27,fit:pw.BoxFit.contain)else pw.SizedBox(height:27),
      pw.Container(width:148,child:pw.Divider(color:PdfColors.grey600,height:2)),
      if(signer!=null)pw.FittedBox(fit:pw.BoxFit.scaleDown,child:_text(signer.name,size:8,bold:true))else pw.SizedBox(height:9),
      _text(role,size:9,bold:true),
    ]));
  static Future<Uint8List> build(List<Map<String,dynamic>> cards,{Map<String,Uint8List> photos=const {},AppliedAuthorization authorization=const AppliedAuthorization(),AppliedAuthorization controllerAuthorization=const AppliedAuthorization(),bool registeredSchool=false,Uint8List? registeredLogo})async{
    _validateSignature(authorization,'Principal');
    _validateSignature(controllerAuthorization,'Controller of Examination');
    if(cards.isEmpty||cards.length>100)throw ArgumentError('Choose 1–100 result cards.');
    final assets=await SchoolPrintAssets.standard();
    final rawBadges=registeredSchool?<int,List<({Uint8List? bytes,String? svg})>>{}:await _loadBadges();
    return compute(_render,(cards:cards,photos:photos,assets:assets,rawBadges:rawBadges,authorization:authorization,controllerAuthorization:controllerAuthorization,registeredSchool:registeredSchool,registeredLogo:registeredLogo),debugLabel:'school-dmc');
  }
  static Future<Uint8List> _render(({
    List<Map<String,dynamic>> cards,Map<String,Uint8List> photos,
    ({ByteData regular,ByteData bold,ByteData arabic,ByteData icon}) assets,
    Map<int,List<({Uint8List? bytes,String? svg})>> rawBadges,
    AppliedAuthorization authorization,
    AppliedAuthorization controllerAuthorization,
    bool registeredSchool,Uint8List? registeredLogo,
  }) input)async{
    final cards=input.cards,photos=input.photos;
    final signer=input.authorization.signature;
    final signatureImage=input.authorization.signatureBytes==null?null:pw.MemoryImage(input.authorization.signatureBytes!);
    final controller=input.controllerAuthorization.signature;
    final controllerImage=input.controllerAuthorization.signatureBytes==null?null:pw.MemoryImage(input.controllerAuthorization.signatureBytes!);
    final (regular:regular,bold:bold,arabic:arabic,icon:icon)=input.assets;
    final logo=input.registeredSchool?(input.registeredLogo==null?null:pw.MemoryImage(input.registeredLogo!)):pw.MemoryImage(icon.buffer.asUint8List(icon.offsetInBytes,icon.lengthInBytes));
    final badges=<int,({pw.MemoryImage? image,String? svg})>{};
    for(final entry in input.rawBadges.entries){
      for(final asset in entry.value){
        try{
          badges[entry.key]=(image:asset.bytes==null?null:pw.MemoryImage(asset.bytes!),svg:asset.svg);
          break;
        }catch(_){/* Try the next bundled candidate. */}
      }
    }
    final doc=pw.Document(theme:pw.ThemeData.withFont(base:pw.Font.ttf(regular),bold:pw.Font.ttf(bold),fontFallback:[pw.Font.ttf(arabic)]));
    for(final c in cards){
      final branding=input.registeredSchool?RegisteredPrintIdentity.fromData(gradeMap(c['branding'])):null;
      final rows=(c['subjects'] as List).map(gradeMap).toList(),policy=GradePolicy.fromData(gradeMap(c['policy'])),serial=gradeText(c['serial']);
      if(rows.isEmpty||rows.length>24)throw StateError('Invalid subject count for DMC '+serial);
      final active=policy.weights.entries.where((e)=>e.value>0).toList();
      final font=rows.length>18?6.6:8.2,padding=rows.length>18?1.6:rows.length<=8?8.0:3.0;
      doc.addPage(pw.Page(pageFormat:PdfPageFormat.a4,margin:const pw.EdgeInsets.all(17),build:(_)=>_frame(logo,pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.stretch,children:[
        _header(logo,'Detailed Marks Certificate (DMC)',serial,branding:branding),
        _text(gradeText(c['title'])+' · Academic session '+gradeText(c['academicYear']),size:12,bold:true),
        pw.SizedBox(height:6),
        pw.Row(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[
          pw.Expanded(child:pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[
            _text('Student: '+gradeText(c['studentName']),size:12,bold:true,color:navy),
            _text('Father / guardian: '+gradeText(c['guardianName'])),
            _text('Admission: '+gradeText(c['admissionNo']??c['studentId'])+'  |  Roll: '+gradeText(c['rollNo'])),
            _text('Class: '+gradeText(c['className'])),
            if(gradeText(c['dateOfBirth']).isNotEmpty||gradeText(c['gender']).isNotEmpty)
              _text('DOB: '+gradeText(c['dateOfBirth'])+'  |  Gender: '+gradeText(c['gender']),size:8),
          ])),
          pw.SizedBox(width:8),_photo(photos[gradeText(c['serial'])]),
        ]),
        pw.SizedBox(height:12),
        _text('Class position: '+_position(c['classPosition'],c['classSize'])+'   |   School position: '+_position(c['schoolPosition'],c['schoolSize']),size:10,bold:true,color:navy),
        pw.SizedBox(height:3),
        _text(c['rankPercentage'] is num?'Position basis: released exam percentage '+_number(c['rankPercentage'])+'% (ties share rank)':'Position unavailable: complete released examination records are required.',size:7),
        pw.SizedBox(height:12),
        _table(['Subject','Actual obtained / max','Calculated / 100','Grade'],[for(final row in rows)[gradeText(row['subject']),_score(row['actual']),_number(row['calculated']),gradeText(row['grade'])]],size:font,padding:padding),
        pw.SizedBox(height:10),
        pw.Container(padding:const pw.EdgeInsets.all(9),decoration:pw.BoxDecoration(border:pw.Border.all(color:navy)),child:pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[
          _text('Actual marks total: '+_number(c['actualTotal'])+' / '+_number(c['actualMaximum']),bold:true),
          _text('Calculated marks total: '+_number(c['calculatedTotal'])+' / '+_number(c['calculatedMaximum']),bold:true),
          _text('Final percentage: '+_number(c['percentage'])+'%     Overall grade: '+gradeText(c['grade']),size:12,bold:true,color:navy),
        ])),
        pw.SizedBox(height:8),
        _text('Issue date: '+gradeText(c['issueDate'])+' · Grading details on reverse.',size:8),
        pw.Spacer(),
        _awards(c,badges,rows.length>18?64:rows.length>12?82:104,registeredSchool:input.registeredSchool),
        pw.SizedBox(height:3),
        pw.Row(crossAxisAlignment:pw.CrossAxisAlignment.end,children:[
          _signatureBlock('Controller of Examination',controller,controllerImage),
          _signatureBlock('Principal',signer,signatureImage),
        ]),
        pw.SizedBox(height:8),_text('Front · 1 of 2',size:8),
      ]))));
      const short={'term':'Term','first':'First','mid':'Mid','final':'Final','tests':'Tests','homework':'HW','assignment':'Assign.','attendance':'Attend.','activities':'Other'};
      doc.addPage(pw.Page(pageFormat:PdfPageFormat.a4,margin:const pw.EdgeInsets.all(17),build:(_)=>_frame(logo,pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.stretch,children:[
        _header(logo,'Grading policy & serial record',serial,branding:branding),
        _text('Policy: '+policy.name,size:12,bold:true),
        _text('Policy reference: '+gradeText(c['policyId']),size:8),
        _text('Examination: '+gradeText(c['cycleId'])+' · Class: '+gradeText(c['className'])+' · Student: '+gradeText(c['studentId']),size:8),
        _text('Activity period: '+gradeText(c['periodStart'])+' to '+gradeText(c['periodEnd'])+' · Issued '+gradeText(c['issueDate']),size:8),
        _text('Class position: '+_position(c['classPosition'],c['classSize'])+'  |  School position: '+_position(c['schoolPosition'],c['schoolSize']),size:8),
        pw.SizedBox(height:6),
        _table(['Component','Weight'],[for(final e in active)[gradeComponents[e.key]!,e.value.toString()+'%']],size:8,padding:2.5),
        pw.SizedBox(height:5),
        _text('Subject score = sum of (obtained ÷ maximum × component weight). Overall percentage = mean of calculated subject scores. Results are rounded to two decimals.',size:8),
        _text('Grade bands: '+[for(var i=0;i<gradeLabels.length;i++)gradeLabels[i]+' >= '+policy.thresholds[i].toString()+'%'].join('  ·  '),size:8,bold:true),
        pw.SizedBox(height:6),
        _text('Recorded component marks (obtained / maximum)',size:9,bold:true),
        _table(['Subject',for(final e in active)short[e.key]!, 'Weighted'],[for(final row in rows)[gradeText(row['subject']),for(final e in active)_score(gradeMap(row['components'])[e.key]),_number(row['calculated'])]],size:active.length>6?5.8:rows.length>18?6.5:7.5,padding:rows.length>18?1.6:2.5),
        pw.SizedBox(height:6),
        _text('Attendance: present and late ÷ saved present, late, absent and leave marks. Unmarked days excluded. Tests: released papers within the activity period. Homework, assignments and other activities use recorded graded tasks; verified legacy aggregate marks are used only where no graded task exists.',size:7),
        pw.Spacer(),_text('This serial identifies one student, class and examination. Reprints reproduce the original issued snapshot. Later examinations have separate serials.',size:8,bold:true),
        pw.SizedBox(height:4),_text('Reverse · 2 of 2',size:8),
      ]))));
    }
    return doc.save();
  }
}
