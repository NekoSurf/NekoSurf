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
import 'package:flutter_chan/home/routes.dart';
import 'package:flutter_chan/offline/offline_threads.dart';
import 'package:flutter_chan/settings/settings_model.dart';
import 'package:flutter_chan/thread/thread_page.dart';
import 'package:flutter_chan/thread/thread_rows.dart';
import 'package:flutter_chan/thread/thread_rows_list.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Reading a thread to the end, leaving, and coming back as replies come.
void main() {
  // The posts 4chan has for the thread, as each visit finds it.
  final List<Map<String, Object>> served = <Map<String, Object>>[];

  // While set, 4chan doesn't answer till it's done.
  Completer<void>? held;

  void post(int no, {int? answers}) {
    final String quote = answers == null
        ? ''
        : '<a href="#p$answers" class="quotelink">&gt;&gt;$answers</a><br>';
    served.add(<String, Object>{
      'no': no,
      if (no != 1) 'resto': 1,
      if (no == 1) 'sub': 'Title',
      // Long enough that a screen holds only a few.
      'com':
          '${quote}Post $no<br>${List.filled(6, 'Some words to read.').join('<br>')}',
    });
  }

  final Directory dir = Directory.systemTemp.createTempSync('thread_resume');

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => dir.path,
        );
    // httpClient is made on first use, here, around this one.
    http.runWithClient(
      () => httpClient,
      () => MockClient((http.Request request) async {
        await held?.future;
        return http.Response(
          jsonEncode(<String, Object>{'posts': served}),
          200,
        );
      }),
    );
  });

  tearDownAll(() => dir.deleteSync(recursive: true));

  late SharedPreferences prefs;
  late SettingsProvider settings;
  late WatchedPostsProvider watched;

  setUp(() async {
    served.clear();
    held = null;
    final OfflineThreads appOffline = OfflineThreads.instance;
    final ThreadStore appStore = ThreadStore.instance;
    final Directory files = dir.createTempSync();
    OfflineThreads.instance = OfflineThreads(
      () async => Directory('${files.path}/offline'),
    );
    ThreadStore.instance = ThreadStore(
      () async => Directory('${files.path}/copies'),
    );
    addTearDown(() {
      OfflineThreads.instance = appOffline;
      ThreadStore.instance = appStore;
    });

    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    settings = SettingsProvider(prefs);
    watched = WatchedPostsProvider(prefs);
    addTearDown(watched.dispose);
  });

  Widget app() => MultiProvider(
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
      ChangeNotifierProvider<OfflineThreads>.value(
        value: OfflineThreads.instance,
      ),
    ],
    child: MaterialApp(
      home: ThreadPage(post: Post(board: 'g', no: 1)),
      onGenerateRoute: generateRoute,
    ),
  );

  // Answers arrive in real time, off the test's clock.
  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(app());
    // Its copy is read from a file, and 4chan asked behind it.
    for (int i = 0; i < 5 && find.text('Title').evaluate().isEmpty; i++) {
      await settle(tester);
    }
    await settle(tester);
    expect(find.text('Title'), findsWidgets);
  }

  Future<void> readToTheEnd(WidgetTester tester) async {
    for (int i = 0; i < 40; i++) {
      await tester.drag(
        find.byType(ScrollablePositionedList),
        const Offset(0, -300),
      );
      await tester.pump(const Duration(milliseconds: 300));
    }
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> leave(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  }

  String? place() => watched.threadMemory(1)?.topPath;

  testWidgets('comes back to the end of what was read after a restart', (
    tester,
  ) async {
    for (int no = 1; no <= 20; no++) {
      post(no, answers: no == 1 ? null : 1);
    }
    await open(tester);
    await readToTheEnd(tester);
    await leave(tester);

    // Hours later, replies to post 2, which was read long ago: below the
    // thread, opened at.
    for (int no = 21; no <= 30; no++) {
      post(no, answers: 2);
    }
    await open(tester);
    expect(place(), 'context:21');
    await readToTheEnd(tester);
    expect(place(), startsWith('new:'));
    expect(watched.unseenPosts(1), isEmpty);
    await leave(tester);

    // Nothing new: what was below is read, so it's in the thread, and it
    // opens at the end.
    await open(tester);
    expect(isLatePath(place()!), isFalse);
    expect(find.textContaining('Post 20', findRichText: true), findsWidgets);
    final String? end = place();
    await leave(tester);

    // And there again the next time.
    await open(tester);
    expect(place(), end);
    await leave(tester);

    // Something new: below the thread, opened at.
    for (int no = 31; no <= 35; no++) {
      post(no, answers: 3);
    }
    await open(tester);
    expect(place(), 'context:31');
    await leave(tester);
  });

  testWidgets('left partway, it opens there, with what is new below', (
    tester,
  ) async {
    for (int no = 1; no <= 20; no++) {
      post(no, answers: no == 1 ? null : 1);
    }
    await open(tester);
    // A few screens down, far from the end.
    for (int i = 0; i < 3; i++) {
      await tester.drag(
        find.byType(ScrollablePositionedList),
        const Offset(0, -300),
      );
      await tester.pump(const Duration(milliseconds: 300));
    }
    await tester.pump(const Duration(seconds: 1));
    final String? left = place();
    await leave(tester);

    for (int no = 21; no <= 25; no++) {
      post(no, answers: 2);
    }
    await open(tester);
    expect(place(), left);
    await leave(tester);
  });

  testWidgets('comes back to what came in while it was open', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    for (int no = 1; no <= 20; no++) {
      post(no, answers: no == 1 ? null : 1);
    }
    await open(tester);
    await readToTheEnd(tester);

    // Replies to post 2 come while it's open.
    for (int no = 21; no <= 30; no++) {
      post(no, answers: 2);
    }
    // Pulling at the end checked for new posts already: wait for the next
    // check, a while after one that found none.
    for (int i = 0; i < 4; i++) {
      await tester.pump(const Duration(seconds: 20));
      await settle(tester);
    }
    // Listed below what was there, as they came after it.
    expect(watched.threadMemory(1)?.newestPost, 30);
    await readToTheEnd(tester);
    expect(place(), startsWith('new:'));
    await leave(tester);

    // Read, they're in the thread the next time.
    await open(tester);
    expect(isLatePath(place()!), isFalse);
    await leave(tester);
  });

  testWidgets('where the reader went in the copy stays as 4chan answers', (
    tester,
  ) async {
    for (int no = 1; no <= 20; no++) {
      post(no, answers: no == 1 ? null : 1);
    }
    await open(tester);
    await readToTheEnd(tester);
    // Only in the header: the opening post is off screen.
    expect(find.text('Title'), findsOneWidget);
    await leave(tester);

    // Opened from its copy, at the end, while 4chan takes its time.
    for (int no = 21; no <= 25; no++) {
      post(no, answers: 2);
    }
    held = Completer<void>();
    await open(tester);
    expect(find.text('Title'), findsOneWidget);

    // Gone to the top, and 4chan answers on the way.
    (tester.state(find.byType(ThreadPage)) as ThreadRowsList).scrollToRow(
      0,
      alignment: 0,
    );
    await tester.pump(const Duration(milliseconds: 50));
    held!.complete();
    for (int i = 0; i < 5 && watched.threadMemory(1)?.newestPost != 25; i++) {
      await settle(tester);
    }
    expect(watched.threadMemory(1)?.newestPost, 25);
    await tester.pump(const Duration(seconds: 1));

    expect(find.text('Title'), findsNWidgets(2));
    expect(place(), '1');
    await leave(tester);
  });

  testWidgets('an older copy brings nothing read back as new', (tester) async {
    // Kept when 20 posts were there; read to 30 since, as on another device.
    await tester.runAsync(
      () => ThreadStore.instance.keep('g', 1, <Post>[
        Post(board: 'g', no: 1, sub: 'Title'),
        for (int no = 2; no <= 20; no++) Post(board: 'g', no: no, resto: 1),
      ]),
    );
    watched.noteThreadPosts(1, <int>[for (int no = 1; no <= 30; no++) no]);
    watched.markThreadSeen(1);
    for (int no = 1; no <= 35; no++) {
      post(no, answers: no == 1 ? null : 1);
    }

    await open(tester);
    for (int i = 0; i < 5 && watched.threadMemory(1)?.newestPost != 35; i++) {
      await settle(tester);
    }

    expect(watched.threadMemory(1)?.newestPost, 35);
    expect(watched.unseenPosts(1).where((int no) => no <= 30), isEmpty);
    expect(watched.newPosts(1), everyElement(greaterThan(30)));
    await leave(tester);
  });

  testWidgets("hidden posts, and replies only to them, aren't left unread", (
    tester,
  ) async {
    for (int no = 1; no <= 20; no++) {
      post(no, answers: no == 1 ? null : 1);
    }
    await open(tester);
    await readToTheEnd(tester);
    await leave(tester);

    // 21 is hidden, and 22 only answers it; 23 can be read.
    post(21, answers: 2);
    post(22, answers: 21);
    post(23, answers: 3);
    watched.setPostHidden(1, 21, hidden: true);
    await open(tester);
    await readToTheEnd(tester);
    expect(watched.unseenPosts(1), isEmpty);
    await leave(tester);

    // Nothing's left below the thread for them.
    await open(tester);
    expect(isLatePath(place()!), isFalse);
    await leave(tester);
  });

  testWidgets('a conversation while it is open stays one branch', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    for (int no = 1; no <= 20; no++) {
      post(no, answers: no == 1 ? null : 1);
    }
    await open(tester);
    await readToTheEnd(tester);

    // Each answers the one before, a check apart, read as it comes.
    for (int no = 21; no <= 23; no++) {
      post(no, answers: no - 1);
      for (int i = 0; i < 6 && watched.threadMemory(1)?.newestPost != no; i++) {
        await tester.pump(const Duration(seconds: 20));
        await settle(tester);
      }
      expect(watched.threadMemory(1)?.newestPost, no);
      await readToTheEnd(tester);
    }

    expect(watched.unseenPosts(1), isEmpty);
    // Each once, in full: no previews of the ones before above them.
    for (int no = 21; no <= 23; no++) {
      expect(
        find.textContaining('Post $no', findRichText: true),
        findsOneWidget,
      );
    }
    expect(place(), anyOf('20', '20/21', '20/21/22', '20/21/22/23'));
    await leave(tester);
  });
}
