library just_audio_media_kit;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:logging/logging.dart';
import 'package:media_kit/media_kit.dart';
import 'src/set_property.dart';

/// An [AudioPlayerPlatform] which wraps `package:media_kit`'s [Player]
class MediaKitPlayer extends AudioPlayerPlatform {
  static const kErrorCode = 1;

  /// `package:media_kit`'s [Player]
  late final Player _player;

  /// The subscriptions that have to be disposed
  late final List<StreamSubscription> _streamSubscriptions;

  final _readyCompleter = Completer<void>();

  /// Completes when the player is ready
  Future<void> ready() => _readyCompleter.future;

  static final _logger = Logger('MediaKitPlayer');

  final _eventController = StreamController<PlaybackEventMessage>.broadcast();
  final _dataController = StreamController<PlayerDataMessage>.broadcast();

  ProcessingStateMessage _processingState = ProcessingStateMessage.idle;
  Duration _bufferedPosition = Duration.zero;
  Duration _position = Duration.zero;
  Duration? _duration;
  bool _playing = false;
  bool _mediaOpened = false;
  int? _errorCode;
  String? _errorMessage;
  Completer<Duration?>? _loadCompleter;

  /// The uris, as libmpv names them, of what the load in progress opened, so
  /// an open failure libmpv reports can be matched to this load and not to one
  /// it replaced.
  Set<String> _loadingUris = const <String>{};

  /// Whether libmpv said it can't recognize a file that started after the
  /// load in progress stopped the one it replaced, while that load was still
  /// in `open`.
  bool _formatErrorDuringOpen = false;

  /// The entry the playlist listener last saw playing.
  Media? _lastMedia;

  /// The index that's currently playing
  int _currentIndex = 0;

  /// [LoadRequest.initialPosition] or [seek] request before [Player.play] was called and/or finished loading.
  Duration? _setPosition;

  Media? get _currentMedia {
    var medias = _player.state.playlist.medias;
    if (medias.isEmpty) return null;
    return medias[_player.state.playlist.index];
  }

