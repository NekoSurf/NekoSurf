import 'dart:async';
import 'dart:math';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_chan/chan/file_server_limit.dart';
import 'package:flutter_chan/media/video_audio.dart';
import 'package:flutter_chan/media/video_players.dart';
import 'package:flutter_chan/media/video_server.dart';
import 'package:flutter_chan/media/video_size.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

/// One video, shared by every place that shows it.
///
/// The inline post and the fullscreen viewer get the same [MediaVideo] for
/// a video ([obtain]), and so the same player: opening it fullscreen
/// continues it where it is, with sound, instead of loading it again.
///
/// Places that show the video say whether they want it playing ([want],
/// [unwant]); it plays while anyone does and the user hasn't paused it. The
/// player comes from [VideoPlayers] (four at most, app-wide, reused from
/// video to video) and plays
/// 4chan videos through [VideoServer], which streams them while it caches
/// them. When the player is taken for another video, or the app goes to
/// the background, it continues later where it was. While 4chan refuses
/// full-size files ([FileServerLimit]), it waits for its download and says
/// so ([waitingForServer]), then plays by itself once 4chan lets up. When
/// its download gets nowhere, it says so ([failed], [fileGone]) and gives its
/// player back; it plays by itself once more of it arrives, and tries again
/// when asked to ([retry]), or when it comes on screen again.
class MediaVideo extends ChangeNotifier {
  MediaVideo._(this.source, this._width, this._height) {
    _players.addListener(_sync);
    if (_served) {
      FileServerLimit.instance.addListener(_limitChanged);
      _trouble?.addListener(_troubleChanged);
    }
  }

  static final Map<String, MediaVideo> _all = <String, MediaVideo>{};

  /// The shared video for [source], a 4chan address or a file on the phone;
  /// give it back with [release]. The first to obtain it says how it starts.
  static MediaVideo obtain(
    String source, {
    int? width,
    int? height,
    bool muted = true,
  }) {
    final MediaVideo video = _all.putIfAbsent(source, () {
      return MediaVideo._(source, width, height).._muted = muted;
    });
    video._refs++;
    return video;
  }

  /// The video for [source] while something shows it, without obtaining it.
  static MediaVideo? showing(String source) => _all[source];

  // mpv reports bogus errors while it tries decoders, so
  // only a missing first frame counts. It may take longer while the video
  // is still arriving; that's checked before giving up.
  @visibleForTesting
  static Duration firstFrameTimeout = const Duration(seconds: 10);
  // Brief gaps in demand (the fullscreen viewer closing before the inline
  // post takes over) shouldn't stutter playback.
  static const Duration _pauseGrace = Duration(milliseconds: 250);
  static const Duration _positionStep = Duration(milliseconds: 50);

  final String source;
  // The players it plays with, kept: tests change VideoPlayers.instance.
  final VideoPlayers _players = VideoPlayers.instance;
  // Its size, when known: from the post, or found out from the file (see
  // _findSize).
  int? _width;
  int? _height;
  int _refs = 0;

  // Who wants it playing, whether they want sound or none at all, and how
  // much of it each of them shows.
  final Map<Object, ({bool audible, bool silent, double shown})> _demands =
      <Object, ({bool audible, bool silent, double shown})>{};
  bool _userPaused = false;
  // Without sound unless someone wants it audible (fullscreen) or the user
  // unmutes the inline video.
  bool _muted = true;
  double _rate = 1;
  // Held down to fast-forward (fastForwardStart), and whether it was
  // paused before.
  bool _fastForward = false;
  bool _pausedBeforeFastForward = false;
  bool _loop = true;
  // Reached its end without looping (the viewer's auto-advance). It stays
  // there till it's played again: it started over by itself whenever any
  // player was freed, and after the background it reopened at its end and
  // said it had ended again, which moved the viewer on.
  bool _ended = false;

