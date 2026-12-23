import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_chan/media/media_video.dart';
import 'package:flutter_chan/media/video_players.dart';
import 'package:flutter_chan/media/video_size.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_player.dart';

// Each test's videos have sources of their own: MediaVideo keeps videos and
// found sizes by source, app-wide.
int _sources = 0;

/// Fake players for the videos a test obtains ([obtain]), which [end]
/// releases, so no timer is left behind.
class _Videos {
  _Videos({bool sizesUpFront = false}) {
    players = VideoPlayers(
      create: outputs.create,
      sizesUpFront: sizesUpFront,
      reuses: true,
    );
    // Videos take the players there are as they're made.
    VideoPlayers.instance = players;
    addTearDown(() async {
      if (_ended) {
        return;
      }
      // A test that failed midway.
      for (final MediaVideo video in _held.reversed.toList()) {
        video.release(_nobody);
      }
      await Future<void>.delayed(Duration.zero);
      players.dispose();
    });
  }

  static const Object _nobody = Object();

  final FakeOutputs outputs = FakeOutputs();
  late final VideoPlayers players;
  // One for each time a video was obtained and not yet released.
  final List<MediaVideo> _held = <MediaVideo>[];
  bool _ended = false;

  /// A video on the phone, new to this test.
  MediaVideo obtain(String name, {int? width, int? height}) =>
      again('/videos/${_sources++}-$name.webm', width: width, height: height);

  MediaVideo again(String source, {int? width, int? height}) {
    final MediaVideo video = MediaVideo.obtain(
      source,
      width: width,
      height: height,
    );
    _held.add(video);
    return video;
  }

  void release(MediaVideo video, Object owner) {
    _held.remove(video);
    video.release(owner);
  }

  /// The output whose player has [video] open.
  FakeOutput outputOf(MediaVideo video) => outputs.created.lastWhere(
    (FakeOutput output) =>
        output.player.opened.isNotEmpty &&
        output.player.opened.last.uri == video.source,
  );

  Future<void> end(WidgetTester tester) async {
    _ended = true;
    for (final MediaVideo video in _held.reversed.toList()) {
      video.release(_nobody);
    }
    _held.clear();
    await tester.pump();
    players.dispose();
  }
}

/// Lets what's started run: opening (a reused player sized up front waits
/// for a frame) and the player's events.
Future<void> _settle(WidgetTester tester) async {
  for (int i = 0; i < 3; i++) {
    await tester.pump();
  }
}

/// What [output] was asked to do since [mark] calls.
List<String> _since(FakeOutput output, int mark) => output.calls.sublist(mark);

const Duration _s3 = Duration(seconds: 3);
const Duration _s10 = Duration(seconds: 10);

