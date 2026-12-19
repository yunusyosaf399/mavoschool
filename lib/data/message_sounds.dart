import 'dart:async';
import 'package:audioplayers/audioplayers.dart';

/// Local UI cues only. Audio failures must never fail a message or recording.
/// Play the start cue before opening the microphone to avoid recording it.
class MessageSounds {
  MessageSounds({Future<void> Function(String asset)? playback})
      :_playback=playback;
  static const sentAsset='messages/sent.wav';
  static const recordingAsset='messages/voice.wav';
  final Future<void> Function(String asset)? _playback;
  AudioPlayer? _player;
  bool _disposed=false;
  Future<void> _tail=Future<void>.value();

  Future<void> sent()=>_enqueue(sentAsset);
  Future<void> beforeRecording()=>_enqueue(recordingAsset);

  Future<void> _enqueue(String asset){
    if(_disposed)return Future<void>.value();
    _tail=_tail.then((_)async{
      if(_disposed)return;
      try{
        final play=_playback;
        if(play!=null){await play(asset);return;}
        await _playAsset(asset);
      }catch(_){/* Optional audio feedback must not interrupt school operations. */}
    });
    return _tail;
  }

  Future<void> _playAsset(String asset)async{
    final player=_player??=AudioPlayer();
    final completed=Completer<void>();
    final subscription=player.onPlayerComplete.listen((_){
      if(!completed.isCompleted)completed.complete();
    });
    try{
      await player.setReleaseMode(ReleaseMode.stop);
      if(_disposed)return;
      await player.play(AssetSource(asset)).timeout(const Duration(seconds:3));
      await completed.future.timeout(const Duration(seconds:4));
    }finally{
      await subscription.cancel();
      try{await player.stop().timeout(const Duration(seconds:2));}catch(_){}
    }
  }

  Future<void> dispose()async{
    if(_disposed)return;
    _disposed=true;
    final player=_player;
    if(player!=null){try{await player.stop().timeout(const Duration(seconds:2));}catch(_){}}
    await _tail;
    if(player!=null){try{await player.dispose();}catch(_){}}
    _player=null;
  }
}