  VideoLease? _lease;
  // Told to VideoServer, whose download for a watched video goes first.
  bool _watched = false;
  int _token = 0;
  bool _starting = false;
  bool _opened = false;
  bool _hasFirstFrame = false;
  bool _failed = false;
  bool _retried = false;
  Duration _resumeAt = Duration.zero;
  bool _resumePlaying = true;
  bool _playing = false;
  bool _buffering = false;
  Duration _duration = Duration.zero;

  final ValueNotifier<Duration> position = ValueNotifier<Duration>(
    Duration.zero,
  );

  /// Where the user is scrubbing to; null when not scrubbing.
  final ValueNotifier<Duration?> scrubPosition = ValueNotifier<Duration?>(null);

  Duration get shownPosition => scrubPosition.value ?? position.value;

  Listenable get progressChanged =>
      Listenable.merge([scrubPosition, position, loaded]);

  final StreamController<void> _completed = StreamController<void>.broadcast();
  final List<StreamSubscription<Object?>> _subs =
      <StreamSubscription<Object?>>[];
  Timer? _firstFrameTimer;
  Timer? _pauseTimer;

  bool _scrubbing = false;
  bool _playingBeforeScrub = false;
  Duration? _seekTarget;
  bool _seeking = false;

  // Playing the stream of its download, rather than a file on the phone.
  bool _streamed = false;
  // How far it has played, to tell a stream that broke off (_brokeOff);
  // null until it shows, and from a seek until it got there (_seekedTo).
  Duration? _playedTo;
  Duration? _seekedTo;
  // mpv ends and loops this close to a video's ends.
  static const Duration _nearEnds = Duration(seconds: 2);

  VideoController? get controller => _lease?.controller;
  bool get hasFirstFrame => _hasFirstFrame;

  /// The frame it shows now, as a JPEG; null before it has shown one, or
  /// when it has no player. mpv makes it on another thread, so playback
  /// doesn't wait.
  Future<Uint8List?> currentFrame() async {
    final VideoLease? lease = _lease;
    if (lease == null || !_hasFirstFrame) {
      return null;
    }
    try {
      return await lease.player.screenshot();
    } on Object {
      return null;
    }
  }

  bool get failed => _failed;

  // Why it isn't arriving; kept, as tests change VideoServer.instance.
  late final ValueListenable<VideoTrouble?>? _trouble = _served
      ? VideoServer.instance.troubleOf(source)
      : null;

  /// It failed because its file isn't there (anymore).
  bool get fileGone => _failed && _trouble?.value == VideoTrouble.gone;

  bool get isPlaying => _playing;
  bool get isBuffering => _buffering;

  /// Getting ready to show its first frame. Not while it waits for a free
  /// player: then it just shows the thumbnail.
  bool get isLoading =>
      !_failed &&
      !_hasFirstFrame &&
      _demands.isNotEmpty &&
      (_starting || _lease != null);
  Duration get duration => _duration;
  bool get muted => _muted;

  /// Waiting for its download while 4chan refuses full-size files: to
  /// start, or to go on once what has arrived has played.
  bool get waitingForServer =>
      _served &&
      !_failed &&
      _demands.isNotEmpty &&
      FileServerLimit.instance.limited &&
      (!_hasFirstFrame || _buffering) &&
      (downloadProgress?.value ?? 0) < 1;

  // 4chan videos, which stream through VideoServer.
  bool get _served => source.startsWith('http');

  /// The video reached its end (only without looping).
  Stream<void> get completed => _completed.stream;

  /// How much of the video has downloaded; only for 4chan videos.
  ValueListenable<double?>? get downloadProgress =>
      _served ? VideoServer.instance.progressOf(source) : null;

  /// Which parts of the video are here, as (start, end) fractions of it:
  /// behind the position on progress bars, like a stream's buffer. More
  /// than one after scrubbing ahead of the download.
  ValueListenable<List<(double, double)>> get loaded =>
      _served ? VideoServer.instance.loadedOf(source) : _allLoaded;

  static final ValueNotifier<List<(double, double)>> _allLoaded =
      ValueNotifier<List<(double, double)>>(const [(0, 1)]);

