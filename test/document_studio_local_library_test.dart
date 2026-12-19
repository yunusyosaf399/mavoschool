import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/document_studio_model.dart';
import 'package:suffah_high_school/data/document_studio_local_library.dart';

void main(){
  test('local template persistence, independent copy and account isolation',()async{
    final temp=await Directory.systemTemp.createTemp('studio_local_test');
    try{
      final lib=StudioLocalLibrary('owner',directoryOverride:temp);
      final doc=StudioDocument();
      doc.pages.first.elements.add(StudioElement.make('text',text:'Original'));
      final template=await lib.save(name:'Letter',kind:'template',expectedRevision:0,payload:doc.encode());
      final reopened=StudioLocalLibrary('owner',directoryOverride:temp);
      final copy=StudioDocument.decode((await reopened.load(template.id)).payload);
      copy.pages.first.elements[0]=copy.pages.first.elements[0].copy({'text':'Edited copy'});
      final saved=await reopened.save(name:'Letter copy',kind:'document',expectedRevision:0,payload:copy.encode());
      expect(saved.id,isNot(template.id));
      expect((await reopened.list()).length,2);
      expect(StudioDocument.decode((await reopened.load(template.id)).payload).pages.first.elements.first.text,'Original');
      final edited=await reopened.save(id:saved.id,name:'Updated copy',kind:'document',expectedRevision:1,payload:copy.encode());
      expect(edited.revision,2);
      expect(await StudioLocalLibrary('other',directoryOverride:temp).list(),isEmpty);
      await reopened.delete(saved.id);
      expect((await reopened.list()).single.id,template.id);
    }finally{await temp.delete(recursive:true);}
  });
  test('structured cells, custom cell colors and independent borders survive round trip',(){
    final doc=StudioDocument();
    doc.pages.first.elements.add(StudioElement.make('table').copy({
      'rows':2,'columns':2,'cells':[['A line\nAnother line','B'],['C','D']],
      'color':0xff123abc,'fill':0xffabc123,'borderColor':0xff010203,
      'cellStyles':{'A1':{'color':0xffaabbcc,'fill':0xfffedcba}},
    }));
    final e=doc.clone().pages.first.elements.single;
    expect(studioTable(e)[0][0],'A line\nAnother line');
    expect(studioCellLabel(3,0),'A4');
    expect(studioCellStyles(e)['A1']?['fill'],0xfffedcba);
    expect(e.data['borderColor'],0xff010203);
    expect(studioTable(StudioElement.make('table',text:'A\tB\nC\tD'))[1][1],'D');
  });
}