void main() {
  testWidgets('the same source is one video', (tester) async {
    final _Videos videos = _Videos();
    final MediaVideo a = videos.obtain('a');
    final MediaVideo again = videos.again(a.source);
    expect(again, same(a));

    // Still held once.
    videos.release(again, 'viewer');
    final MediaVideo third = videos.again(a.source);
    expect(third, same(a));

    videos.release(third, 'viewer');
    videos.release(a, 'post');
    final MediaVideo fresh = videos.again(a.source);
    expect(fresh, isNot(same(a)));
    await videos.end(tester);
  });

  testWidgets('wanting it starts and plays it', (tester) async {
    final _Videos videos = _Videos();
    final MediaVideo video = videos.obtain('a');
    expect(videos.outputs.created, isEmpty);

    video.want('post');
    await _settle(tester);
    final FakeOutput output = videos.outputs.created.single;
    expect(output.calls, <String>[
      'volume 0',
      'rate 1.0',
      'playlistMode single',
      'open ${video.source}',
      'play',
    ]);
    // The video starts at the top.
    expect(output.player.opened.single.start, isNull);
    expect(video.isPlaying, isTrue);
    expect(video.isLoading, isTrue);
    expect(video.hasFirstFrame, isFalse);
    expect(video.controller, same(output.controller));

    output.showFirstFrame();
    await _settle(tester);
    expect(video.hasFirstFrame, isTrue);
    expect(video.isLoading, isFalse);
    await videos.end(tester);
  });

  testWidgets('unwanted, it frees its player at once and pauses after a '
      'moment', (tester) async {
    final _Videos videos = _Videos();
    final List<MediaVideo> four = <MediaVideo>[
      for (final String name in <String>['a', 'b', 'c', 'd'])
        videos.obtain(name),
    ];
    for (final MediaVideo video in four) {
      video.want('post');
    }
    await _settle(tester);
    for (final MediaVideo video in four) {
      videos.outputOf(video).showFirstFrame();
    }
    await _settle(tester);
    expect(videos.players.canAcquire(0.5), isFalse);

    final MediaVideo a = four[0];
    final FakePlayer player = videos.outputOf(a).player;
    a.unwant('post');
    // Another video may take it right away...
    expect(videos.players.canAcquire(0.5), isTrue);
    // ...but it plays on meanwhile.
    await tester.pump(const Duration(milliseconds: 249));
    expect(player.state.playing, isTrue);
    expect(a.isPlaying, isTrue);
    await tester.pump(const Duration(milliseconds: 1));
    expect(player.calls.last, 'pause');
    expect(player.state.playing, isFalse);
    expect(a.isPlaying, isFalse);

    // Wanted again within the moment, it doesn't pause.
    final MediaVideo b = four[1];
    final FakeOutput bOutput = videos.outputOf(b);
    final int mark = bOutput.calls.length;
    b.unwant('post');
    await tester.pump(const Duration(milliseconds: 100));
    b.want('post');
    await tester.pump(const Duration(milliseconds: 500));
    expect(_since(bOutput, mark), isNot(contains('pause')));
    expect(b.isPlaying, isTrue);
    await videos.end(tester);
  });

  testWidgets('is heard while someone wants it audible, or it is unmuted', (
    tester,
  ) async {
    final _Videos videos = _Videos();
    final MediaVideo video = videos.obtain('a');
    video.want('post');
    await _settle(tester);
    final FakePlayer player = videos.outputOf(video).player;
    expect(player.state.volume, 0);

    video.want('viewer', audible: true);
    expect(player.state.volume, 100);
    video.unwant('viewer');
    expect(player.state.volume, 0);

    video.muted = false;
    expect(player.state.volume, 100);
    video.muted = true;
    expect(player.state.volume, 0);

    // Muted in the viewer, it isn't heard even if it is in its post.
    video
      ..muted = false
      ..want('viewer', silent: true);
    expect(player.state.volume, 0);
    video.want('viewer', audible: true);
    expect(player.state.volume, 100);
    video
      ..unwant('viewer')
      ..muted = true;

    // Opened for someone who wants sound, it starts with it.
    final MediaVideo loud = videos.obtain('loud');
    loud.want('viewer', audible: true);
    await _settle(tester);
    expect(videos.outputOf(loud).calls.first, 'volume 100');
    await videos.end(tester);
  });

  testWidgets('a video that shows nothing is tried once more with a new '
      'player, then fails until retried', (tester) async {
    final _Videos videos = _Videos();
    final MediaVideo video = videos.obtain('a');
    video.want('post');
    await _settle(tester);
    final FakeOutput first = videos.outputs.created.single;
    expect(video.isLoading, isTrue);

    await tester.pump(const Duration(seconds: 9));
    expect(first.disposed, isFalse);
    await tester.pump(const Duration(seconds: 1));
    await _settle(tester);
    // Not kept for the next video: it may be what broke.
    expect(first.disposed, isTrue);
    expect(first.calls, isNot(contains('stop')));
    expect(videos.outputs.created, hasLength(2));
    final FakeOutput second = videos.outputs.created[1];
    expect(second.player.opened.single.uri, video.source);
    expect(video.failed, isFalse);
    expect(video.isLoading, isTrue);

    await tester.pump(_s10);
    await _settle(tester);
    expect(second.disposed, isTrue);
    expect(video.failed, isTrue);
    expect(video.isLoading, isFalse);
    expect(video.controller, isNull);

    // No more tries by itself.
    await tester.pump(const Duration(seconds: 30));
    expect(videos.outputs.created, hasLength(2));

    await video.retry();
    await _settle(tester);
    expect(video.failed, isFalse);
    expect(videos.outputs.created, hasLength(3));
    final FakeOutput third = videos.outputs.created[2];
    third.showFirstFrame();
    await _settle(tester);
    expect(video.hasFirstFrame, isTrue);
    expect(video.isPlaying, isTrue);
    await videos.end(tester);
  });

  testWidgets('its player taken after its first frame, it goes on later '
      'where it was', (tester) async {
    final _Videos videos = _Videos();
    final MediaVideo a = videos.obtain('a');
    a.want('post', shown: 0.5);
    await _settle(tester);
    final FakeOutput output = videos.outputOf(a);
    output.showFirstFrame();
    output.player.emitDuration(_s10);
    output.player.emitPosition(_s3);
    await _settle(tester);
    expect(a.position.value, _s3);

    for (final String name in <String>['b', 'c', 'd']) {
      videos.obtain(name).want('post');
    }
    await _settle(tester);
    // Shown clearly more than a.
    final MediaVideo e = videos.obtain('e');
    e.want('post');
    await _settle(tester);
    expect(videos.outputOf(e), same(output));
    expect(videos.outputs.created, hasLength(4));
    expect(a.hasFirstFrame, isFalse);
    expect(a.isPlaying, isFalse);
    expect(a.controller, isNull);

    final int mark = output.calls.length;
    videos.release(e, 'post');
    await _settle(tester);
    expect(videos.outputOf(a), same(output));
    expect(output.player.opened.last.start, _s3);
    expect(
      _since(output, mark),
      containsAllInOrder(<String>['open ${a.source} at 3000ms', 'play']),
    );
    output.showFirstFrame();
    await _settle(tester);
    expect(a.hasFirstFrame, isTrue);
    expect(a.isPlaying, isTrue);
    await videos.end(tester);
  });

  group('a stream that broke off', () {
    /// A 4chan video playing from a stream, [_s10] long, [_s3] in.
    Future<(MediaVideo, FakeOutput)> playing(
      WidgetTester tester,
      _Videos videos,
    ) async {
      final Future<String> Function(String) served = MediaVideo.served;
      addTearDown(() => MediaVideo.served = served);
      MediaVideo.served = (_) async => 'http://127.0.0.1/a.webm';
      final MediaVideo a = videos.again(
        'https://i.4cdn.org/g/${_sources++}.webm',
      )..want('post');
      await _settle(tester);
      final FakeOutput output = videos.outputs.created.single;
      output.showFirstFrame();
      output.player.emitDuration(_s10);
      await _settle(tester);
      output.player.emitPosition(_s3);
      await _settle(tester);
      return (a, output);
    }

    testWidgets('is opened again where it did, not looped', (tester) async {
      final _Videos videos = _Videos();
      final (MediaVideo a, FakeOutput output) = await playing(tester, videos);
      output.player.emitPosition(Duration.zero);
      await _settle(tester);
      expect(output.player.opened, hasLength(2));
      expect(output.player.opened.last.start, _s3);

      // From where it goes on, nothing is wrong: it isn't opened again.
      output.showFirstFrame();
      await _settle(tester);
      output.player.emitPosition(_s3);
      await _settle(tester);
      expect(output.player.opened, hasLength(2));
      expect(a.isPlaying, isTrue);
      await videos.end(tester);
    });

    testWidgets("isn't said to have ended", (tester) async {
      final _Videos videos = _Videos();
      final (MediaVideo a, FakeOutput output) = await playing(tester, videos);
      int ended = 0;
      a.completed.listen((_) => ended++);
      a.setLoop(false);
      output.player.emitCompleted(true);
      await _settle(tester);
      expect(ended, 0);
      expect(output.player.opened.last.start, _s3);
      await videos.end(tester);
    });

    testWidgets('one that played to its end loops as ever', (tester) async {
      final _Videos videos = _Videos();
      final (_, FakeOutput output) = await playing(tester, videos);
      output.player.emitPosition(const Duration(milliseconds: 9900));
      output.player.emitPosition(Duration.zero);
      await _settle(tester);
      expect(output.player.opened, hasLength(1));
      await videos.end(tester);
    });

    testWidgets('scrubbing back to the start is no break', (tester) async {
      final _Videos videos = _Videos();
      final (MediaVideo a, FakeOutput output) = await playing(tester, videos);
      output.player.holdSeeks = true;
      a.scrubStart();
      a.scrubTo(Duration.zero);
      final Future<void> scrubbed = a.scrubEnd();
      // Where it was, reported as the seek starts.
      output.player.emitPosition(_s3);
      output.player.finishSeek();
      await _settle(tester);
      if (output.player.pendingSeeks > 0) {
        output.player.finishSeek();
      }
      await scrubbed;
      await _settle(tester);
      expect(output.player.opened, hasLength(1));
      await videos.end(tester);
    });
  });

  testWidgets('after the background it goes on where it was, unless the '
      'user paused it', (tester) async {
    final _Videos videos = _Videos();
    final MediaVideo playing = videos.obtain('playing');
    final MediaVideo paused = videos.obtain('paused');
    playing.want('post');
    paused.want('post');
    await _settle(tester);
    for (final MediaVideo video in <MediaVideo>[playing, paused]) {
      final FakeOutput output = videos.outputOf(video);
      output.showFirstFrame();
      output.player.emitDuration(_s10);
      output.player.emitPosition(_s3);
    }
    await _settle(tester);
    paused.togglePlay();
    await _settle(tester);
    expect(paused.isPlaying, isFalse);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await _settle(tester);
    expect(playing.controller, isNull);
    expect(paused.controller, isNull);
    expect(videos.outputs.created.every((FakeOutput o) => o.disposed), isTrue);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await _settle(tester);
    expect(videos.outputs.created, hasLength(4));
    final FakeOutput playingOutput = videos.outputOf(playing);
    final FakeOutput pausedOutput = videos.outputOf(paused);
    expect(playingOutput.disposed, isFalse);
    expect(playingOutput.player.opened.single.start, _s3);
    expect(pausedOutput.player.opened.single.start, _s3);
    expect(playingOutput.calls.last, 'play');
    expect(pausedOutput.calls, isNot(contains('play')));
    playingOutput.showFirstFrame();
    pausedOutput.showFirstFrame();
    await _settle(tester);
    expect(playing.isPlaying, isTrue);
    expect(paused.isPlaying, isFalse);
    expect(paused.hasFirstFrame, isTrue);
    await videos.end(tester);
  });

  group('without looping', () {
    testWidgets('it says it ended once, and stays there', (tester) async {
      final _Videos videos = _Videos();
      final MediaVideo a = videos.obtain('a')..setLoop(false);
      int ended = 0;
      final StreamSubscription<void> endings = a.completed.listen(
        (_) => ended++,
      );
      a.want('post', shown: 0.5);
      await _settle(tester);
      final FakeOutput output = videos.outputOf(a);
      expect(output.calls, contains('playlistMode none'));
      output.showFirstFrame();
      output.player.emitDuration(_s10);
      await _settle(tester);

      output.player.reachEnd();
      await _settle(tester);
      expect(ended, 1);
      expect(a.isPlaying, isFalse);
      output.player.emitCompleted(true);
      await _settle(tester);
      expect(ended, 1);

      // Another video's player is freed: the players say so, and a doesn't
      // start over.
      int mark = output.calls.length;
      final MediaVideo b = videos.obtain('b');
      b.want('post');
      await _settle(tester);
      videos.release(b, 'post');
      await _settle(tester);
      // Nor when someone else wants it.
      a.want('viewer');
      await _settle(tester);
      a.unwant('viewer');
      await _settle(tester);
      expect(_since(output, mark), isNot(contains('play')));
      expect(a.isPlaying, isFalse);

      // Its player taken at its end, it opens there again later, but
      // doesn't play or say it ended again.
      for (final String name in <String>['c', 'd', 'e']) {
        videos.obtain(name).want('post');
      }
      await _settle(tester);
      final MediaVideo f = videos.obtain('f');
      f.want('post');
      await _settle(tester);
      expect(a.controller, isNull);
      mark = output.calls.length;
      videos.release(f, 'post');
      await _settle(tester);
      expect(videos.outputOf(a), same(output));
      expect(output.player.opened.last.start, _s10);
      output.showFirstFrame();
      output.player.emitDuration(_s10);
      output.player.reachEnd();
      await _settle(tester);
      expect(_since(output, mark), isNot(contains('play')));
      expect(ended, 1);
      expect(a.isPlaying, isFalse);

      // Not awaited: its future is outside the test's fake time.
      unawaited(endings.cancel());
      await videos.end(tester);
    });

    testWidgets('restartIfFinished then want plays it from the start', (
      tester,
    ) async {
      final _Videos videos = _Videos();
      final MediaVideo a = videos.obtain('a')..setLoop(false);
      a.want('viewer', audible: true);
      await _settle(tester);
      final FakeOutput output = videos.outputOf(a);
      output.showFirstFrame();
      output.player.emitDuration(_s10);
      await _settle(tester);
      output.player.reachEnd();
      await _settle(tester);

      final int mark = output.calls.length;
      a.restartIfFinished();
      a.want('viewer', audible: true);
      await _settle(tester);
      expect(_since(output, mark), <String>['seek 0ms', 'play']);
      expect(a.isPlaying, isTrue);
      await videos.end(tester);
    });

    // The fullscreen viewer, with auto-advance on, leaves a video that ended
    // and comes back to it after its player was taken. It reopened where
    // its player was taken, at the end, and played: it ended again at once,
    // and the viewer moved on again.
    group('after its player was taken at the end', () {
      testWidgets('restartIfFinished then want plays it from the start', (
        tester,
      ) async {
        final _Videos videos = _Videos();
        final MediaVideo a = videos.obtain('a');
        int ended = 0;
        final StreamSubscription<void> endings = a.completed.listen(
          (_) => ended++,
        );
        // As the fullscreen viewer shows it with auto-advance on...
        void activate() => a
          ..setLoop(false)
          ..restartIfFinished()
          ..want('viewer', audible: true);
        // ...and leaves it when it moves on.
        void deactivate() => a
          ..unwant('viewer')
          ..setRate(1)
          ..setLoop(true);

        activate();
        await _settle(tester);
        final FakeOutput first = videos.outputOf(a);
        first.showFirstFrame();
        first.player.emitDuration(_s10);
        await _settle(tester);
        first.player.reachEnd();
        await _settle(tester);
        expect(ended, 1);
        deactivate();
        await _settle(tester);

        // Other videos take every player, a's first as nobody wants it.
        for (final String name in <String>['b', 'c', 'd', 'e']) {
          videos.obtain(name).want('post');
        }
        await _settle(tester);
        expect(a.controller, isNull);

        // Back to it in the viewer.
        activate();
        await _settle(tester);
        final FakeOutput output = videos.outputOf(a);
        expect(output.player.opened.last.start ?? Duration.zero, Duration.zero);
        expect(output.calls.last, 'play');
        expect(ended, 1);

        unawaited(endings.cancel());
        await videos.end(tester);
      });
    });

    testWidgets('looping again, it plays again', (tester) async {
      final _Videos videos = _Videos();
      final MediaVideo a = videos.obtain('a')..setLoop(false);
      a.want('post');
      await _settle(tester);
      final FakeOutput output = videos.outputOf(a);
      output.showFirstFrame();
      output.player.emitDuration(_s10);
      await _settle(tester);
      output.player.reachEnd();
      await _settle(tester);

      final int mark = output.calls.length;
      a.want('post');
      await _settle(tester);
      expect(_since(output, mark), isEmpty);

      a.setLoop(true);
      expect(output.calls.last, 'playlistMode single');
      a.want('post');
      await _settle(tester);
      expect(output.calls.last, 'play');
      expect(a.isPlaying, isTrue);
      await videos.end(tester);
    });
  });

  group('scrubbing', () {
    testWidgets('pauses, seeks one at a time and ends at the last target', (
      tester,
    ) async {
      final _Videos videos = _Videos();
      final MediaVideo video = videos.obtain('a');
      video.want('post');
      await _settle(tester);
      final FakeOutput output = videos.outputOf(video);
      final FakePlayer player = output.player;
      output.showFirstFrame();
      player.emitDuration(_s10);
      player.emitPosition(const Duration(seconds: 4));
      await _settle(tester);
      expect(video.isPlaying, isTrue);

      player.holdSeeks = true;
      video.scrubStart();
      expect(player.calls.last, 'pause');
      expect(video.scrubPosition.value, const Duration(seconds: 4));

      video.scrubTo(const Duration(seconds: 1));
      video.scrubTo(const Duration(seconds: 2));
      video.scrubTo(_s3);
      expect(player.seeks, <Duration>[const Duration(seconds: 1)]);
      expect(video.shownPosition, _s3);

      player.finishSeek();
      await tester.pump();
      // Straight to where the finger is now, skipping 2 s.
      expect(player.seeks, <Duration>[const Duration(seconds: 1), _s3]);

      // Kept within the video.
      video.scrubTo(const Duration(seconds: 20));
      expect(video.scrubPosition.value, _s10);
      video.scrubTo(const Duration(seconds: -1));
      expect(video.scrubPosition.value, Duration.zero);
      video.scrubTo(const Duration(seconds: 5));
      player.finishSeek();
      await tester.pump();
      player.finishSeek();
      await tester.pump();
      expect(player.pendingSeeks, 0);
      expect(player.seeks, <Duration>[
        const Duration(seconds: 1),
        _s3,
        const Duration(seconds: 5),
      ]);
      // Paused all along.
      expect(player.state.playing, isFalse);

      player.holdSeeks = false;
      await video.scrubEnd();
      await _settle(tester);
      expect(player.seeks.last, const Duration(seconds: 5));
      expect(video.scrubPosition.value, isNull);
      expect(video.position.value, const Duration(seconds: 5));
      // It played before, so it plays on.
      expect(player.calls.last, 'play');
      expect(video.isPlaying, isTrue);
      await videos.end(tester);
    });

    testWidgets('a finished video taken back stays paused there', (
      tester,
    ) async {
      final _Videos videos = _Videos();
      final MediaVideo video = videos.obtain('a')..setLoop(false);
      video.want('post');
      await _settle(tester);
      final FakeOutput output = videos.outputOf(video);
      output.showFirstFrame();
      output.player.emitDuration(_s10);
      await _settle(tester);
      output.player.reachEnd();
      await _settle(tester);

      final int mark = output.calls.length;
      video.scrubStart();
      video.scrubTo(const Duration(seconds: 2));
      await video.scrubEnd();
      await _settle(tester);
      video.want('post');
      await _settle(tester);
      expect(_since(output, mark), isNot(contains('play')));
      expect(video.isPlaying, isFalse);
      expect(video.position.value, const Duration(seconds: 2));

      // Played, it goes on from there rather than from the top.
      final int played = output.calls.length;
      video.togglePlay();
      await _settle(tester);
      expect(_since(output, played), <String>['play']);
      expect(video.isPlaying, isTrue);
      await videos.end(tester);
    });
  });

  group('finding the size', () {
    late List<String> lookedUp;

    setUp(() {
      lookedUp = <String>[];
      final Future<VideoSize?> Function(String) original = MediaVideo.findSize;
      MediaVideo.findSize = (String path) async {
        lookedUp.add(path);
        return path.contains('-b.')
            ? (width: 480, height: 270)
            : (width: 720, height: 1280);
      };
      addTearDown(() => MediaVideo.findSize = original);
    });

    testWidgets('sized up front, a video without a size is sized from its '
        'file', (tester) async {
      final _Videos videos = _Videos(sizesUpFront: true);
      final MediaVideo a = videos.obtain('a');
      a.want('post');
      await _settle(tester);
      expect(lookedUp, <String>[a.source]);
      final FakeOutput output = videos.outputOf(a);
      expect(output.size, (720, 1280));
      output.showFirstFrame();
      await _settle(tester);
      expect(a.hasFirstFrame, isTrue);

      // A reused player is sized for it as it opens.
      videos.release(a, 'post');
      await _settle(tester);
      final MediaVideo b = videos.obtain('b');
      b.want('post');
      await _settle(tester);
      expect(videos.outputOf(b), same(output));
      expect(output.sizes, <(int?, int?)>[(480, 270)]);

      // A size found once is kept.
      videos.release(b, 'post');
      await _settle(tester);
      final MediaVideo aAgain = videos.again(a.source);
      aAgain.want('post');
      await _settle(tester);
      expect(lookedUp, <String>[a.source, b.source]);
      expect(output.sizes.last, (720, 1280));
      await videos.end(tester);
    });

    testWidgets('a video with its size known is not looked up', (tester) async {
      final _Videos videos = _Videos(sizesUpFront: true);
      final MediaVideo a = videos.obtain('a', width: 640, height: 360);
      a.want('post');
      await _settle(tester);
      expect(lookedUp, isEmpty);
      expect(videos.outputOf(a).size, (640, 360));
      await videos.end(tester);
    });

    testWidgets('not sized up front, nothing is looked up', (tester) async {
      final _Videos videos = _Videos();
      final MediaVideo a = videos.obtain('a');
      a.want('post');
      await _settle(tester);
      expect(lookedUp, isEmpty);
      expect(videos.outputOf(a).size, (null, null));
      await videos.end(tester);
    });

    testWidgets('a size that cannot be found leaves the video unsized', (
      tester,
    ) async {
      MediaVideo.findSize = (String path) async {
        lookedUp.add(path);
        return null;
      };
      final _Videos videos = _Videos(sizesUpFront: true);
      final MediaVideo a = videos.obtain('a');
      a.want('post');
      await _settle(tester);
      expect(lookedUp, <String>[a.source]);
      expect(videos.outputOf(a).size, (null, null));
      expect(a.isPlaying, isTrue);
      await videos.end(tester);
    });
  });
}