  MediaKitPlayer(super.id) {
    _player = Player(
        configuration: PlayerConfiguration(
      pitch: JustAudioMediaKit.pitch,
      protocolWhitelist: JustAudioMediaKit.protocolWhitelist,
      title: JustAudioMediaKit.title,
      bufferSize: JustAudioMediaKit.bufferSize,
      logLevel: JustAudioMediaKit.mpvLogLevel,
      ready: () => _readyCompleter.complete(),
    ));

    for (final entry in JustAudioMediaKit.mpvProperties.entries) {
      setProperty(_player, entry.key, entry.value);
    }

    JustAudioMediaKit.livePlayers[id] = _player;
    JustAudioMediaKit.livePlayersChanged.add(null);

    if (JustAudioMediaKit.prefetchPlaylist) {
      setProperty(_player, 'prefetch-playlist', 'yes');
    }

    _streamSubscriptions = [
      _player.stream.duration.listen((duration) {
        if (_currentMedia?.extras?['overrideDuration'] != null) return;

        if (_setPosition != null && duration.inSeconds > 0) {
          unawaited(_player.seek(_setPosition!));
          _setPosition = null;
        }
        _updateDuration(duration);
        _updatePlaybackEvent();
      }),
      _player.stream.position.listen((position) {
        _position = position;
        final start = _currentMedia?.start;
        if (start != null) _position -= start;
        if (_position < Duration.zero) _position = Duration.zero;
        _updatePlaybackEvent();
      }),
      _player.stream.buffering.listen((isBuffering) {
        final start = _currentMedia?.start;
        if (!isBuffering && start != null && _bufferedPosition <= start) {
          // Not ready yet, will be triggered by _player.stream.buffer
          return;
        }
        if (_processingState == ProcessingStateMessage.loading) {
          if (!isBuffering && _mediaOpened) {
            _processingState = ProcessingStateMessage.ready;
            if (_loadCompleter?.isCompleted != true) {
              _loadCompleter?.complete(_duration);
            }
          }
        } else if (_processingState != ProcessingStateMessage.completed ||
            isBuffering) {
          _processingState = isBuffering
              ? ProcessingStateMessage.buffering
              : ProcessingStateMessage.ready;
          if (_duration == null) {
            _updateDuration(_player.state.duration);
          }
        }
        _errorCode = null;
        _errorMessage = null;
        _updatePlaybackEvent();
      }),
      _player.stream.buffer.listen((buffer) {
        _bufferedPosition = buffer;
        // Detect ready for clipping audio source
        if (_mediaOpened &&
            readyOnBuffer(
              buffering: _player.state.buffering,
              completed: _player.state.completed,
              start: _currentMedia?.start,
              buffered: _bufferedPosition,
            )) {
          _processingState = ProcessingStateMessage.ready;
          if (_loadCompleter?.isCompleted != true) {
            _loadCompleter?.complete(_duration);
          }
        }
        _updatePlaybackEvent();
      }),
      _player.stream.volume.listen((volume) {
        _dataController.add(PlayerDataMessage(volume: volume / 100.0));
      }),
      _player.stream.completed.listen((completed) {
        _bufferedPosition = _position = Duration.zero;
        if (completed &&
            // is at the end of the [Playlist]
            _currentIndex == _player.state.playlist.medias.length - 1 &&
            // is not looping (technically this shouldn't be fired if the player is looping)
            _player.state.playlistMode == PlaylistMode.none) {
          _processingState = ProcessingStateMessage.completed;
        }
        _errorCode = null;
        _errorMessage = null;

        _updatePlaybackEvent();
      }),
      _player.stream.error.listen((error) {
        _failPendingLoad(error);
        // `Failed to open <uri>.` follows, and says which entry it is about.
        if (error.startsWith("Cannot open file '")) return;
        final errorUri = RegExp(r'Failed to open (.*)\.').firstMatch(error)?[1];
        if (errorUri == null || errorUri == _currentMedia?.uri) {
          _processingState = ProcessingStateMessage.idle;
          _errorCode = kErrorCode;
          _errorMessage = error;
          _updatePlaybackEvent();
        }
        _logger.severe('ERROR OCCURRED: $error');
      }),
      _player.stream.playlist.listen((playlist) {
        final media = _currentMedia;
        final sameMedia = media != null && identical(media, _lastMedia);
        _lastMedia = media;
        if (_currentIndex != playlist.index) {
          if (!sameMedia) _bufferedPosition = _position = Duration.zero;
          _currentIndex = playlist.index;
        }
        // An entry added or removed around it changes nothing for it, and
        // libmpv doesn't say its duration again.
        if (!sameMedia) _duration = media?.extras?['overrideDuration'];
        _updatePlaybackEvent();
      }),
      _player.stream.playlistMode.listen((playlistMode) {
        _dataController.add(
            PlayerDataMessage(loopMode: _playlistModeToLoopMode(playlistMode)));
      }),
      _player.stream.pitch.listen((pitch) {
        _dataController.add(PlayerDataMessage(pitch: pitch));
      }),
      _player.stream.rate.listen((rate) {
        _dataController.add(PlayerDataMessage(speed: rate));
      }),
      _player.stream.log.listen((event) {
        // ignore: avoid_print
        print("MPV: [${event.level}] ${event.prefix}: "
            "${redactLogText(event.text)}");
      }),
    ];
  }

  void _updateDuration(Duration duration) {
    final start = _currentMedia?.start;
    final end = _currentMedia?.end;
    if (end != null) duration = end;
    if (start != null) duration -= start;
    _duration = duration;
  }

  PlaylistMode _loopModeToPlaylistMode(LoopModeMessage loopMode) {
    return switch (loopMode) {
      LoopModeMessage.off => PlaylistMode.none,
      LoopModeMessage.one => PlaylistMode.single,
      LoopModeMessage.all => PlaylistMode.loop,
    };
  }

  LoopModeMessage _playlistModeToLoopMode(PlaylistMode playlistMode) {
    return switch (playlistMode) {
      PlaylistMode.none => LoopModeMessage.off,
      PlaylistMode.single => LoopModeMessage.one,
      PlaylistMode.loop => LoopModeMessage.all,
    };
  }

