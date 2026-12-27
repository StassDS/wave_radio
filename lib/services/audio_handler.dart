import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';

import 'favorites_store.dart';
import 'player_service.dart';

/// Мост между PlayerService и системой: Android (уведомление, экран блокировки,
/// гарнитура), Linux (MPRIS: виджет GNOME/KDE, медиаклавиши) и Windows
/// (системные медиа-элементы). Показывает станцию, трек, обложку и сколько
/// времени уже слушается эта станция.
class WaveAudioHandler extends BaseAudioHandler {
  WaveAudioHandler(this._player, this._favorites) {
    _player.addListener(_sync);
    _favorites.addListener(_sync);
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
  final FavoritesStore _favorites;

  static const _favorite = 'favorite';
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
      // на карточке Android всего две строки: название и под ним исполнитель
      // со станцией. Остальные системы показывают станцию отдельно.
      final parts =
          Platform.isAndroid && track != null ? PlayerService.splitTrack(track) : null;
      mediaItem.add(
        MediaItem(
          id: s.url,
          title: parts?.title ?? track ?? s.name,
          artist: track == null
              ? null
              : [if (parts?.artist case final a?) a, s.name].join(' · '),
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
    final fav = _favorites.isFavorite(s.id);
    // соседние станции есть, только если в избранном есть куда переключаться
    final skip = !_player.isLocal && _favorites.neighbour(s.id, 1) != null;
    final stateKey = '$active|$buffering|${_player.playing}|$_stationId|$fav|$skip';
    if (stateKey != _stateKey) {
      _stateKey = stateKey;
      _sentPosition = _player.isLocal ? _player.position.value : listened;
      _sentAt = DateTime.now();
      playbackState.add(
        PlaybackState(
          controls: [
            if (skip) MediaControl.skipToPrevious,
            active ? MediaControl.pause : MediaControl.play,
            if (skip) MediaControl.skipToNext,
            if (Platform.isAndroid && !_player.isLocal)
              MediaControl.custom(
                androidIcon:
                    fav ? 'drawable/ic_media_favorite' : 'drawable/ic_media_favorite_border',
                label: fav ? 'Убрать из избранного' : 'В избранное',
                name: _favorite,
              ),
            if (Platform.isAndroid)
              const MediaControl(
                androidIcon: 'drawable/ic_media_close',
                label: 'Остановить',
                action: MediaAction.stop,
              )
            else
              MediaControl.stop,
          ],
          systemActions:
              _player.isLocal ? const {MediaAction.seek} : const <MediaAction>{},
          androidCompactActionIndices: skip ? const [0, 1, 2] : const [0],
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
  Future<void> skipToNext() => _skip(1);

  @override
  Future<void> skipToPrevious() => _skip(-1);

  Future<void> _skip(int by) async {
    if (_player.isLocal) return;
    final next = _favorites.neighbour(_player.current?.id, by);
    if (next != null) await _player.play(next);
  }

  @override
  Future<dynamic> customAction(String name, [Map<String, dynamic>? extras]) async {
    final s = _player.current;
    if (name == _favorite && s != null && !_player.isLocal) _favorites.toggle(s);
  }

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> stop() async {
    await _player.stop();
    await super.stop();
  }
}