  set muted(bool value) {
    _muted = value;
    _applyVolume();
    notifyListeners();
  }

  /// [owner] shows the video and wants it playing, with sound if [audible];
  /// fullscreen but [silent], it's not heard, even unmuted in its post.
  /// [shown] is how much of it is on screen, from 0 to 1: with more videos
  /// on screen than players, the ones shown most play.
  void want(
    Object owner, {
    bool audible = false,
    bool silent = false,
    double shown = 1,
  }) {
    final ({bool audible, bool silent, double shown})? before = _demands[owner];
    _demands[owner] = (audible: audible, silent: silent, shown: shown);
    if (before == null) {
      _userPaused = false;
    }
    if (before?.audible != audible || before?.silent != silent) {
      _applyVolume();
    }
    _sync();
  }

  void unwant(Object owner) {
    if (_demands.remove(owner) == null) {
      return;
    }
    _applyVolume();
    _sync();
  }

  /// For [VideoPlayers]: fullscreen first, then the more of it is shown.
  double get _priority {
    double priority = 0;
    for (final demand in _demands.values) {
      priority = max(
        priority,
        demand.audible || demand.silent ? 2 : demand.shown,
      );
    }
    return priority;
  }

  void prefetch() {
    if (_served) {
      unawaited(VideoServer.instance.prefetch(source));
    }
  }

  /// The speed while held down to fast-forward, like YouTube's.
  static const double fastForwardRate = 2;

  double get _playbackRate => _fastForward ? fastForwardRate : _rate;

  /// The speed it plays at, besides fast-forwarding.
  void setRate(double rate) {
    _rate = rate;
    _applyRate();
  }

  void _applyRate() {
    _lease?.player.setRate(_playbackRate).catchError((_) {});
  }

  /// Plays it at [fastForwardRate] until [fastForwardEnd], even when it was
  /// paused. False when it can't yet (nothing shown).
  bool fastForwardStart() {
    final Player? player = _lease?.player;
    if (player == null || !_opened || !_hasFirstFrame || _scrubbing) {
      return false;
    }
    _fastForward = true;
    _pausedBeforeFastForward = !_playing;
    _applyRate();
    if (!_playing) {
      _resume(player);
    }
    notifyListeners();
    return true;
  }

  /// Back to its own speed, and paused again if it was.
  void fastForwardEnd() {
    if (!_fastForward) {
      return;
    }
    _fastForward = false;
    _applyRate();
    if (_pausedBeforeFastForward) {
      _lease?.player.pause().catchError((_) {});
    }
    notifyListeners();
  }

  // mpv's loop-file, which seeks back to the file's start. Looping the
  // playlist reloads the file each time, and every load starts at
  // [Media.start]: a resumed video then looped back to where it resumed.
  PlaylistMode get _playlistMode =>
      _loop ? PlaylistMode.single : PlaylistMode.none;

  void setLoop(bool loop) {
    _loop = loop;
    if (loop) {
      // Looping again (back in its post): it goes on from the top.
      restartIfFinished();
    }
    _lease?.player.setPlaylistMode(_playlistMode).catchError((_) {});
  }

  void togglePlay() {
    final Player? player = _lease?.player;
    if (_playing) {
      _userPaused = true;
      player?.pause().catchError((_) {});
      return;
    }
    _userPaused = false;
    if (player != null && _opened) {
      _resume(player);
    } else {
      _sync();
    }
  }

  /// Plays it on [player], from the top if it had finished.
  void _resume(Player player) {
    restartIfFinished();
    player.play().catchError((_) {});
  }

  /// Back to the start if it had finished, to play from the top next.
  void restartIfFinished() {
    final Player? player = _lease?.player;
    if (player == null) {
      // Its player was taken at its end: it reopens from the top, and
      // plays. It reopened at its end, ended again at once, and the
      // viewer moved on by itself.
      if (_ended) {
        _ended = false;
        _resumeAt = Duration.zero;
        _resumePlaying = true;
      }
      return;
    }
    if (_ended || player.state.completed) {
      _ended = false;
      _sought(Duration.zero);
      player.seek(Duration.zero).catchError((_) {});
    }
  }