  @override
  Stream<PlaybackEventMessage> get playbackEventMessageStream =>
      _eventController.stream;

  @override
  Stream<PlayerDataMessage> get playerDataMessageStream =>
      _dataController.stream;

  /// Updates the playback event
  void _updatePlaybackEvent() {
    _eventController.add(PlaybackEventMessage(
      processingState: _processingState,
      updateTime: DateTime.now(),
      updatePosition: _position,
      bufferedPosition: _bufferedPosition,
      duration: _duration,
      icyMetadata: null,
      currentIndex: _currentIndex,
      androidAudioSessionId: null,
      errorCode: _errorCode,
      errorMessage: _errorMessage,
    ));
  }

  /// [text] from a libmpv log line with every URL in it replaced by `<url>`.
  ///
  /// libmpv names the source in its errors (`Failed to open <url>.`), and a
  /// stream URL carries the account's credentials in its query. These lines
  /// go to stdout, which a desktop session writes to the system journal, so
  /// no URL may appear in one.
  static String redactLogText(String text) =>
      text.replaceAll(_urlInLog, '<url>');

  static final RegExp _urlInLog = RegExp(r'[a-zA-Z][a-zA-Z0-9+.-]*://\S*');

  /// Fails the load in progress when libmpv reports it can't be opened.
  ///
  /// libmpv reports a source it cannot open (a missing file, an HTTP error, a
  /// refused connection) or a file it cannot recognize only as an error log
  /// and an idle core. Neither moves `buffering` back to false, which is the
  /// only thing that completes [_loadCompleter], so without this [load] (and
  /// with it just_audio's `setUrl`) never returns at all.
  ///
  /// The error carries fixed text, never libmpv's: libmpv's names the file, or
  /// the full stream URL with whatever credentials it holds. "Failed to open"
  /// counts only for a uri this load opened, so a late report about a source
  /// it replaced can't fail it. "Failed to recognize file format" names no
  /// source, so it counts only once this load's open has returned, after the
  /// one it replaced was stopped.
  void _failPendingLoad(String error) {
    final Completer<Duration?>? pending = _loadCompleter;
    if (pending == null || pending.isCompleted) return;
    final String? failedUri =
        RegExp(r'^Failed to open (.*)\.$').firstMatch(error)?[1];
    final String message;
    if (failedUri != null && _loadingUris.contains(failedUri)) {
      message = 'Source error';
    } else if (error == 'Failed to recognize file format.') {
      if (!_mediaOpened) {
        // `open`'s stop resets `buffering` to false and the start of the new
        // file sets it again, so a file still starting is this load's.
        _formatErrorDuringOpen = _player.state.buffering;
        return;
      }
      message = _unrecognizedFormat;
    } else {
      return;
    }
    pending.completeError(
      PlatformException(code: '$kErrorCode', message: message),
    );
  }

  static const String _unrecognizedFormat =
      'Unsupported audio: the file format was not recognized';

  /// Settles the load in progress from the player's state, once its `open`
  /// has returned.
  ///
  /// The report that settles a load (`buffering` back to false, a format
  /// error) can land while `open` is still running, and the listeners drop
  /// it then, since it could be about the source being replaced. For a small
  /// local file it is the only report, so the load waited forever. What it
  /// said is still in the player's state, read here once nothing older can
  /// write to it.
  void _settleAfterOpen() {
    final Completer<Duration?>? pending = _loadCompleter;
    if (pending == null || pending.isCompleted) return;
    final PlayerState state = _player.state;
    if (failsAfterOpen(
      formatErrorDuringOpen: _formatErrorDuringOpen,
      duration: state.duration,
    )) {
      pending.completeError(
        PlatformException(code: '$kErrorCode', message: _unrecognizedFormat),
      );
    } else if (readyAfterOpen(
      buffering: state.buffering,
      duration: state.duration,
      start: _currentMedia?.start,
      buffered: _bufferedPosition,
    )) {
      _processingState = ProcessingStateMessage.ready;
      pending.complete(_duration);
    }
  }

