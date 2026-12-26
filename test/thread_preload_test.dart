import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_chan/board/favorite_model.dart';
import 'package:flutter_chan/bookmarks/bookmarks_model.dart';
import 'package:flutter_chan/chan/http_client.dart';
import 'package:flutter_chan/chan/post.dart';
import 'package:flutter_chan/history/history_model.dart';
import 'package:flutter_chan/history/thread_store.dart';
import 'package:flutter_chan/history/watched_posts_model.dart';
import 'package:flutter_chan/media/media_video.dart';
import 'package:flutter_chan/media/video_server.dart';
import 'package:flutter_chan/offline/offline_threads.dart';
import 'package:flutter_chan/settings/settings_model.dart';
import 'package:flutter_chan/thread/thread_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:visibility_detector/visibility_detector.dart';

/// Notes what it's asked to download ahead of time.
class _Videos extends VideoServer {
  _Videos(super.dir) : super.forTesting();

  final List<List<int>> asked = <List<int>>[];

  @override
  Future<void> prefetchAll(List<String> urls) async => asked.add(<int>[
    for (final String url in urls)
      int.parse(Uri.parse(url).pathSegments.last.split('.').first),
  ]);
}

void main() {
  testWidgets('the videos ahead are preloaded first', (tester) async {
    final Directory files = Directory.systemTemp.createTempSync('preload');
    addTearDown(() => files.deleteSync(recursive: true));
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => files.path,
    );
    VisibilityDetectorController.instance.updateInterval = Duration.zero;
    http.runWithClient(
      () => httpClient,
      () => MockClient(
        (_) async => http.Response(
          jsonEncode(<String, Object>{
            'posts': <Object>[
              for (int no = 100; no < 140; no++)
                Post(
                  board: 'wsg',
                  no: no,
                  resto: no == 100 ? 0 : 100,
                  time: 1700000000 + no,
                  tim: no,
                  ext: '.webm',
                  w: 640,
                  h: 360,
                ).toJson(),
            ],
          }),
          200,
        ),
      ),
    );
    ThreadStore.instance = ThreadStore(
      () async => Directory('${files.path}/copies'),
    );
    OfflineThreads.instance = OfflineThreads(
      () async => Directory('${files.path}/offline'),
    );
    final _Videos videos = _Videos(files);
    VideoServer.instance = videos;
    // None starts: only what's preloaded matters.
    final Future<String> Function(String) served = MediaVideo.served;
    addTearDown(() => MediaVideo.served = served);
    MediaVideo.served = (_) => Completer<String>().future;

    SharedPreferences.setMockInitialValues({});
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final SettingsProvider settings = SettingsProvider(prefs);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<SettingsProvider>.value(value: settings),
          ChangeNotifierProvider<WatchedPostsProvider>(
            create: (_) => WatchedPostsProvider(prefs),
          ),
          ChangeNotifierProvider<BookmarksProvider>(
            create: (_) => BookmarksProvider(prefs),
          ),
          ChangeNotifierProvider<FavoriteProvider>(
            create: (_) => FavoriteProvider(prefs),
          ),
          ChangeNotifierProvider<HistoryProvider>(
            create: (_) => HistoryProvider(prefs, settings),
          ),
          ChangeNotifierProvider<OfflineThreads>.value(
            value: OfflineThreads.instance,
          ),
        ],
        child: MaterialApp(
          home: ThreadPage(post: Post(board: 'wsg', no: 100), initialPost: 120),
        ),
      ),
    );
    Future<List<int>> asked() async {
      videos.asked.clear();
      for (int i = 0; i < 100 && videos.asked.isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
      return videos.asked.last;
    }

    /// Three on one side of the screen, then three on the other, each time
    /// the nearest first.
    void expectOrder(List<int> window, {required bool downFirst}) {
      expect(window, hasLength(6));
      final List<int> below = downFirst
          ? window.sublist(0, 3)
          : window.sublist(3);
      final List<int> above = downFirst
          ? window.sublist(3)
          : window.sublist(0, 3);
      expect(below, <int>[below[0], below[0] + 1, below[0] + 2]);
      expect(above, <int>[above[0], above[0] - 1, above[0] - 2]);
      expect(below[0], greaterThan(above[0]));
    }

    // Opened in the middle: down is where reading goes.
    expectOrder(await asked(), downFirst: true);

    await tester.drag(find.byType(Scrollable).first, const Offset(0, 1500));
    expectOrder(await asked(), downFirst: false);

    await tester.drag(find.byType(Scrollable).first, const Offset(0, -1000));
    expectOrder(await asked(), downFirst: true);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  });
}