  void release(Object owner) {
    unwant(owner);
    if (--_refs > 0) {
      return;
    }
    _all.remove(source);
    _players.removeListener(_sync);
    if (_served) {
      FileServerLimit.instance.removeListener(_limitChanged);
      _trouble?.removeListener(_troubleChanged);
    }
    _token++;
    _pauseTimer?.cancel();
    _setWatched(false);
    _detach();
    _lease?.release();
    _lease = null;
    VideoAudio.instance.setHeard(this, false);
    unawaited(_completed.close());
    position.dispose();
    scrubPosition.dispose();
    dispose();
  }

  void scrubStart() {
    final Player? player = _lease?.player;
    if (player == null || !_opened) {
      return;
    }
    _scrubbing = true;
    _playingBeforeScrub = _playing;
    if (_ended) {
      // Taken back from its end: it waits there to be played, rather than
      // starting from the top when it is.
      _ended = false;
      _userPaused = true;
    }
    _playedTo = null;
    scrubPosition.value = position.value;
    player.pause().catchError((_) {});
  }

  void scrubTo(Duration target) {
    if (!_scrubbing) {
      return;
    }
    scrubPosition.value = _clamp(target);
    _seekTarget = scrubPosition.value;
    unawaited(_pumpSeeks());
  }

  Future<void> scrubEnd() async {
    if (!_scrubbing) {
      return;
    }
    final Duration? target = scrubPosition.value;
    _seekTarget = target;
    await _pumpSeeks();
    _scrubbing = false;
    if (target != null) {
      position.value = target;
      _sought(target);
    }
    scrubPosition.value = null;
    if (_playingBeforeScrub && !_userPaused && _demands.isNotEmpty) {
      _lease?.player.play().catchError((_) {});
    }
  }

  /// Seeks to the latest target, one seek at a time, so mpv isn't flooded
  /// but always ends up where the finger is.
  Future<void> _pumpSeeks() async {
    if (_seeking) {
      return;
    }
    _seeking = true;
    try {
      while (_seekTarget != null) {
        final Duration target = _seekTarget!;
        _seekTarget = null;
        try {
          await _lease?.player.seek(target);
        } catch (_) {}
      }
    } finally {
      _seeking = false;
    }
  }

  void _sought(Duration target) {
    _playedTo = null;
    _seekedTo = target;
  }

  /// Whether it stopped at [_playedTo] because its stream broke off, not at
  /// its end. mpv gives up on a stream that ends or stalls (the download
  /// failed, or 4chan refuses it for minutes), takes what it has for all of
  /// the video, and would loop that until it's sought past it.
  bool get _brokeOff {
    final Duration? playedTo = _playedTo;
    return _streamed &&
        playedTo != null &&
        _duration > Duration.zero &&
        _duration - playedTo > _nearEnds;
  }

  /// Keeps [_playedTo] at [value]; whether it's instead back at the start
  /// from where its stream broke off.
  bool _loopedEarly(Duration value) {
    if (!_hasFirstFrame) {
      return false;
    }
    if (_seekedTo case final Duration target) {
      // mpv may still report where it was.
      if ((value - target).abs() > const Duration(seconds: 1)) {
        return false;
      }
      _seekedTo = null;
    }
    final Duration? playedTo = _playedTo;
    if (playedTo != null &&
        value < playedTo &&
        value < _nearEnds &&
        playedTo - value > const Duration(milliseconds: 500) &&
        _brokeOff) {
      return true;
    }
    _playedTo = value;
    return false;
  }

