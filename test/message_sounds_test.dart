import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/message_sounds.dart';

void main(){
  TestWidgetsFlutterBinding.ensureInitialized();

  test('both existing WAV assets are bundled and contain RIFF audio',()async{
    for(final asset in [MessageSounds.sentAsset,MessageSounds.recordingAsset]){
      final data=await rootBundle.load('assets/$asset');
      expect(data.lengthInBytes,greaterThan(44));
      expect(String.fromCharCodes(data.buffer.asUint8List(data.offsetInBytes,4)),'RIFF');
      expect(String.fromCharCodes(data.buffer.asUint8List(data.offsetInBytes+8,4)),'WAVE');
    }
  });
  test('sent and recording cues use distinct assets and do not overlap',()async{
    final played=<String>[];
    final first=Completer<void>();
    final sounds=MessageSounds(playback:(asset)async{
      played.add(asset);
      if(asset==MessageSounds.sentAsset)await first.future;
    });
    final sent=sounds.sent();
    final recording=sounds.beforeRecording();
    await Future<void>.delayed(Duration.zero);
    expect(played,[MessageSounds.sentAsset]);
    first.complete();
    await sent;await recording;
    expect(played,[MessageSounds.sentAsset,MessageSounds.recordingAsset]);
    await sounds.dispose();
  });
  test('audio errors are nonfatal and do not prevent the next cue',()async{
    final played=<String>[];
    final sounds=MessageSounds(playback:(asset)async{
      played.add(asset);
      if(asset==MessageSounds.sentAsset)throw StateError('Audio unavailable');
    });
    await sounds.sent();await sounds.beforeRecording();
    expect(played,[MessageSounds.sentAsset,MessageSounds.recordingAsset]);
    await sounds.dispose();
    await sounds.sent();
    expect(played.length,2);
  });
  test('closing the conversation skips queued audio',()async{
    final played=<String>[];
    final first=Completer<void>();
    final sounds=MessageSounds(playback:(asset)async{
      played.add(asset);await first.future;
    });
    final sent=sounds.sent();
    await Future<void>.delayed(Duration.zero);
    final recording=sounds.beforeRecording();
    final closing=sounds.dispose();
    first.complete();
    await Future.wait([sent,recording,closing]);
    expect(played,[MessageSounds.sentAsset]);
  });
}
