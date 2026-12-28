import 'dart:async';
import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import '../domain/paper.dart';

class ReaderMedia extends BaseAudioHandler {
  ReaderMedia(this.session) {
    session.interruptionEventStream.listen((event) {
      if (event.begin && playbackState.value.playing) {
        pause();
      }
    });
    session.becomingNoisyEventStream.listen((_) {
      if (playbackState.value.playing) pause();
    });
  }
  final AudioSession session;
  void Function()? resumeReading, hold, end;
  void Function(int)? move;
  static Future<ReaderMedia> connect() async {
    final session = await AudioSession.instance;
    await session.configure(const AudioSessionConfiguration.speech());
    return AudioService.init<ReaderMedia>(
      builder: () => ReaderMedia(session),
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'org.utsav.reader.playback',
        androidNotificationChannelName: 'Paper narration',
        androidStopForegroundOnPause: false,
      ),
    );
  }

  @override
  Future<void> play() async {
    if (!playbackState.value.playing) resumeReading?.call();
  }

  @override
  Future<void> pause() async {
    if (playbackState.value.playing) hold?.call();
  }

  @override
  Future<void> skipToNext() async {
    move?.call(1);
  }

  @override
  Future<void> skipToPrevious() async {
    move?.call(-1);
  }

  @override
  Future<void> stop() async {
    end?.call();
    await super.stop();
  }

  void update(Paper paper, bool playing) {
    if (playing != playbackState.value.playing) {
      unawaited(session.setActive(playing).then((_) {}));
    }
    if (!playing &&
        (paper.data['done'] == true ||
            playbackState.value.processingState == AudioProcessingState.idle)) {
      playbackState.add(PlaybackState());
      return;
    }
    mediaItem.add(
      MediaItem(
        id: paper.id,
        title: paper.title,
        artist: 'Paragraph ${paper.index + 1} of ${paper.blocks.length}',
      ),
    );
    playbackState.add(
      PlaybackState(
        processingState: AudioProcessingState.ready,
        playing: playing,
        controls: [
          MediaControl.skipToPrevious,
          playing ? MediaControl.pause : MediaControl.play,
          MediaControl.skipToNext,
          MediaControl.stop,
        ],
        androidCompactActionIndices: const [0, 1, 2],
      ),
    );
  }
}