  /// Opens it again where its stream broke off: from the finished file, or
  /// a new stream that waits for the rest.
  void _reopen() {
    final VideoLease? lease = _lease;
    final Duration? playedTo = _playedTo;
    if (lease == null || playedTo == null) {
      return;
    }
    debugPrint('Stream broke off at $playedTo of $_duration [$source]');
    _resumeAt = playedTo;
    _resumePlaying = !_userPaused;
    position.value = playedTo;
    _dropPlayer();
    lease.release();
    notifyListeners();
    _sync();
  }

  Duration _clamp(Duration value) {
    if (value < Duration.zero) {
      return Duration.zero;
    }
    if (_duration > Duration.zero && value > _duration) {
      return _duration;
    }
    return value;
  }

  double get _volume => _demands.values.any((demand) => demand.silent)
      ? 0
      : _demands.values.any((demand) => demand.audible) || !_muted
      ? 100
      : 0;

  void _applyVolume() {
    _lease?.player.setVolume(_volume).catchError((_) {});
    _updateHeard();
  }

  /// Tells iPhone's audio whether this is heard: it plays with sound for
  /// someone, so other apps' sound stops for it (see [VideoAudio]).
  void _updateHeard() {
    VideoAudio.instance.setHeard(
      this,
      _lease != null && _demands.isNotEmpty && _volume > 0,
    );
  }

  /// Brings the player in line with who wants the video. Also runs when
  /// [VideoPlayers] freed a player or the app is back from the background.
  void _sync() {
    final VideoLease? lease = _lease;
    final bool wanted = _demands.isNotEmpty;
    _updateHeard();

    if (!wanted) {
      final bool active = _watched || (lease?.wanted ?? false);
      // The next video may take the player right away: a video scrolled
      // away otherwise held it through the grace, while the one scrolling
      // in waited on its thumbnail. It keeps playing meanwhile, so closing
      // fullscreen hands it to the post without a hitch.
      lease?.priority = 0;
      if (active && !_pauseTimerActive) {
        _pauseTimer = Timer(_pauseGrace, () {
          if (_demands.isNotEmpty) {
            return;
          }
          _setWatched(false);
          if (lease != null && _lease == lease) {
            lease.player.pause().catchError((_) {});
          }
        });
      }
      return;
    }

    _pauseTimer?.cancel();
    _setWatched(true);
    if (lease == null) {
      unawaited(_start());
      return;
    }
    lease.priority = _priority;
    if (!_hasFirstFrame && !(_firstFrameTimer?.isActive ?? false)) {
      _armFirstFrameTimer(lease);
    }
    if (_opened &&
        !_userPaused &&
        !_scrubbing &&
        !_ended &&
        !lease.player.state.playing) {
      lease.player.play().catchError((_) {});
    }
  }

  bool get _pauseTimerActive => _pauseTimer?.isActive ?? false;

  void _setWatched(bool watched) {
    if (!_served || watched == _watched) {
      return;
    }
    _watched = watched;
    if (watched) {
      // On screen (again): one that failed gets another chance.
      _failed = false;
      _retried = false;
      VideoServer.instance.watch(source);
    } else {
      VideoServer.instance.unwatch(source);
    }
  }

  /// What a 4chan video is played from; tests set their own.
  @visibleForTesting
  static Future<String> Function(String url) served = (String url) =>
      VideoServer.instance.source(url);

  Future<String> _mediaSource() async => _served ? served(source) : source;

  void _limitChanged() {
    if (!FileServerLimit.instance.limited) {
      // mpv waits a minute at most for a stream, so one opened while 4chan
      // refused it may have given up: it opens again, now that it loads.
      final VideoLease? lease = _lease;
      if (lease != null && !_hasFirstFrame) {
        _dropPlayer();
        lease.release();
      }
      _sync();
    }
    notifyListeners();
  }

  /// Its download gets nowhere, or it's fine again: more of it arrived, or a
  /// new one started.
  void _troubleChanged() {
    if (_trouble?.value == null) {
      if (_failed) {
        _failed = false;
        _retried = false;
        _sync();
        notifyListeners();
      }
      return;
    }
    // What it plays from the stream so far goes on (see _brokeOff).
    if (!_hasFirstFrame) {
      // Its player would wait for nothing; another video may play on it.
      final VideoLease? lease = _lease;
      _dropPlayer();
      lease?.release();
      _failed = true;
    }
    notifyListeners();
  }

