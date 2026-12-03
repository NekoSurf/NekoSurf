import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';

import 'package:flutter_chan/bookmarks/bookmark.dart';
import 'package:flutter_chan/bookmarks/bookmarks_model.dart';
import 'package:flutter_chan/chan/post.dart';
import 'package:flutter_chan/history/history_model.dart';
import 'package:flutter_chan/history/thread_memory.dart';
import 'package:flutter_chan/history/thread_store.dart';
import 'package:flutter_chan/history/watched_posts_model.dart';
import 'package:flutter_chan/home/keep_thread_copies.dart';
import 'package:flutter_chan/offline/offline_threads.dart';
import 'package:flutter_chan/settings/settings_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late ThreadStore copies;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('thread_store_test');
    copies = ThreadStore(() async => dir);
  });

  tearDown(() => dir.deleteSync(recursive: true));

  Set<String> files() => <String>{
    for (final FileSystemEntity entity in dir.listSync())
      entity.uri.pathSegments.last,
  };

  test('a post reads back as it was', () {
    final Post post = Post(
      board: 'g',
      no: 2,
      sub: 'Title',
      com: 'Words',
      name: 'Anonymous',
      filename: 'cat',
      ext: '.jpg',
      w: 800,
      h: 600,
      tnW: 250,
      tnH: 187,
      tim: 1700000000123,
      time: 1700000000,
      resto: 1,
      country: 'FR',
      countryName: 'France',
      id: 'abcd1234',
      trip: '!trip',
      capcode: 'mod',
      spoiler: 1,
      archived: 1,
      closed: 1,
    );

    final Post read = Post.fromJson(post.toJson(), 'g');

    expect(read.toJson(), post.toJson());
    expect(read.board, 'g');
    expect(read.tnW, 250);
    expect(read.countryName, 'France');
  });

  test('keeps the latest copy of a thread, and when it was kept', () async {
    expect(await copies.read('g', 1), isNull);

    await copies.keep('g', 1, [Post(board: 'g', no: 1, com: 'first')]);
    final DateTime before = DateTime.now();
    await copies.keep('g', 1, [
      Post(board: 'g', no: 1, com: 'first'),
      Post(board: 'g', no: 2, com: 'second'),
    ]);

    final ThreadCopy? copy = await copies.read('g', 1);
    expect(
      [for (final Post post in copy!.posts) post.com],
      ['first', 'second'],
    );
    expect(copy.posts.last.board, 'g');
    expect(
      copy.savedAt.isAfter(before.subtract(const Duration(seconds: 1))),
      isTrue,
    );
    // Nothing half-written is left behind.
    expect(files(), {'g_1.json'});
  });

  test('keeps when 4chan last changed it, and where it came from', () async {
    await copies.keep(
      'g',
      1,
      [Post(board: 'g', no: 1)],
      source: 'warosu',
      lastModified: 'Thu, 03 Dec 2026 10:00:00 GMT',
    );
    final ThreadCopy copy = (await copies.read('g', 1))!;
    expect(copy.source, 'warosu');
    expect(copy.lastModified, 'Thu, 03 Dec 2026 10:00:00 GMT');

    await copies.keep('g', 1, [Post(board: 'g', no: 1)]);
    expect((await copies.read('g', 1))!.lastModified, isNull);
  });

  test('a copy that cannot be read is as good as none', () async {
    File('${dir.path}/g_1.json').writeAsStringSync('{"posts": [');
    expect(await copies.read('g', 1), isNull);
  });

  // As if it was last opened [ago].
  void openedAgo(String name, Duration ago) => File(
    '${dir.path}/$name',
  ).setLastModifiedSync(DateTime.now().subtract(ago));

  test(
    'tidying keeps the threads asked for, and those opened lately',
    () async {
      await copies.keep('g', 1, [Post(board: 'g', no: 1)]);
      await copies.keep('g', 2, [Post(board: 'g', no: 2)]);
      await copies.keep('v', 1, [Post(board: 'v', no: 1)]);
      await copies.keep('v', 2, [Post(board: 'v', no: 2)]);
      openedAgo('g_1.json', const Duration(days: 8));
      openedAgo('g_2.json', const Duration(days: 8));
      openedAgo('v_1.json', const Duration(days: 2));

      await copies.tidy({'g/2', 'a/5'}, openedWithin: const Duration(days: 7));
      expect(files(), {'g_2.json', 'v_1.json', 'v_2.json'});

      // Without a time, only those asked for stay.
      await copies.tidy({'g/2'});
      expect(files(), {'g_2.json'});
    },
  );

  test('opening a thread again keeps its copy a while longer', () async {
    await copies.keep('g', 1, [Post(board: 'g', no: 1)]);
    openedAgo('g_1.json', const Duration(days: 8));
    await copies.touch('g', 1);
    // Nothing to touch: nothing's made.
    await copies.touch('g', 2);

    await copies.tidy(const {}, openedWithin: const Duration(days: 7));
    expect(files(), {'g_1.json'});
  });

  test(
    'one open as History is cleared is kept again once opened again',
    () async {
      for (final int no in [1, 2, 3, 4]) {
        await copies.touch('g', no);
        await copies.keep('g', no, [Post(board: 'g', no: no)]);
      }
      // Cleared, with 4 bookmarked; all are still open.
      await copies.tidy({'g/4'});
      expect(files(), {'g_4.json'});

      // What 4chan says of them meanwhile isn't kept, but for 4's.
      for (final int no in [1, 2, 3, 4]) {
        await copies.keep('g', no, [Post(board: 'g', no: no)]);
      }
      expect(files(), {'g_4.json'});

      // Saved for offline, opened again, or bookmarked, it is.
      await copies.keep('g', 1, [Post(board: 'g', no: 1)], saving: true);
      await copies.touch('g', 2);
      await copies.keep('g', 2, [Post(board: 'g', no: 2)]);
      await copies.tidy({
        'g/1',
        'g/3',
        'g/4',
      }, openedWithin: const Duration(days: 7));
      await copies.keep('g', 3, [Post(board: 'g', no: 3)]);
      expect(files(), {'g_1.json', 'g_2.json', 'g_3.json', 'g_4.json'});
    },
  );

  test('copies cut short as they were written go when it tidies', () async {
    await copies.keep('g', 1, [Post(board: 'g', no: 1)]);
    File('${dir.path}/g_2.json.part').writeAsStringSync('{"posts": [');
    await copies.tidy(const {}, openedWithin: const Duration(days: 7));
    expect(files(), {'g_1.json'});
  });

  group('which copies are kept', () {
    late SharedPreferences prefs;
    late BookmarksProvider bookmarks;
    late HistoryProvider history;
    late OfflineThreads offline;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      bookmarks = BookmarksProvider(prefs);
      history = HistoryProvider(prefs, SettingsProvider(prefs));
      offline = OfflineThreads(() async => Directory('${dir.path}/offline'));
      for (final int no in [1, 2, 3, 4]) {
        await copies.keep('g', no, [Post(board: 'g', no: no)]);
      }
      // 1 is bookmarked, 2 is in History, 3 and 4 were only opened, 4 long
      // ago; none is saved for offline.
      await bookmarks.addBookmark(Bookmark.fromPost(Post(board: 'g', no: 1)));
      await history.recordThread(Post(board: 'g', no: 2));
      for (final int no in [1, 2, 4]) {
        openedAgo('g_$no.json', const Duration(days: 8));
      }
    });

    void start() => addTearDown(
      keepThreadCopiesOf(bookmarks, history, store: copies, offline: offline),
    );

    test('those opened in the last week, bookmarked or saved', () async {
      start();
      // Nothing goes till it's known which threads are saved for offline.
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(files(), {'g_1.json', 'g_2.json', 'g_3.json', 'g_4.json'});

      await offline.load();
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      // In History, but not opened for a week: gone.
      expect(files(), {'g_1.json', 'g_3.json'});
    });

    test('clearing History takes the rest with it, right away', () async {
      await offline.load();
      start();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(files(), {'g_1.json', 'g_3.json'});

      await history.clear();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(files(), {'g_1.json'});
    });

    test('saved threads that could not be read are tried again', () async {
      // Not there at launch, but when the app is back.
      bool there = false;
      offline = OfflineThreads(() async {
        if (!there) {
          throw const FileSystemException('Not there yet');
        }
        return Directory('${dir.path}/offline');
      });
      await offline.load();
      expect(offline.isLoaded, isFalse);
      start();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(files(), {'g_1.json', 'g_2.json', 'g_3.json', 'g_4.json'});

      there = true;
      [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ].forEach(WidgetsBinding.instance.handleAppLifecycleStateChanged);
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      expect(offline.isLoaded, isTrue);
      expect(files(), {'g_1.json', 'g_3.json'});
    });

    test("so is what's known of those bookmarked or saved", () async {
      await prefs.setString(
        'threadMemory',
        json.encode(<String, dynamic>{
          for (final int no in [1, 2])
            '$no': ThreadMemory(
              lastRead: DateTime.now().subtract(const Duration(days: 8)),
            ).toJson(),
        }),
      );
      final WatchedPostsProvider watched = WatchedPostsProvider(prefs);
      addTearDown(watched.dispose);
      await offline.load();
      addTearDown(
        keepThreadCopiesOf(
          bookmarks,
          history,
          watched: watched,
          store: copies,
          offline: offline,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(watched.threadMemory(1), isNotNull);
      expect(watched.threadMemory(2), isNull);
    });

    test(
      'leaving the app with History kept for the session keeps them',
      () async {
        await offline.load();
        start();
        await Future<void>.delayed(const Duration(milliseconds: 100));
        history.forgetSession();
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(files(), {'g_1.json', 'g_3.json'});
      },
    );
  });
}
