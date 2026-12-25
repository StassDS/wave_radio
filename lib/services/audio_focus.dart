import 'dart:io';

import 'package:audio_session/audio_session.dart';

import 'crash_log.dart';
import 'player_service.dart';

/// Android: libmpv сам не следит за аудиофокусом, поэтому без этого радио
/// продолжало бы играть во время звонка и из динамика после отключения
/// наушников.
class AudioFocus {
  AudioFocus(this._player);

  final PlayerService _player;
  AudioSession? _session;
  bool _active = false;
  bool _interrupted = false;

  Future<void> init() async {
    if (!Platform.isAndroid) return;
    try {
      final s = await AudioSession.instance;
      await s.configure(const AudioSessionConfiguration.music());
      _session = s;
      s.interruptionEventStream.listen(_onInterruption);
      s.becomingNoisyEventStream.listen((_) {
        if (_player.isActive && !_player.isCasting) _player.toggle();
      });
      _player.addListener(_sync);
      _sync();
    } catch (e, st) {
      CrashLog.error(e, st, where: 'audio focus');
    }
  }

  void _onInterruption(AudioInterruptionEvent e) {
    if (_player.isCasting) return;
    if (e.type == AudioInterruptionType.duck) {
      _player.setDucked(e.begin);
      return;
    }
    if (e.begin) {
      if (_player.isActive) {
        // unknown — фокус забрали насовсем (включили другой плеер)
        _interrupted = e.type == AudioInterruptionType.pause;
        _player.toggle();
      }
    } else if (_interrupted) {
      _interrupted = false;
      if (e.type == AudioInterruptionType.pause && !_player.isActive) {
        _player.toggle();
      }
    }
  }

  void _sync() {
    final want = _player.isActive && !_player.isCasting;
    if (want == _active) return;
    // на время звонка фокус не отдаём, иначе не узнаем о его окончании
    if (!want && _interrupted) return;
    if (want) _interrupted = false;
    _active = want;
    _session?.setActive(want).catchError((Object e) {
      CrashLog.write('audio focus: $e');
      return false;
    });
  }
}