  /// Whether a load whose `open` just returned is ready already.
  ///
  /// `open` stops the source it replaces first, which resets the duration to
  /// zero, so a duration is this load's file, loaded. A clipped source is
  /// ready once the buffer is past its start, as the buffer listener has it.
  static bool readyAfterOpen({
    required bool buffering,
    required Duration duration,
    required Duration? start,
    required Duration buffered,
  }) =>
      !buffering &&
      duration > Duration.zero &&
      (start == null || buffered > start);

  /// Whether a buffer update makes a clipped source ready.
  ///
  /// libmpv can report its buffer once more after the end of the clip. That
  /// report must not turn the completed state back to ready, so a source that
  /// has ended stays ended until a seek or a new file clears `completed`.
  static bool readyOnBuffer({
    required bool buffering,
    required bool completed,
    required Duration? start,
    required Duration buffered,
  }) =>
      !buffering && !completed && start != null && buffered > start;

  /// Whether a load whose `open` just returned failed on a format error that
  /// landed during the open, about a file that started after the stop: it
  /// failed unless a file has loaded since (a duration).
  static bool failsAfterOpen({
    required bool formatErrorDuringOpen,
    required Duration duration,
  }) =>
      formatErrorDuringOpen && duration == Duration.zero;

  @override
  Future<LoadResponse> load(LoadRequest request) async {
    _logger.finest('load(${request.toMap()})');
    _mediaOpened = false;
    _formatErrorDuringOpen = false;
    _loadCompleter = Completer();
    // A failure can land while open() is still running, before anything
    // awaits the completer; it is still delivered to the await below.
    _loadCompleter!.future.ignore();
    _currentIndex = request.initialIndex ?? 0;
    _bufferedPosition = Duration.zero;
    _position = Duration.zero;
    _duration = null;
    _processingState = ProcessingStateMessage.loading;
    _errorCode = null;
    _errorMessage = null;
    _updatePlaybackEvent();

    if (request.audioSourceMessage is ConcatenatingAudioSourceMessage) {
      final audioSource =
          request.audioSourceMessage as ConcatenatingAudioSourceMessage;
      final playable = Playlist(
          audioSource.children.map(_convertAudioSourceIntoMediaKit).toList(),
          index: _currentIndex);
      _loadingUris = {for (final media in playable.medias) media.uri};

      await _player.open(playable, play: _playing);
    } else {
      final playable =
          _convertAudioSourceIntoMediaKit(request.audioSourceMessage);
      _loadingUris = {playable.uri};
      _logger.finest('playable is ${playable.toString()}');
      await _player.open(playable, play: _playing);
    }
    _mediaOpened = true;
    _settleAfterOpen();

    if (request.initialPosition != null) {
      _setPosition = _position = request.initialPosition!;
    }

    _updatePlaybackEvent();
    final duration = await _loadCompleter?.future;
    return LoadResponse(duration: duration);
  }

  @override
  Future<PlayResponse> play(PlayRequest request) async {
    _playing = true;
    if (_mediaOpened) {
      await _player.play();
    }
    return PlayResponse();
  }

  @override
  Future<PauseResponse> pause(PauseRequest request) async {
    _playing = false;
    if (_mediaOpened) {
      await _player.pause();
    }
    return PauseResponse();
  }

  @override
  Future<SetVolumeResponse> setVolume(SetVolumeRequest request) {
    return _player
        .setVolume(request.volume * 100.0)
        .then((value) => SetVolumeResponse());
  }

  @override
  Future<SetSpeedResponse> setSpeed(SetSpeedRequest request) {
    return _player.setRate(request.speed).then((_) => SetSpeedResponse());
  }

  @override
  Future<SetPitchResponse> setPitch(SetPitchRequest request) =>
      _player.setPitch(request.pitch).then((_) => SetPitchResponse());

  @override
  Future<SetLoopModeResponse> setLoopMode(SetLoopModeRequest request) async {
    await _player.setPlaylistMode(_loopModeToPlaylistMode(request.loopMode));
    return SetLoopModeResponse();
  }

