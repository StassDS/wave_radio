import 'dart:async';

import 'package:audio_service/audio_service.dart';

import 'player_service.dart';

/// Мост между PlayerService и системой: Android (уведомление, экран блокировки,
/// гарнитура), Linux (MPRIS: виджет GNOME/KDE, медиаклавиши) и Windows
/// (системные медиа-элементы). Показывает станцию, трек, обложку и сколько
/// времени уже слушается эта станция.
class WaveAudioHandler extends BaseAudioHandler {
  WaveAudioHandler(this._player) {
    _player.addListener(_sync);
    // Раз в минуту обновляем подпись «Слушаете: …» (позицию системы считают сами).
    Timer.periodic(const Duration(minutes: 1), (_) => _refreshItem());
    // Системная полоса перемотки сама считает время от последней точки: после
    // перемотки и когда стала известна длительность, точку надо обновить.
    _player.duration.addListener(_sync);
    _player.position.addListener(_onPosition);
    _sync();
  }

  Duration _sentPosition = Duration.zero;
  DateTime _sentAt = DateTime.now();

  void _onPosition() {
    if (!_player.isLocal) return;
    final expected = _player.playing
        ? _sentPosition + DateTime.now().difference(_sentAt)
        : _sentPosition;
    if ((_player.position.value - expected).abs() > const Duration(seconds: 2)) {
      _stateKey = null;
      _sync();
    }
  }

  String? _stationId;
  Duration _acc = Duration.zero;
  DateTime? _since;

  /// Сколько слушается текущая станция (паузы не считаются).
  Duration get listened =>
      _acc + (_since == null ? Duration.zero : DateTime.now().difference(_since!));

  static String _fmt(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes % 60;
    if (h > 0) return '$h ч ${m.toString().padLeft(2, '0')} мин';
    return d.inMinutes < 1 ? 'меньше минуты' : '${d.inMinutes} мин';
  }

  void _refreshItem() {
    if (_player.current == null || _player.isLocal || _since == null) return;
    _itemKey = null;
    _sync();
  }

  final PlayerService _player;
  String? _itemKey;
  String? _stateKey;

  void _sync() {
    final s = _player.current;

    // учёт времени прослушивания
    if (s?.id != _stationId) {
      _stationId = s?.id;
      _acc = Duration.zero;
      _since = null;
    }
    final playingNow = s != null && _player.playing && !_player.isLocal;
    if (playingNow && _since == null) {
      _since = DateTime.now();
    } else if (!playingNow && _since != null) {
      _acc += DateTime.now().difference(_since!);
      _since = null;
    }

    if (s == null) {
      if (_stateKey != 'idle') {
        _stateKey = 'idle';
        playbackState.add(
          PlaybackState(
            processingState: AudioProcessingState.idle,
            playing: false,
          ),
        );
      }
      return;
    }

    final minutes = listened.inMinutes;
    final itemKey =
        '${s.id}|${_player.nowPlaying}|${_player.coverUrl}|${_player.isLocal ? _player.duration.value.inSeconds : minutes}';
    if (itemKey != _itemKey) {
      _itemKey = itemKey;
      final art = _player.coverUrl ?? (s.favicon.isEmpty ? null : s.favicon);
      final track = _player.nowPlaying;
      mediaItem.add(
        MediaItem(
          id: s.url,
          title: track ?? s.name,
          artist: track == null ? null : s.name,
          album: _player.isLocal
              ? null
              : (listened.inSeconds < 5
                  ? s.name
                  : '${s.name} · слушаете: ${_fmt(listened)}'),
          duration: _player.isLocal && _player.duration.value > Duration.zero
              ? _player.duration.value
              : null,
          artUri: art == null
              ? null
              : (art.startsWith('http') ? Uri.tryParse(art) : Uri.file(art)),
          isLive: !_player.isLocal,
        ),
      );
    }

    final active = _player.isActive;
    final buffering = (_player.buffering && !_player.playing) || _player.reconnecting;
    final stateKey = '$active|$buffering|${_player.playing}|$_stationId';
    if (stateKey != _stateKey) {
      _stateKey = stateKey;
      _sentPosition = _player.isLocal ? _player.position.value : listened;
      _sentAt = DateTime.now();
      playbackState.add(
        PlaybackState(
          controls: [
            active ? MediaControl.pause : MediaControl.play,
            MediaControl.stop,
          ],
          systemActions:
              _player.isLocal ? const {MediaAction.seek} : const <MediaAction>{},
          androidCompactActionIndices: const [0],
          processingState: buffering
              ? AudioProcessingState.buffering
              : AudioProcessingState.ready,
          playing: _player.playing,
          // клиенты (MPRIS, Windows, Android) сами двигают позицию от этой точки
          updatePosition: _sentPosition,
          updateTime: _sentAt,
          speed: 1.0,
        ),
      );
    }
  }

  @override
  Future<void> play() async {
    if (!_player.isActive) await _player.toggle();
  }

  @override
  Future<void> pause() async {
    if (_player.isActive) await _player.toggle();
  }

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> stop() async {
    await _player.stop();
    await super.stop();
  }
}
