import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/document_studio_model.dart';
void main(){
  test('document template round trip preserves text, direction, placement and layer order',(){
    final doc=StudioDocument();
    doc.pages.first.elements.addAll([StudioElement.make('rectangle',x:10,y:15),
      StudioElement.make('text',text:'English / اردو',x:50,y:80).copy({'rtl':true,'font':'PaperNastaliq','bold':true})]);
    doc.pages.first.columns=true;
    final copy=doc.clone();
    expect(copy.pages.first.columns,isTrue);
    expect(copy.pages.first.elements.last.data['rtl'],isTrue);
    expect(copy.pages.first.elements.last.text,'English / اردو');
    expect(copy.pages.first.elements.last.x,50);
    copy.pages.first.elements.clear();
    expect(doc.pages.first.elements.length,2);
  });
  test('element geometry stays inside page',(){
    final e=StudioElement.make('image',x:500,y:800,w:500,h:500).fit(595,842);
    expect(e.x+e.width,lessThanOrEqualTo(595));
    expect(e.y+e.height,lessThanOrEqualTo(842));
  });
  test('table cells and numbering are editable and bounded',(){
    final e=StudioElement.make('table',text:'A\tB\nC\tD').copy({'rows':2,'columns':2});
    expect(studioTable(e),[['A','B'],['C','D']]);
    expect(studioBullet('roman',3),'IV. ');
    expect(studioBullet('number',2),'3. ');
  });
  test('invalid document version is rejected',(){
    expect(()=>StudioDocument.decode('{"version":99,"pages":[]}'),throwsFormatException);
  });
}