  @override
  Future<SetShuffleModeResponse> setShuffleMode(
      SetShuffleModeRequest request) async {
    bool shuffling = request.shuffleMode != ShuffleModeMessage.none;
    await _player.setShuffle(shuffling);

    _dataController.add(PlayerDataMessage(
        shuffleMode:
            shuffling ? ShuffleModeMessage.all : ShuffleModeMessage.none));
    return SetShuffleModeResponse();
  }

  @override
  Future<SeekResponse> seek(SeekRequest request) async {
    _logger.finest('seek(${request.toMap()})');
    if (request.index != null) {
      await _player.jump(request.index!);
      if (!_playing) await _player.pause();
    }

    final position = request.position;
    if (position != null) {
      _position = position;

      final start = _currentMedia?.start;
      var nativePosition = position;
      if (start != null) nativePosition += start;
      if (_player.state.duration.inSeconds > 0) {
        await _player.seek(nativePosition);
      } else {
        _setPosition = nativePosition;
      }
    } else {
      _position = Duration.zero;
    }

    // reset position on seek
    _updatePlaybackEvent();
    return SeekResponse();
  }

  @override
  Future<ConcatenatingInsertAllResponse> concatenatingInsertAll(
      ConcatenatingInsertAllRequest request) async {
    // _logger.fine('concatenatingInsertAll(${request.toMap()})');
    for (final source in request.children) {
      await _player.add(_convertAudioSourceIntoMediaKit(source));

      final length = _player.state.playlist.medias.length;

      if (length == 0 || length == 1) continue;

      if (request.index < (length - 1) && request.index >= 0) {
        await _player.move(length, request.index);
      }
    }

    return ConcatenatingInsertAllResponse();
  }

  @override
  Future<ConcatenatingRemoveRangeResponse> concatenatingRemoveRange(
      ConcatenatingRemoveRangeRequest request) async {
    for (var i = request.startIndex; i < request.endIndex; i++) {
      await _player.remove(request.startIndex);
    }

    return ConcatenatingRemoveRangeResponse();
  }

  @override
  Future<ConcatenatingMoveResponse> concatenatingMove(
      ConcatenatingMoveRequest request) {
    return _player
        .move(
            request.currentIndex,
            // not sure why, but apparently there's an underlying difference between just_audio's move implementation
            // and media_kit, so let's fix it
            request.currentIndex > request.newIndex
                ? request.newIndex
                : request.newIndex + 1)
        .then((_) => ConcatenatingMoveResponse());
  }

  /// Release the resources used by this player.
  Future<void> release() async {
    _logger.info('releasing player resources');
    JustAudioMediaKit.livePlayers.remove(id);
    JustAudioMediaKit.livePlayersChanged.add(null);
    _mediaOpened = false;
    await _player.dispose();
    // cancel all stream subscriptions
    for (final StreamSubscription subscription in _streamSubscriptions) {
      unawaited(subscription.cancel());
    }
    _streamSubscriptions.clear();
  }

  /// Converts an [AudioSourceMessage] into a [Media] for playback
  Media _convertAudioSourceIntoMediaKit(AudioSourceMessage audioSource) {
    switch (audioSource) {
      case final UriAudioSourceMessage uriSource:
        return Media(uriSource.uri, httpHeaders: audioSource.headers);

      // removed because it doesn't seem to be actually working.
      // Related media-kit issue: https://github.com/media-kit/media-kit/issues/28
      // case final SilenceAudioSourceMessage silenceSource:
      //   // from https://github.com/bleonard252/just_audio_mpv/blob/main/lib/src/mpv_player.dart#L137
      //   return Media(
      //     'av://lavfi:anullsrc=d=${silenceSource.duration.inMilliseconds}ms',
      //     extras: {'overrideDuration': silenceSource.duration},
      //   );

      case final ClippingAudioSourceMessage clippingSource:
        return Media(clippingSource.child.uri,
            start: clippingSource.start, end: clippingSource.end);

      default:
        throw UnsupportedError(
            '${audioSource.runtimeType} is currently not supported');
    }
  }
}