  Future<void> _start() async {
    if (_starting || _failed || _lease != null || _demands.isEmpty) {
      return;
    }
    // Every player plays a video shown about as much or more; _sync runs
    // again when that changes.
    if (!_players.canAcquire(_priority)) {
      return;
    }
    _starting = true;
    final int token = ++_token;

    try {
      final String media = await _mediaSource();
      if (token != _token || _demands.isEmpty) {
        return;
      }
      // Not streamed while 4chan refuses it: mpv would give up on the
      // stream. Its download waits meanwhile; _limitChanged starts it.
      if (media.startsWith('http') && FileServerLimit.instance.limited) {
        _starting = false;
        notifyListeners();
        return;
      }
      // Nor while nothing arrives; _troubleChanged starts it.
      if (media.startsWith('http') && _trouble?.value != null) {
        _starting = false;
        _failed = true;
        notifyListeners();
        return;
      }
      if (_players.sizesUpFront &&
          !_served &&
          (_width == null || _height == null)) {
        await _findSize();
        if (token != _token || _demands.isEmpty) {
          return;
        }
      }
      // Not before the first await: want() runs during builds.
      notifyListeners();

      final VideoLease? lease = _players.acquire(
        onEvicted: _onEvicted,
        priority: _priority,
        width: _width,
        height: _height,
      );
      // Taken meanwhile; _sync runs again when one is freed.
      if (lease == null) {
        _starting = false;
        notifyListeners();
        return;
      }
      _lease = lease;
      _streamed = media.startsWith('http');
      _updateHeard();
      _attach(lease, token);
      notifyListeners();

      final bool opened = await lease.open(
        // mpv starts there itself: a seek right after open() is dropped
        // while the stream is still loading, which restarted videos from
        // the top.
        Media(media, start: _resumeAt > Duration.zero ? _resumeAt : null),
        setUp: (Player player) async {
          await player.setVolume(_volume);
          await player.setRate(_playbackRate);
          await player.setPlaylistMode(_playlistMode);
        },
      );
      if (!opened || token != _token) {
        return;
      }
      _opened = true;
      if (_demands.isNotEmpty && !_userPaused && _resumePlaying) {
        await lease.player.play();
      }
      _resumePlaying = true;
    } catch (error) {
      if (token == _token) {
        debugPrint('Video failed to open [$source]: $error');
        _fail();
      }
    } finally {
      if (token == _token) {
        _starting = false;
      }
    }
  }

  void _attach(VideoLease lease, int token) {
    final Player player = lease.player;
    bool current() => token == _token && _lease == lease;

    lease.firstFrame.then((_) {
      if (current()) {
        _firstFrameTimer?.cancel();
        _retried = false;
        _hasFirstFrame = true;
        notifyListeners();
      }
    });
    _armFirstFrameTimer(lease);

    Duration lastPosition = Duration.zero;
    _subs
      ..add(
        player.stream.playing.listen((bool playing) {
          if (current() && playing != _playing) {
            _playing = playing;
            notifyListeners();
          }
        }),
      )
      ..add(
        player.stream.buffering.listen((bool buffering) {
          if (current() && buffering != _buffering) {
            _buffering = buffering;
            notifyListeners();
          }
        }),
      )
      ..add(
        player.stream.duration.listen((Duration duration) {
          if (current() && duration != _duration) {
            _duration = duration;
            notifyListeners();
          }
        }),
      )
      ..add(
        player.stream.position.listen((Duration value) {
          if (!current() || _scrubbing) {
            return;
          }
          if (_loopedEarly(value)) {
            _reopen();
            return;
          }
          if ((value - lastPosition).abs() >= _positionStep ||
              value < lastPosition) {
            lastPosition = value;
            position.value = value;
          }
        }),
      )
      ..add(
        player.stream.completed.listen((bool completed) {
          if (current() && completed && !_loop && !_ended) {
            if (_brokeOff) {
              _reopen();
              return;
            }
            _ended = true;
            _completed.add(null);
          }
        }),
      )
      ..add(
        // Only logged: some are bogus (see firstFrameTimeout), but they
        // explain a video that then doesn't play.
        player.stream.error.listen((String error) {
          if (current()) {
            debugPrint('mpv error [$source]: $error');
          }
        }),
      );
  }

