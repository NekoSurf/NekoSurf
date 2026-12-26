import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_chan/media/video_server.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_upstream.dart';

Future<(HttpClientResponse, Uint8List)> _get(
  String url, {
  String? range,
}) async {
  final HttpClient client = HttpClient();
  final HttpClientRequest request = await client.getUrl(Uri.parse(url));
  if (range != null) {
    request.headers.set(HttpHeaders.rangeHeader, range);
  }
  final HttpClientResponse response = await request.close();
  final BytesBuilder body = await response.fold(
    BytesBuilder(),
    (BytesBuilder body, List<int> chunk) => body..add(chunk),
  );
  client.close();
  return (response, body.takeBytes());
}

void main() {
  late Directory dir;
  late VideoServer videos;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('video_server_test');
    videos = VideoServer.forTesting(dir);
  });

  tearDown(() {
    videos.close();
    dir.deleteSync(recursive: true);
  });

  test('streams the video while caching it, then plays it from disk', () async {
    final Uint8List bytes = fakeVideo(2 * 1024 * 1024);
    final FakeUpstream upstream = FakeUpstream(bytes);
    await upstream.start();

    final String local = await videos.source(upstream.url);
    expect(local, startsWith('http://127.0.0.1:'));
    // Named like its file in the cache.
    expect(Uri.parse(local).pathSegments, ['b_1700000000000.webm']);
    expect(await videos.cachedFile(upstream.url), isNull);

    final (HttpClientResponse response, Uint8List body) = await _get(local);
    expect(response.statusCode, HttpStatus.ok);
    expect(body, bytes);

    // Give the download a moment to rename its file.
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final String cached = await videos.source(upstream.url);
    expect(cached, isNot(startsWith('http')));
    expect(File(cached).readAsBytesSync(), bytes);
    expect((await videos.cachedFile(upstream.url))?.path, cached);
    expect(videos.progressOf(upstream.url).value, 1);
    expect(upstream.requests, 1);

    // A player that asks again gets the file.
    final (HttpClientResponse again, Uint8List againBody) = await _get(local);
    expect(again.statusCode, HttpStatus.ok);
    expect(againBody, bytes);
    await upstream.server.close(force: true);
  });

  test('serves nothing from outside the cache', () async {
    final File outside = File('${dir.path}_outside.webm')
      ..writeAsBytesSync(fakeVideo(1024));
    addTearDown(outside.deleteSync);
    final FakeUpstream upstream = FakeUpstream(fakeVideo(1024));
    await upstream.start();
    final Uri local = Uri.parse(await videos.source(upstream.url));

    for (final String path in <String>[
      '/b_1.webm',
      '/..%2F${outside.uri.pathSegments.last}',
    ]) {
      final (HttpClientResponse response, _) = await _get(
        local.replace(path: path).toString(),
      );
      expect(response.statusCode, HttpStatus.notFound, reason: path);
    }
    await upstream.server.close(force: true);
  });

  test('lets go of a stream when the player hangs up mid-video', () async {
    final Uint8List bytes = fakeVideo(1024 * 1024);
    final FakeUpstream upstream = FakeUpstream(bytes, stallAfter: 256 * 1024);
    await upstream.start();
    final String local = await videos.source(upstream.url);

    // The player has what arrived before the download stalled.
    final HttpClient client = HttpClient();
    final HttpClientResponse response = await (await client.getUrl(
      Uri.parse(local),
    )).close();
    int received = 0;
    final StreamSubscription<List<int>> reading = response.listen(
      (List<int> chunk) => received += chunk.length,
      onError: (Object _) {},
    );
    await until(() => received == 256 * 1024);
    expect(videos.openStreams, 1);

    // Then hangs up, as mpv does when it seeks or reconnects.
    await reading.cancel();
    client.close(force: true);
    await until(() => videos.openStreams == 0);
    expect(videos.progressOf(upstream.url).value, 0.25);

    // The download carries on without it.
    upstream.resume();
    while (await videos.cachedFile(upstream.url) == null) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect((await videos.cachedFile(upstream.url))!.readAsBytesSync(), bytes);
    expect(videos.openStreams, 0);
    await upstream.server.close(force: true);
  });

  test(
    'lets go of a stream when the player hangs up before it starts',
    () async {
      final Uint8List bytes = fakeVideo(512 * 1024);
      final FakeUpstream upstream = FakeUpstream(bytes, stallAfter: 0);
      await upstream.start();
      final String local = await videos.source(upstream.url);

      // 4chan hasn't answered yet, so neither has the server.
      final HttpClient client = HttpClient();
      final HttpClientRequest request = await client.getUrl(Uri.parse(local));
      unawaited(request.close().then((_) {}, onError: (Object _) {}));
      await until(() => videos.openStreams == 1);

      client.close(force: true);
      await until(() => videos.openStreams == 0);
      expect(videos.progressOf(upstream.url).value, isNull);

      upstream.resume();
      while (await videos.cachedFile(upstream.url) == null) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect((await videos.cachedFile(upstream.url))!.readAsBytesSync(), bytes);
      await upstream.server.close(force: true);
    },
  );

  test('hands out the first bytes before the download is done', () async {
    final Uint8List bytes = fakeVideo(2 * 1024 * 1024);
    final FakeUpstream upstream = FakeUpstream(bytes);
    await upstream.start();

    final String local = await videos.source(upstream.url);
    final HttpClient client = HttpClient();
    final HttpClientResponse response = await (await client.getUrl(
      Uri.parse(local),
    )).close();
    final List<int> first = await response.first;

    expect(first, isNotEmpty);
    expect(videos.progressOf(upstream.url).value, lessThan(1));
    client.close(force: true);
    await upstream.server.close(force: true);
  });

  test('answers ranges, and moves the download to one far ahead', () async {
    final Uint8List bytes = fakeVideo(4 * 1024 * 1024);
    final FakeUpstream upstream = FakeUpstream(
      bytes,
      chunkDelay: const Duration(milliseconds: 20),
    );
    await upstream.start();

    final String local = await videos.source(upstream.url);

    // Near the start: served from the download.
    final (HttpClientResponse near, Uint8List nearBody) = await _get(
      local,
      range: 'bytes=1000-1999',
    );
    expect(near.statusCode, HttpStatus.partialContent);
    expect(
      near.headers.value(HttpHeaders.contentRangeHeader),
      'bytes 1000-1999/${bytes.length}',
    );
    expect(nearBody, bytes.sublist(1000, 2000));

    // Far ahead (scrubbing forward, or webm's seek index at the end): the
    // download goes there instead of on from the start.
    final int from = bytes.length - 1024 * 1024;
    final (HttpClientResponse far, Uint8List farBody) = await _get(
      local,
      range: 'bytes=$from-',
    );
    expect(far.statusCode, HttpStatus.partialContent);
    expect(farBody, bytes.sublist(from));
    expect(upstream.ranges, contains('bytes=$from-${bytes.length - 1}'));
    final List<(double, double)> loaded = videos.loadedOf(upstream.url).value;
    expect(loaded, hasLength(2));
    expect(loaded.first.$1, 0);
    expect(loaded.last, (from / bytes.length, 1.0));

    // Then it fills in what it skipped.
    while (await videos.cachedFile(upstream.url) == null) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect((await videos.cachedFile(upstream.url))!.readAsBytesSync(), bytes);
    expect(videos.loadedOf(upstream.url).value, [(0.0, 1.0)]);
    await upstream.server.close(force: true);
  });

  test('goes where scrubbing settles, not everywhere on the way', () async {
    final Uint8List bytes = fakeVideo(4 * 1024 * 1024);
    final FakeUpstream upstream = FakeUpstream(
      bytes,
      chunkDelay: const Duration(milliseconds: 20),
    );
    await upstream.start();
    final String local = await videos.source(upstream.url);
    await _get(local, range: 'bytes=0-999');

    // One seek after another, as while dragging the slider.
    final HttpClient client = HttpClient();
    Future<HttpClientResponse> seek(int at) async {
      final HttpClientRequest request = await client.getUrl(Uri.parse(local));
      request.headers.set(HttpHeaders.rangeHeader, 'bytes=$at-');
      return request.close();
    }

    const int mb = 1024 * 1024;
    final HttpClientResponse first = await seek(mb);
    await first.first;
    // Never answered: the download doesn't stop there.
    unawaited(seek(2 * mb).then((_) {}, onError: (_) {}));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final HttpClientResponse last = await seek(3 * mb);
    expect((await last.first).first, bytes[3 * mb]);

    expect(upstream.ranges, contains('bytes=$mb-${bytes.length - 1}'));
    expect(upstream.ranges, contains('bytes=${3 * mb}-${bytes.length - 1}'));
    expect(
      upstream.ranges.where(
        (range) => range?.startsWith('bytes=${2 * mb}-') ?? false,
      ),
      isEmpty,
    );
    client.close(force: true);
    await upstream.server.close(force: true);
  });

  test('continues a dropped download where it stopped', () async {
    final Uint8List bytes = fakeVideo(1024 * 1024);
    final FakeUpstream upstream = FakeUpstream(
      bytes,
      dropFirstAfter: 300 * 1024,
    );
    await upstream.start();

    final String local = await videos.source(upstream.url);
    final (HttpClientResponse response, Uint8List body) = await _get(local);
    expect(response.statusCode, HttpStatus.ok);
    expect(body, bytes);
    // The retry asked only for the rest.
    expect(upstream.ranges.last, startsWith('bytes='));
    expect(upstream.ranges.last, isNot('bytes=0-'));
    await upstream.server.close(force: true);
  });

  group('on a connection that keeps dropping', () {
    const int size = 1024 * 1024;
    const int step = 128 * 1024;

    setUp(() {
      videos = VideoServer.forTesting(
        dir,
        retryDelay: const Duration(milliseconds: 10),
      );
    });

    List<File> parts() => <File>[
      for (final FileSystemEntity entity in dir.listSync())
        if (entity is File && entity.path.endsWith('.part')) entity,
    ];

    /// Downloads [url] till the connection's gone, once [share] of it is
    /// here, and the download gives up; then the connection's back.
    Future<void> giveUpOn(
      FakeUpstream upstream,
      String url, {
      double share = 0.1,
    }) async {
      final ValueListenable<double?> progress = videos.progressOf(url);
      void cut() {
        if ((progress.value ?? 0) > share) {
          upstream.dropEachAfter = 0;
        }
      }

      progress.addListener(cut);
      await videos.source(url);
      // On screen it would go on trying.
      videos.unwatch(url);
      expect(await videos.downloadedFile(url), isNull);
      expect(progress.value, isNull);
      progress.removeListener(cut);
      upstream
        ..dropEachAfter = null
        ..ranges.clear();
    }

    test('a download that gets further each time gets there', () async {
      final Uint8List bytes = fakeVideo(size);
      final FakeUpstream upstream = FakeUpstream(bytes, dropEachAfter: step);
      await upstream.start();

      await videos.source(upstream.url);
      final File? file = await videos.downloadedFile(upstream.url);
      expect(file?.readAsBytesSync(), bytes);
      // More drops in all than it takes in a row to give up.
      expect(upstream.ranges, <String?>[
        null,
        for (int at = step; at < size; at += step) 'bytes=$at-${size - 1}',
      ]);
      await upstream.server.close(force: true);
    });

    test('one that gave up goes on later from what it got', () async {
      final Uint8List bytes = fakeVideo(size);
      final FakeUpstream upstream = FakeUpstream(bytes);
      await upstream.start();
      await giveUpOn(upstream, upstream.url, share: 0.5);
      expect(parts(), hasLength(1));

      final (_, Uint8List body) = await _get(await videos.source(upstream.url));
      expect(body, bytes);
      final Match? asked = RegExp(
        r'^bytes=(\d+)-',
      ).firstMatch(upstream.ranges.single ?? '');
      expect(int.parse(asked!.group(1)!), greaterThan(size / 2));
      await until(() => parts().isEmpty);
      await upstream.server.close(force: true);
    });

    test('one whose beginning is gone starts over', () async {
      final Uint8List bytes = fakeVideo(size);
      final FakeUpstream upstream = FakeUpstream(bytes);
      await upstream.start();
      await giveUpOn(upstream, upstream.url);

      // As when the system clears the caches.
      parts().single.deleteSync();
      final (_, Uint8List body) = await _get(await videos.source(upstream.url));
      expect(body, bytes);
      expect(upstream.ranges, <String?>[null]);
      await upstream.server.close(force: true);
    });

    test('only the last few that gave up stay on disk', () async {
      final FakeUpstream upstream = FakeUpstream(fakeVideo(size));
      await upstream.start();
      for (int i = 0; i < 10; i++) {
        await giveUpOn(upstream, upstream.url.replaceFirst('.webm', '$i.webm'));
      }
      expect(parts(), hasLength(8));

      await videos.clearCache();
      expect(parts(), isEmpty);
      await upstream.server.close(force: true);
    });
  });

  test('holds a preload while a watched video arrives', () async {
    final Uint8List bytes = fakeVideo(1024 * 1024);
    final FakeUpstream upstream = FakeUpstream(
      bytes,
      chunkDelay: const Duration(milliseconds: 20),
    );
    await upstream.start();
    final String preloaded = upstream.url.replaceFirst('.webm', 'p.webm');

    await videos.prefetch(preloaded);
    await Future<void>.delayed(const Duration(milliseconds: 60));
    await _get(await videos.source(upstream.url));
    expect(videos.progressOf(preloaded).value, lessThan(0.6));

    // Then it continues where it stopped.
    while (await videos.cachedFile(preloaded) == null) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect((await videos.cachedFile(preloaded))!.readAsBytesSync(), bytes);
    expect(upstream.ranges.whereType<String>(), [
      isNot(startsWith('bytes=0-')),
    ]);
    await upstream.server.close(force: true);
  });

  /// Two download at once, and may arrive in either order.
  void expectPairs(FakeUpstream upstream, String pairs) {
    final List<String> names = upstream.names;
    expect(
      <Set<String>>[
        for (int i = 0; i < names.length; i += 2)
          names.sublist(i, i + 2).toSet(),
      ],
      <Set<String>>[
        for (final String pair in pairs.split(', ')) pair.split(' ').toSet(),
      ],
    );
  }

  test('preloads in the order asked for last', () async {
    final FakeUpstream upstream = FakeUpstream(fakeVideo(256 * 1024));
    await upstream.start();
    String url(String name) => upstream.url.replaceFirst('1700000000000', name);

    // Two start at once; the rest wait, and make way for the next place.
    await videos.prefetchAll(<String>[
      for (final String name in <String>['a', 'b', 'c', 'd', 'e', 'f'])
        url(name),
    ]);
    await videos.prefetchAll(<String>[url('g'), url('d'), url('h')]);
    await until(() => upstream.names.length == 8);
    expectPairs(upstream, 'a b, g d, h c, e f');
    await until(() => videos.progressOf(url('f')).value == 1);
    await upstream.server.close(force: true);
  });

  test('what was asked for longest ago is dropped', () async {
    final FakeUpstream upstream = FakeUpstream(fakeVideo(128 * 1024));
    await upstream.start();
    String url(int i) => upstream.url.replaceFirst('1700000000000', '$i');
    for (int i = 0; i < 12; i += 3) {
      await videos.prefetchAll(<String>[url(i), url(i + 1), url(i + 2)]);
    }
    await until(() => upstream.names.length == 8);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expectPairs(upstream, '0 1, 9 10, 11 6, 7 8');
    await upstream.server.close(force: true);
  });

  test('continues a video nobody watches after the watched ones', () async {
    final Uint8List bytes = fakeVideo(1024 * 1024);
    final FakeUpstream upstream = FakeUpstream(
      bytes,
      chunkDelay: const Duration(milliseconds: 20),
    );
    await upstream.start();
    final String scrolledPast = upstream.url.replaceFirst('.webm', 'a.webm');

    // Its player keeps reading while the download is held.
    final Future<(HttpClientResponse, Uint8List)> reading = _get(
      await videos.source(scrolledPast),
    );
    await Future<void>.delayed(const Duration(milliseconds: 60));
    videos.unwatch(scrolledPast);
    await _get(await videos.source(upstream.url));
    expect(videos.progressOf(scrolledPast).value, lessThan(0.6));

    final (HttpClientResponse response, Uint8List body) = await reading;
    expect(response.statusCode, HttpStatus.ok);
    expect(body, bytes);
    await upstream.server.close(force: true);
  });

  test(
    'saving waits for the download that is arriving, not a second one',
    () async {
      final Uint8List bytes = fakeVideo(1024 * 1024);
      final FakeUpstream upstream = FakeUpstream(
        bytes,
        chunkDelay: const Duration(milliseconds: 20),
      );
      await upstream.start();

      // Watched, then scrolled away from: held behind another watched video.
      final String saved = upstream.url.replaceFirst('.webm', 's.webm');
      unawaited(_get(await videos.source(saved)));
      await Future<void>.delayed(const Duration(milliseconds: 60));
      videos.unwatch(saved);
      final Future<(HttpClientResponse, Uint8List)> other = _get(
        await videos.source(upstream.url),
      );
      expect(await videos.cachedFile(saved), isNull);

      // Saving it puts it first again, and hands over its finished file.
      final File? file = await videos.downloadedFile(saved);
      expect(file?.readAsBytesSync(), bytes);
      expect(
        upstream.ranges.where((String? range) => range == null).length,
        2,
        reason: 'one request each, none for the save',
      );
      await other;
      await upstream.server.close(force: true);
    },
  );

  test('saving hears how much of the download has arrived', () async {
    final Uint8List bytes = fakeVideo(1024 * 1024);
    final FakeUpstream upstream = FakeUpstream(
      bytes,
      chunkDelay: const Duration(milliseconds: 10),
    );
    await upstream.start();
    unawaited(_get(await videos.source(upstream.url)));

    final List<double?> heard = <double?>[];
    final File? file = await videos.downloadedFile(
      upstream.url,
      onProgress: heard.add,
    );

    expect(file?.readAsBytesSync(), bytes);
    final List<double> known = heard.whereType<double>().toList();
    expect(known.length, greaterThan(3));
    expect(known, orderedEquals([...known]..sort()));
    expect(known.last, 1);
    await upstream.server.close(force: true);
  });

  test('saving a video nobody downloads finds nothing to wait for', () async {
    expect(await videos.downloadedFile('http://127.0.0.1:1/b/1.webm'), isNull);
  });

  test('reports, trims and clears the cache', () async {
    final Uint8List bytes = fakeVideo(512 * 1024);
    final FakeUpstream upstream = FakeUpstream(bytes);
    await upstream.start();
    final List<String> urls = [
      for (int i = 0; i < 3; i++) upstream.url.replaceFirst('.webm', '$i.webm'),
    ];

    for (final String url in urls) {
      await _get(await videos.source(url));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(await videos.cacheSize(), 3 * bytes.length);

    // Room for two: the least recently watched goes.
    final ValueListenable<double?> shown = videos.progressOf(urls.first);
    final List<double?> heard = <double?>[];
    void hear() => heard.add(shown.value);
    shown.addListener(hear);
    final ValueListenable<List<(double, double)>> unheard = videos.loadedOf(
      urls.first,
    );
    await videos.setMaxCacheBytes(2 * bytes.length);
    expect(await videos.cacheSize(), 2 * bytes.length);
    // What listens hears it's gone; what doesn't is let go.
    expect(heard, [null]);
    expect(videos.progressOf(urls.first), same(shown));
    expect(videos.loadedOf(urls.first), isNot(same(unheard)));
    expect(videos.loadedOf(urls.first).value, isEmpty);
    shown.removeListener(hear);
    expect(await videos.source(urls.first), startsWith('http'));
    expect(await videos.source(urls.last), isNot(startsWith('http')));

    await videos.clearCache();
    expect(await videos.cacheSize(), lessThan(bytes.length));
    expect(videos.progressOf(urls.last).value, isNull);
    await upstream.server.close(force: true);
  });
}
