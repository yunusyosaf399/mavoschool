import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/document_studio_model.dart';

void main(){
  StudioElement table()=>StudioElement.make('table',x:30,y:40,w:300,h:180).copy({'rows':3,'columns':3});
  test('column drag adjusts adjacent widths only; table position and size fixed',(){
    final original=table();
    final next=studioResizeTableDivider(original,true,1,30);
    expect(studioTableOffsets(next,true),[0,closeTo(130,1e-8),closeTo(200,1e-8),300]);
    expect(studioTableOffsets(next,false),studioTableOffsets(original,false));
    expect([next.x,next.y,next.width,next.height],[original.x,original.y,original.width,original.height]);
  });
  test('row drag adjusts heights and clamps minimum without moving table',(){
    final original=table();
    final next=studioResizeTableDivider(original,false,2,999);
    expect(studioTableOffsets(next,false),[0,closeTo(60,1e-8),closeTo(168,1e-8),180]);
    expect(studioTableOffsets(next,true),studioTableOffsets(original,true));
    expect(studioResizeTableDivider(original,false,0,30),same(original));
  });
  test('custom dimensions survive saved documents and whole table resize',(){
    final d=StudioDocument();
    final e=studioResizeTableDivider(table(),true,1,30);
    d.pages.first.elements.add(e);
    final loaded=d.clone().pages.first.elements.single;
    expect(studioTableWeights(loaded,true),orderedEquals(studioTableWeights(e,true).map((v)=>closeTo(v,1e-8))));
    final wider=loaded.copy({'w':450.0});
    expect(studioTableOffsets(wider,true)[1],closeTo(195,1e-8));
    expect(studioResizeTrackCount(studioTableWeights(loaded,true),4).length,4);
  });
  test('old tables default to equal tracks and invalid weights are rejected',(){
    expect(studioTableOffsets(table(),true),[0,100,200,300]);
    expect(studioTrackWeights([0,-1,3],3),List.filled(3,1/3));
  });
}