  void _armFirstFrameTimer(VideoLease lease) {
    _firstFrameTimer?.cancel();
    _firstFrameTimer = Timer(firstFrameTimeout, () {
      if (_lease != lease || _hasFirstFrame || _demands.isEmpty) {
        return;
      }
      // Not broken: still arriving over a slow connection, or refused by
      // 4chan for now. If that gets nowhere, its download says so (see
      // _troubleChanged).
      if (_served && VideoServer.instance.isDownloading(source)) {
        _armFirstFrameTimer(lease);
        return;
      }
      debugPrint(
        'Video showed no frame within '
        '${firstFrameTimeout.inSeconds}s [$source]',
      );
      _fail();
    });
  }

  void _detach() {
    _opened = false;
    _firstFrameTimer?.cancel();
    for (final StreamSubscription<Object?> sub in _subs) {
      unawaited(sub.cancel());
    }
    _subs.clear();
  }

  void _onEvicted() {
    final VideoLease? lease = _lease;
    if (lease == null) {
      return;
    }
    if (_hasFirstFrame) {
      // Sent back to the start from its end (restartIfFinished) before
      // mpv said it got there: from the top. Reopened at its end, it ended
      // again at once. One still ended reopens there, and stays.
      final PlayerState state = lease.player.state;
      _resumeAt = state.completed && !_ended ? Duration.zero : state.position;
      _resumePlaying = !_userPaused && !_ended;
    }
    _dropPlayer();
    notifyListeners();
  }

  void _dropPlayer() {
    _token++;
    _starting = false;
    _detach();
    _lease = null;
    _hasFirstFrame = false;
    _playedTo = null;
    _seekedTo = null;
    _playing = false;
    _buffering = false;
    _updateHeard();
  }

  /// Sizes of video files found so far: a saved video keeps its size.
  static final Map<String, VideoSize> _foundSizes = <String, VideoSize>{};

  /// How a file's size is found; tests set their own.
  @visibleForTesting
  static Future<VideoSize?> Function(String path) findSize = probeVideoSize;

  /// Finds the size of a video on the phone shown without one (a saved
  /// video): its player is sized for it up front on iPhone, where media_kit
  /// otherwise asked mpv for it from its render thread as it drew, which
  /// can lock up (see VideoPlayers.sizesUpFront).
  Future<void> _findSize() async {
    VideoSize? size = _foundSizes[source];
    if (size == null) {
      try {
        size = await findSize(source);
      } catch (_) {}
      if (size == null) {
        return;
      }
      _foundSizes[source] = size;
    }
    _width = size.width;
    _height = size.height;
  }

  void _fail() {
    final VideoLease? lease = _lease;
    _dropPlayer();
    // Not kept for the next video: it may be what broke.
    lease?.release(broke: true);

    if (!_retried) {
      _retried = true;
      notifyListeners();
      _sync();
      return;
    }
    _failed = true;
    notifyListeners();
  }

  /// Tries again. What has arrived of it stays, to go on from, unless that's
  /// all of it: then the copy may be broken, and it's downloaded again.
  Future<void> retry() async {
    if (_served) {
      if (downloadProgress?.value == 1) {
        await VideoServer.instance.evict(source);
      } else {
        VideoServer.instance.tryAgain(source);
      }
    }
    _failed = false;
    _retried = false;
    notifyListeners();
    _sync();
  }
}

