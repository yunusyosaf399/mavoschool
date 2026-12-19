import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/document_studio_model.dart';

void main(){
  test('all eight resize handles keep the opposite edges fixed',(){
    final e=StudioElement.make('rectangle',x:100,y:100,w:100,h:80);
    for(var h=0;h<8;h++){
      final next=studioResize(e,h,20,10,595,841);
      expect(next.x,const [0,6,7].contains(h)?120:100);
      expect(next.y,const [0,1,2].contains(h)?110:100);
      expect(next.x+next.width,const [2,3,4].contains(h)?220:200);
      expect(next.y+next.height,const [4,5,6].contains(h)?190:180);
    }
  });
  test('resize is bounded and cannot invert an element',(){
    final e=StudioElement.make('text',x:100,y:100,w:100,h:80);
    final small=studioResize(e,0,500,500,595,841);
    expect(small.width,8);expect(small.height,4);
    final big=studioResize(e,4,1000,1000,595,841);
    expect(big.x+big.width,595);expect(big.y+big.height,841);
  });
  test('font families persist in saved documents',(){
    expect(studioFonts.toSet().length,greaterThanOrEqualTo(30));
    for(final font in studioFonts){
      final d=StudioDocument();
      d.pages.first.elements.add(StudioElement.make('text').copy({'font':font,'bold':true,'italic':true}));
      final data=StudioDocument.decode(d.encode()).pages.first.elements.first.data;
      expect(data['font'],font);expect(data['bold'],true);expect(data['italic'],true);
    }
  });
}
