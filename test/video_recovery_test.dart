import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_chan/media/load_again.dart';
import 'package:flutter_chan/media/media_video.dart';
import 'package:flutter_chan/media/video_players.dart';
import 'package:flutter_chan/media/video_server.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_player.dart';
import 'fake_upstream.dart';

/// A video and its download, with a real connection to a stand-in for
/// 4chan's server that drops, refuses or lacks it, and players that play
/// nothing.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // The binding answers every request with 400 otherwise.
  HttpOverrides.global = null;

  const int size = 1024 * 1024;
  final Uint8List bytes = fakeVideo(size);

  late Directory dir;
  late FakeUpstream upstream;
  late FakeOutputs outputs;
  late VideoServer videos;
  late MediaVideo video;
  late LoadAgain again;

  Future<void> start(FakeUpstream server) async {
    upstream = server;
    await upstream.start();
    video = MediaVideo.obtain(upstream.url);
  }

  setUp(() {
    dir = Directory.systemTemp.createTempSync('video_recovery_test');
    videos = VideoServer.instance = VideoServer.forTesting(
      dir,
      retryDelay: const Duration(milliseconds: 10),
      stuckAfter: const Duration(milliseconds: 300),
    );
    // Only when a test says so.
    again = LoadAgain.instance = LoadAgain(
      firstWait: const Duration(minutes: 1),
    );
    outputs = FakeOutputs();
    VideoPlayers.instance = VideoPlayers(
      create: outputs.create,
      sizesUpFront: false,
      reuses: true,
    );
    final Duration timeout = MediaVideo.firstFrameTimeout;
    MediaVideo.firstFrameTimeout = const Duration(milliseconds: 200);
    addTearDown(() => MediaVideo.firstFrameTimeout = timeout);
  });

  tearDown(() async {
    video.release('post');
    videos.close();
    await upstream.server.close(force: true);
    dir.deleteSync(recursive: true);
  });

  /// The connection goes once [share] of the video is here.
  void loseConnectionAt(double share) {
    final ValueListenable<double?> progress = videos.progressOf(upstream.url);
    void cut() {
      if ((progress.value ?? 0) >= share) {
        upstream.dropEachAfter = 0;
        progress.removeListener(cut);
      }
    }

    progress.addListener(cut);
  }

  test('trying again goes on from what is here', () async {
    await start(FakeUpstream(bytes));
    loseConnectionAt(0.5);
    video.want('post');
    await until(() => video.failed);

    upstream
      ..dropEachAfter = null
      ..ranges.clear();
    await video.retry();
    expect(video.failed, isFalse);
    await until(() => upstream.ranges.isNotEmpty);
    expect(upstream.ranges.first, startsWith('bytes='));
    expect(upstream.ranges.first, isNot(startsWith('bytes=0-')));
  });

  test('one that is all here but shows nothing is downloaded again', () async {
    await start(FakeUpstream(bytes));
    video.want('post');
    // Nothing of it decodes: the copy may be broken.
    await until(() => video.failed);
    expect(upstream.ranges, <String?>[null]);

    await video.retry();
    await until(() => upstream.ranges.length == 2);
    expect(upstream.ranges.last, isNull);
  });

  group('a deleted one', () {
    // Long enough that waiting for the player would fail the test.
    setUp(() => MediaVideo.firstFrameTimeout = const Duration(minutes: 1));

    test('says so at once, and gives its player back', () async {
      await start(FakeUpstream(bytes)..status = HttpStatus.notFound);
      video.want('post');
      await until(() => video.failed);
      expect(video.fileGone, isTrue);
      expect(video.isLoading, isFalse);
      expect(video.controller, isNull);
      expect(upstream.requests, 1);

      // Not asked for again as it's scrolled.
      for (double shown = 0.1; shown < 1; shown += 0.1) {
        video.want('post', shown: shown);
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(upstream.requests, 1);
      expect(video.fileGone, isTrue);
    });

    test('is asked for once more when it comes on screen again', () async {
      await start(FakeUpstream(bytes)..status = HttpStatus.notFound);
      video.want('post');
      await until(() => video.fileGone);
      video.unwant('post');
      // Longer than closing the viewer over it takes.
      await Future<void>.delayed(const Duration(milliseconds: 350));

      upstream.status = null;
      video.want('post');
      expect(video.failed, isFalse);
      await until(() => video.controller != null);
      await until(() => video.downloadProgress!.value == 1);
      expect(video.failed, isFalse);
      expect(upstream.requests, 2);
    });
  });

  test("one the server won't give fails at once, but isn't gone", () async {
    MediaVideo.firstFrameTimeout = const Duration(minutes: 1);
    await start(FakeUpstream(bytes)..status = HttpStatus.forbidden);
    video.want('post');
    await until(() => video.failed);
    expect(video.fileGone, isFalse);
    expect(video.controller, isNull);

    upstream.status = null;
    await video.retry();
    await until(() => video.downloadProgress!.value == 1);
    expect(video.failed, isFalse);
  });

  group('without a connection', () {
    // The player's own wait decides nothing here.
    setUp(() => MediaVideo.firstFrameTimeout = const Duration(minutes: 1));

    test('it plays by itself once there is one again', () async {
      await start(FakeUpstream(bytes));
      loseConnectionAt(0.5);
      video.want('post');
      await until(() => video.failed);
      expect(video.fileGone, isFalse);
      expect(video.controller, isNull);

      // Tried again for nothing: it stays as it is, and holds no player.
      upstream.requests = 0;
      again.now();
      await until(() => upstream.requests == 1);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(video.failed, isTrue);
      expect(video.controller, isNull);
      expect(upstream.requests, 1);

      upstream
        ..dropEachAfter = null
        ..ranges.clear();
      again.now();
      await until(() => video.controller != null);
      expect(video.failed, isFalse);
      await until(() => video.downloadProgress!.value == 1);
      expect(upstream.ranges.single, isNot(startsWith('bytes=0-')));
    });

    test('it tries on its own, too', () async {
      LoadAgain.instance = LoadAgain(
        firstWait: const Duration(milliseconds: 50),
      );
      await start(FakeUpstream(bytes)..dropEachAfter = 0);
      video.want('post');
      await until(() => video.failed);
      upstream.dropEachAfter = null;
      await until(() => video.controller != null);
      expect(video.failed, isFalse);
    });

    test('one that hangs is in trouble, till it goes on', () async {
      await start(FakeUpstream(bytes, stallAfter: size ~/ 2));
      video.want('post');
      await until(() => video.controller != null);
      await until(() => video.failed);
      expect(video.controller, isNull);
      expect(upstream.requests, 1);

      upstream.resume();
      await until(() => video.controller != null);
      expect(video.failed, isFalse);
    });

    test('scrolled away, it stops trying', () async {
      await start(FakeUpstream(bytes)..dropEachAfter = 0);
      video.want('post');
      await until(() => video.failed);
      video.unwant('post');
      await Future<void>.delayed(const Duration(milliseconds: 350));
      again.now();
      await until(() => !videos.isDownloading(upstream.url));

      // And starts again when it's back.
      upstream.dropEachAfter = null;
      video.want('post');
      await until(() => video.controller != null);
    });

    test('a save waiting for it hears that it is stuck', () async {
      await start(FakeUpstream(bytes)..dropEachAfter = 0);
      video.want('post');
      await until(() => videos.isDownloading(upstream.url));
      expect(await videos.downloadedFile(upstream.url), isNull);
      expect(videos.isDownloading(upstream.url), isTrue);
    });

    test('what is preloading goes on beside one that is stuck', () async {
      await start(FakeUpstream(bytes, stallAfter: size ~/ 2));
      video.want('post');
      await until(() => video.failed);
      final FakeUpstream other = FakeUpstream(bytes);
      await other.start();
      final String next = other.url.replaceFirst('/b/', '/c/');
      await videos.prefetch(next);
      await until(() => videos.progressOf(next).value == 1);
      await other.server.close(force: true);
      upstream.resume();
    });
  });
}