class MediaVideoView extends StatelessWidget {
  const MediaVideoView({
    super.key,
    required this.video,
    required this.thumbnail,
    this.fit = BoxFit.contain,
    this.indicatorSize = 26,
    this.wakelock = false,
  });

  final MediaVideo video;
  final Widget thumbnail;
  final BoxFit fit;
  final double indicatorSize;

  /// Keeps the screen on while it plays. The lock is global and each view
  /// toggles it, so only the fullscreen viewer takes it.
  final bool wakelock;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: video,
      builder: (context, _) {
        final VideoController? controller = video.controller;

        return Stack(
          fit: StackFit.expand,
          children: [
            thumbnail,
            if (controller != null)
              AnimatedOpacity(
                opacity: video.hasFirstFrame ? 1 : 0,
                duration: const Duration(milliseconds: 150),
                child: Video(
                  // A new one for each player: media_kit's Video only
                  // listens to the player it started with, and hid the next
                  // one's picture when the video changed player within a
                  // frame (its retry, or reopening once 4chan lets up).
                  key: ObjectKey(controller),
                  controller: controller,
                  fit: fit,
                  // No controls: media_kit's NoVideoControls is an untyped null.
                  controls: null,
                  // Not black: the bars around the video show what's behind it
                  // (the blurred thumbnail in fullscreen).
                  fill: Colors.transparent,
                  wakelock: wakelock,
                  // VideoPlayers already handles the background.
                  pauseUponEnteringBackgroundMode: false,
                ),
              ),
            if (video.waitingForServer)
              Center(
                child: _MediaLabel(
                  icon: CupertinoIcons.hourglass,
                  text: '4chan is limiting downloads',
                  size: indicatorSize,
                ),
              )
            else if (video.fileGone)
              Center(
                child: _MediaLabel(
                  icon: CupertinoIcons.trash,
                  // An archive may never have had it.
                  text: isFullFile(Uri.parse(video.source))
                      ? 'File deleted'
                      : 'File not found',
                  size: indicatorSize,
                ),
              )
            else if (video.failed)
              Center(
                child: GestureDetector(
                  onTap: video.retry,
                  child: Container(
                    padding: EdgeInsets.all(indicatorSize * 0.4),
                    decoration: const BoxDecoration(
                      color: Colors.black54,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      CupertinoIcons.arrow_counterclockwise,
                      color: Colors.white,
                      size: indicatorSize * 0.8,
                    ),
                  ),
                ),
              )
            else if (video.isLoading ||
                (video.hasFirstFrame && video.isBuffering))
              Center(child: _LoadingIndicator(size: indicatorSize)),
          ],
        );
      },
    );
  }
}

/// Why a video doesn't start or stopped to load: 4chan refuses full-size
/// files for now (it plays by itself once 4chan lets up), or its file is
/// gone.
class _MediaLabel extends StatelessWidget {
  const _MediaLabel({
    required this.icon,
    required this.text,
    required this.size,
  });

  final IconData icon;
  final String text;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.6),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: Colors.white, size: size * 0.6),
            SizedBox(width: size * 0.25),
            Flexible(
              child: Text(
                text,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: size * 0.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A spinner, once loading or buffering takes a moment: a video that
/// starts right away (from the cache, or on a fast connection) goes
/// straight from its thumbnail to playing. Download progress showed here
/// too, but the video starts long before the download is done, so it only
/// flashed by; once it plays, the progress bar shows what has loaded.
class _LoadingIndicator extends StatefulWidget {
  const _LoadingIndicator({required this.size});

  final double size;

  @override
  State<_LoadingIndicator> createState() => _LoadingIndicatorState();
}

class _LoadingIndicatorState extends State<_LoadingIndicator> {
  static const Duration _delay = Duration(milliseconds: 300);

  bool _shown = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(_delay, () => setState(() => _shown = true));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedOpacity(
      opacity: _shown ? 1 : 0,
      duration: const Duration(milliseconds: 150),
      child: CupertinoActivityIndicator(radius: widget.size / 2.4),
    );
  }
}
