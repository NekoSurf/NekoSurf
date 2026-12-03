import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';

import 'package:flutter_chan/bookmarks/bookmark.dart';
import 'package:flutter_chan/bookmarks/bookmarks_model.dart';
import 'package:flutter_chan/chan/post.dart';
import 'package:flutter_chan/history/thread_memory.dart';
import 'package:flutter_chan/history/thread_store.dart';
import 'package:flutter_chan/history/watched_posts_model.dart';
import 'package:flutter_chan/home/keep_thread_copies.dart';
import 'package:flutter_chan/offline/offline_threads.dart';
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

  test('tidying keeps only the threads asked for', () async {
    await copies.keep('g', 1, [Post(board: 'g', no: 1)]);
    await copies.keep('g', 2, [Post(board: 'g', no: 2)]);
    await copies.keep('v', 1, [Post(board: 'v', no: 1)]);

    await copies.tidy({'g/2', 'a/5'});
    expect(files(), {'g_2.json'});
  });

  test('a thread kept while it tidies stays', () async {
    await copies.keep('g', 1, [Post(board: 'g', no: 1)]);
    await copies.keep('g', 2, [Post(board: 'g', no: 2)]);
    // Saved for offline just as it starts, after it was told what to keep.
    final Future<void> tidied = copies.tidy(const {});
    await copies.keep('g', 2, [Post(board: 'g', no: 2)]);
    await tidied;
    expect(files(), {'g_2.json'});
  });

  test('copies cut short as they were written go when it tidies', () async {
    await copies.keep('g', 1, [Post(board: 'g', no: 1)]);
    File('${dir.path}/g_2.json.part').writeAsStringSync('{"posts": [');
    await copies.tidy({'g/1'});
    expect(files(), {'g_1.json'});
  });

  group('which copies are kept', () {
    late SharedPreferences prefs;
    late BookmarksProvider bookmarks;
    late OfflineThreads offline;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      bookmarks = BookmarksProvider(prefs);
      offline = OfflineThreads(() async => Directory('${dir.path}/offline'));
      // Copies kept by versions before of every thread opened: 1 is
      // bookmarked, 2 and 3 were only opened; none is saved for offline.
      for (final int no in [1, 2, 3]) {
        await copies.keep('g', no, [Post(board: 'g', no: no)]);
      }
      await bookmarks.addBookmark(Bookmark.fromPost(Post(board: 'g', no: 1)));
    });

    void start({WatchedPostsProvider? watched}) => addTearDown(
      keepThreadCopiesOf(
        bookmarks,
        watched: watched,
        store: copies,
        offline: offline,
      ),
    );

    test('only those saved for offline', () async {
      start();
      // Nothing goes till it's known which threads are saved for offline.
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(files(), {'g_1.json', 'g_2.json', 'g_3.json'});

      await offline.load();
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      // Bookmarked, but not saved: gone too.
      expect(files(), isEmpty);
    });

    test('and saved threads this version cannot read', () async {
      // Saved by a later version, say.
      final Directory saved = Directory.systemTemp.createTempSync('offline');
      addTearDown(() => saved.deleteSync(recursive: true));
      File('${saved.path}/g_2/thread.json')
        ..createSync(recursive: true)
        ..writeAsStringSync('{"board": 2}');
      offline = OfflineThreads(() async => saved);
      await offline.load();
      start();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(files(), {'g_2.json'});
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
      expect(files(), {'g_1.json', 'g_2.json', 'g_3.json'});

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
      expect(files(), isEmpty);
    });

    test("what's known of those bookmarked or saved stays", () async {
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
      start(watched: watched);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(watched.threadMemory(1), isNotNull);
      expect(watched.threadMemory(2), isNull);
    });
  });
}
