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
import 'package:flutter_chan/home/routes.dart';
import 'package:flutter_chan/media/image_cache.dart';
import 'package:flutter_chan/media/video_server.dart';
import 'package:flutter_chan/offline/offline_threads.dart';
import 'package:flutter_chan/offline/offline_threads_page.dart';
import 'package:flutter_chan/settings/settings_model.dart';
import 'package:flutter_chan/thread/offline_gallery_page.dart';
import 'package:flutter_chan/thread/thread_gallery_page.dart';
import 'package:flutter_chan/thread/thread_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_platform_interface/sqflite_platform_interface.dart';

// On its own, with the caches made before any test: ones made in a test's
// clock never finish being made once that test is over.
void main() {
  // The caches ask where to keep their files: here, for the whole file.
  final Directory caches = Directory.systemTemp.createTempSync(
    'offline_thread_page_caches',
  );
  const MethodChannel paths = MethodChannel('plugins.flutter.io/path_provider');

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(paths, (_) async => caches.path);

    // The image caches keep their records in sqflite, which a running app
    // sets up: here it says where its files go, and every database is empty.
    SqflitePlatform.initWithDatabaseFactoryMethodChannel();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.tekartik.sqflite'),
          (MethodCall call) async => switch (call.method) {
            'getDatabasesPath' => caches.path,
            'openDatabase' => 1,
            'query' => <String, Object>{
              'columns': <String>[],
              'rows': <Object>[],
            },
            'insert' => 1,
            'update' || 'delete' => 0,
            _ => null,
          },
        );

    // httpClient is made on first use, here, around this one.
    http.runWithClient(
      () => httpClient,
      () => MockClient(
        (http.Request request) async => request.url.host == 'a.4cdn.org'
            ? http.Response(
                '{"posts":[{"no":1,"sub":"Title","com":"Words",'
                '"tim":100,"ext":".jpg"},{"no":2,"resto":1,"com":"A reply"}]}',
                200,
              )
            : http.Response('image', 200),
      ),
    );
    // Made now, outside any test's clock, so each can use them.
    await VideoServer.instance.cachedFile('https://i.4cdn.org/g/0.webm');
    await cachedImageFile('https://i.4cdn.org/g/0.jpg');
  });

  tearDownAll(() => caches.deleteSync(recursive: true));

  late Directory dir;
  late SharedPreferences prefs;
  late SettingsProvider settings;
  late WatchedPostsProvider watched;
  late OfflineThreads offline;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('offline_thread_page_test');
    final OfflineThreads appOffline = OfflineThreads.instance;
    final ThreadStore appStore = ThreadStore.instance;
    offline = OfflineThreads(() async => Directory('${dir.path}/offline'));
    OfflineThreads.instance = offline;
    ThreadStore.instance = ThreadStore(
      () async => Directory('${dir.path}/copies'),
    );
    addTearDown(() {
      OfflineThreads.instance = appOffline;
      ThreadStore.instance = appStore;
      dir.deleteSync(recursive: true);
    });

    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    settings = SettingsProvider(prefs);
    watched = WatchedPostsProvider(prefs);
    addTearDown(watched.dispose);
  });

  Widget app(Widget home) => MultiProvider(
    providers: [
      ChangeNotifierProvider<SettingsProvider>.value(value: settings),
      ChangeNotifierProvider<WatchedPostsProvider>.value(value: watched),
      ChangeNotifierProvider<BookmarksProvider>(
        create: (_) => BookmarksProvider(prefs),
      ),
      ChangeNotifierProvider<FavoriteProvider>(
        create: (_) => FavoriteProvider(prefs),
      ),
      ChangeNotifierProvider<HistoryProvider>(
        create: (_) => HistoryProvider(prefs, settings),
      ),
      ChangeNotifierProvider<OfflineThreads>.value(value: offline),
    ],
    child: MaterialApp(home: home, onGenerateRoute: generateRoute),
  );

  // Answers and files arrive in real time, off the UI isolate.
  Future<void> waitUntil(WidgetTester tester, bool Function() done) async {
    for (int i = 0; i < 100 && !done(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }
    expect(done(), isTrue);
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  }

  testWidgets('a thread is saved for offline from its menu', (tester) async {
    await tester.pumpWidget(app(ThreadPage(post: Post(board: 'g', no: 1))));
    // The reply is below the image, out of sight.
    await waitUntil(tester, () => find.text('Words').evaluate().isNotEmpty);

    await tester.tap(find.bySemanticsLabel('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save for Offline'));
    await tester.pump();
    await waitUntil(
      tester,
      () => offline.isSaved('g', 1) && offline.savingProgress('g', 1) == null,
    );
    await tester.pump();

    // Under the title, and in the message that it's done.
    expect(find.text('Saved for offline'), findsWidgets);
    expect(offline.fileFor('https://i.4cdn.org/g/100.jpg'), isNotNull);
    expect(offline.fileFor('https://i.4cdn.org/g/100s.jpg'), isNotNull);

    await tester.pump(const Duration(seconds: 3));
    await tester.tap(find.bySemanticsLabel('More'));
    await tester.pumpAndSettle();
    expect(find.text('Update offline copy'), findsOneWidget);
    await tester.tap(find.text('Remove offline copy'));
    await tester.pumpAndSettle();
    await waitUntil(tester, () => !offline.isSaved('g', 1));
    await finish(tester);
  });

  testWidgets("the gallery button by the bookmark opens the thread's gallery", (
    tester,
  ) async {
    await tester.pumpWidget(app(ThreadPage(post: Post(board: 'g', no: 1))));
    await waitUntil(tester, () => find.text('Words').evaluate().isNotEmpty);

    await tester.tap(find.bySemanticsLabel('Gallery'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(ThreadGalleryPage), findsOneWidget);
    await finish(tester);
  });

  testWidgets("the gallery shows every saved thread's files, by thread", (
    tester,
  ) async {
    await tester.runAsync(() async {
      await offline.save(<Post>[
        Post(board: 'g', no: 1, sub: 'Cats', tim: 100, ext: '.jpg'),
        Post(board: 'g', no: 2, tim: 101, ext: '.webm'),
        Post(board: 'g', no: 3, com: 'No file'),
      ]);
      await offline.save(<Post>[
        Post(board: 'g', no: 10, sub: 'Dogs', tim: 110, ext: '.png'),
        Post(board: 'g', no: 11, tim: 111, ext: '.png'),
      ]);
    });
    watched.setPostHidden(10, 11, hidden: true);

    await tester.pumpWidget(app(const OfflineThreadsPage()));
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('Gallery'));
    await tester.pump();
    await waitUntil(
      tester,
      () => find.byType(GalleryTile).evaluate().length == 3,
    );
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('2 images · 1 video'), findsOneWidget);
    expect(find.byKey(const ValueKey<int>(11)), findsNothing);

    // A thread with nothing of the kind chosen goes, title and all.
    await tester.tap(find.text('Videos'));
    await tester.pump();
    expect(find.byType(GalleryTile), findsOneWidget);
    expect(find.text('Cats').hitTestable(), findsOneWidget);
    expect(find.text('Dogs').hitTestable(), findsNothing);
    await finish(tester);
  });

  testWidgets("a thread's files fold away in the gallery", (tester) async {
    await tester.runAsync(() async {
      await offline.save(<Post>[
        Post(board: 'g', no: 1, sub: 'Cats', tim: 100, ext: '.jpg'),
      ]);
      await offline.save(<Post>[
        Post(board: 'g', no: 10, sub: 'Dogs', tim: 110, ext: '.png'),
      ]);
    });

    await tester.pumpWidget(app(const OfflineGalleryPage()));
    await waitUntil(
      tester,
      () => find.byType(GalleryTile).evaluate().length == 2,
    );
    await tester.pump(const Duration(seconds: 1));

    // Tapping the title folds its files, and tapping again shows them.
    await tester.tap(find.text('Cats'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey<int>(1)), findsNothing);
    expect(find.byKey(const ValueKey<int>(10)), findsOneWidget);
    expect(find.text('Cats'), findsOneWidget);
    await tester.tap(find.text('Cats'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey<int>(1)), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Fold all'));
    await tester.pumpAndSettle();
    expect(find.byType(GalleryTile), findsNothing);

    // Left folded, it opens again as it was.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(app(const OfflineGalleryPage()));
    await waitUntil(
      tester,
      () => find.bySemanticsLabel('Unfold all').evaluate().isNotEmpty,
    );
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(GalleryTile), findsNothing);
    await tester.tap(find.bySemanticsLabel('Unfold all'));
    await tester.pumpAndSettle();
    expect(find.byType(GalleryTile), findsNWidgets(2));

    // The arrow opens the thread.
    await tester.tap(find.bySemanticsLabel('Open thread').first);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(ThreadPage), findsOneWidget);
    await finish(tester);
  });

  testWidgets('Select all leaves out the files of threads folded away', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await offline.save(<Post>[
        Post(board: 'g', no: 1, sub: 'Birds', tim: 100, ext: '.jpg'),
      ]);
      await offline.save(<Post>[
        Post(board: 'g', no: 10, sub: 'Fish', tim: 110, ext: '.png'),
        Post(board: 'g', no: 11, tim: 111, ext: '.png'),
      ]);
    });
    await tester.pumpWidget(app(const OfflineGalleryPage()));
    await waitUntil(
      tester,
      () => find.byType(GalleryTile).evaluate().length == 3,
    );
    await tester.pump(const Duration(seconds: 1));

    await tester.tap(find.text('Birds'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Select'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select all'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Birds'));
    await tester.pumpAndSettle();

    expect(
      {
        for (final GalleryTile tile in tester.widgetList<GalleryTile>(
          find.byType(GalleryTile),
        ))
          tile.post.no: tile.selection.contains(tile.post),
      },
      {1: false, 10: true, 11: true},
    );
    await finish(tester);
  });

  testWidgets('the gallery shuffles the files of every thread, and back', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await offline.save(<Post>[
        Post(board: 'g', no: 1, sub: 'Cats', tim: 100, ext: '.jpg'),
        Post(board: 'g', no: 2, tim: 101, ext: '.webm'),
      ]);
      await offline.save(<Post>[
        Post(board: 'g', no: 10, sub: 'Dogs', tim: 110, ext: '.png'),
        Post(board: 'g', no: 11, tim: 111, ext: '.png'),
      ]);
    });

    await tester.pumpWidget(app(const OfflineGalleryPage()));
    await waitUntil(
      tester,
      () => find.byType(GalleryTile).evaluate().length == 4,
    );
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.bySemanticsLabel('Shuffle'));
    await tester.pumpAndSettle();
    expect(find.text('Cats'), findsNothing);
    expect(find.text('Dogs'), findsNothing);
    expect(find.bySemanticsLabel('Fold all'), findsNothing);
    List<int> order() => [
      for (final GalleryTile tile in tester.widgetList<GalleryTile>(
        find.byType(GalleryTile),
      ))
        tile.post.no,
    ];
    final List<int> shuffled = order();
    expect(shuffled, unorderedEquals(<int>[1, 2, 10, 11]));

    // Only what's chosen, in the same order.
    await tester.tap(find.text('Images'));
    await tester.pumpAndSettle();
    expect(order(), [
      for (final int no in shuffled)
        if (no != 2) no,
    ]);
    await tester.tap(find.text('All'));
    await tester.pumpAndSettle();

    await tester.tap(find.bySemanticsLabel('Show by thread'));
    await tester.pumpAndSettle();
    expect(find.text('Cats'), findsOneWidget);
    expect(find.text('Dogs'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('saved threads are listed, to open or remove', (tester) async {
    await tester.runAsync(
      () => offline.save(<Post>[
        Post(board: 'g', no: 1, sub: 'Cats', tim: 100, ext: '.jpg'),
      ]),
    );

    await tester.pumpWidget(app(const OfflineThreadsPage()));
    await tester.pump();
    expect(find.text('Cats'), findsOneWidget);
    expect(find.textContaining('1 file'), findsOneWidget);

    await tester.longPress(find.text('Cats'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    await waitUntil(tester, () => offline.threads.isEmpty);
    await tester.pump();
    expect(find.textContaining('Save a thread for offline'), findsOneWidget);
    await finish(tester);
  });
}
