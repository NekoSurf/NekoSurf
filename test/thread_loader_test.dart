import 'dart:async';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_chan/chan/api.dart';
import 'package:flutter_chan/chan/fresh_posts.dart';
import 'package:flutter_chan/chan/load_errors.dart';
import 'package:flutter_chan/chan/post.dart';
import 'package:flutter_chan/history/thread_store.dart';
import 'package:flutter_chan/offline/offline_threads.dart';
import 'package:flutter_chan/thread/thread_loader.dart';
import 'package:flutter_test/flutter_test.dart';

/// A thread's store that answers at once, for fake time.
class _MemoryStore extends ThreadStore {
  _MemoryStore() : super(() async => Directory.systemTemp);

  final Map<String, ThreadCopy> copies = <String, ThreadCopy>{};

  @override
  Future<void> keep(
    String board,
    int thread,
    List<Post> posts, {
    DateTime? savedAt,
    String? source,
    String? lastModified,
  }) async {
    copies['${board}_$thread'] = (
      posts: posts,
      savedAt: savedAt ?? DateTime.now(),
      source: source,
      lastModified: lastModified,
    );
  }

  @override
  Future<ThreadCopy?> read(String board, int thread) async =>
      copies['${board}_$thread'];
}

/// Threads saved for offline, by whether the one asked about is, with all
/// their files.
class _Saved extends OfflineThreads {
  _Saved() : super(() async => Directory.systemTemp);

  bool saved = false;

  /// Whether it's known which threads are saved.
  bool loaded = true;

  @override
  bool isSaved(String board, int no) => saved;

  @override
  bool get isLoaded => loaded;

  @override
  bool lacksFilesOf(List<Post> posts) => false;
}

/// 4chan's Last-Modified header for [minute] past ten.
String _at(int minute) =>
    HttpDate.format(DateTime.utc(2026, 12, 3, 10, minute));

List<Post> _posts(int to, {int? archived}) => <Post>[
  Post(board: 'g', no: 1, sub: 'Title', archived: archived),
  for (int no = 2; no <= to; no++) Post(board: 'g', no: no, resto: 1),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _MemoryStore store;
  late _Saved offline;
  late ThreadStore appStore;
  late OfflineThreads appOffline;

  /// [posts] saved for offline, and what 4chan said of them then.
  void save(List<Post> posts, {String? lastModified}) {
    offline.saved = true;
    store.copies['g_1'] = (
      posts: posts,
      savedAt: DateTime(2026, 12),
      source: null,
      lastModified: lastModified,
    );
  }

  setUp(() {
    appStore = ThreadStore.instance;
    appOffline = OfflineThreads.instance;
    store = _MemoryStore();
    ThreadStore.instance = store;
    // Nothing's saved for offline, till a test says so.
    offline = _Saved();
    OfflineThreads.instance = offline;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => Directory.systemTemp.path,
        );
  });

  tearDown(() {
    ThreadStore.instance = appStore;
    OfflineThreads.instance = appOffline;
  });

  /// What [ThreadLoader.onPosts] heard, in order.
  final List<({int newest, bool fresh})> heard = [];
  setUp(heard.clear);

  ThreadLoader loader(
    FutureOr<ThreadUpdate> Function(String lastModified) answer, {
    bool Function()? inForeground,
  }) => ThreadLoader(
    board: 'g',
    thread: 1,
    onPosts: (List<Post> posts, {required bool fresh}) =>
        heard.add((newest: posts.last.no, fresh: fresh)),
    fetch: (String since) async => answer(since),
    inForeground: inForeground ?? () => true,
  );

  test('a saved thread waits for 4chan too, shown once, with what 4chan '
      'deleted since', () {
    fakeAsync((FakeAsync async) {
      save(_posts(20));
      final Completer<ThreadUpdate> answer = Completer<ThreadUpdate>();
      final ThreadLoader thread = loader((_) => answer.future);

      thread.open();
      async.flushMicrotasks();
      expect(heard, isEmpty);

      answer.complete((
        status: 200,
        posts: <Post>[
          for (final Post post in _posts(35))
            if (post.no != 5) post,
        ],
        lastModified: 'a',
      ));
      async.flushMicrotasks();
      expect(heard, [(newest: 35, fresh: true)]);
      expect(thread.posts.length, 35);
      expect(thread.posts[4].deleted, isTrue);
      expect(thread.copySavedAt, isNull);
      expect(store.copies['g_1']!.posts.last.no, 35);
      thread.dispose();
    });
  });

  test('it waits for 4chan', () async {
    final ThreadLoader thread = loader(
      (_) => (status: 200, posts: _posts(3), lastModified: 'a'),
    );
    final List<Post> posts = await thread.open();
    expect(posts.last.no, 3);
    expect(heard, [(newest: 3, fresh: true)]);
    thread.dispose();
  });

  test(
    'a thread not saved for offline keeps no copy, and shows none',
    () async {
      final ThreadLoader thread = loader(
        (_) => (status: 200, posts: _posts(3), lastModified: 'a'),
      );
      await thread.open();
      await pumpEventQueue();
      expect(store.copies, isEmpty);
      thread.dispose();

      // One an older version kept.
      store.copies['g_1'] = (
        posts: _posts(5),
        savedAt: DateTime(2026, 12),
        source: null,
        lastModified: null,
      );
      final ThreadLoader offline = loader(
        (_) => throw const SocketException('offline'),
      );
      await expectLater(offline.open(), throwsA(isA<SocketException>()));
      expect(heard, [(newest: 3, fresh: true)]);
      offline.dispose();
    },
  );

  test('till it is known which threads are saved, one with its text kept '
      'may be one: it shows it offline, and keeps it up to date', () async {
    offline.loaded = false;
    store.copies['g_1'] = (
      posts: _posts(5),
      savedAt: DateTime(2026, 12),
      source: null,
      lastModified: null,
    );
    final ThreadLoader away = loader(
      (_) => throw const SocketException('offline'),
    );
    await away.open();
    expect(heard, [(newest: 5, fresh: false)]);
    away.dispose();

    final ThreadLoader back = loader(
      (_) => (status: 200, posts: _posts(7), lastModified: 'a'),
    );
    await back.open();
    await pumpEventQueue();
    expect(store.copies['g_1']!.posts.last.no, 7);
    back.dispose();

    // One without: none is kept.
    store.copies.clear();
    final ThreadLoader other = loader(
      (_) => (status: 200, posts: _posts(3), lastModified: 'a'),
    );
    await other.open();
    await pumpEventQueue();
    expect(store.copies, isEmpty);
    other.dispose();
  });

  test('a deleted thread is an error', () async {
    final ThreadLoader thread = loader(
      (_) => (status: 404, posts: null, lastModified: null),
    );
    await expectLater(thread.open(), throwsA(isA<ThreadNotFound>()));
    thread.dispose();
  });

  test('offline, a saved thread shows what was saved, and tries again', () {
    fakeAsync((FakeAsync async) {
      save(_posts(5));
      int asked = 0;
      final ThreadLoader thread = loader((_) {
        asked++;
        throw const SocketException('offline');
      });
      thread.open();
      async.flushMicrotasks();
      expect(asked, 1);
      // What was saved, which the header speaks of.
      expect(thread.copySavedAt, isNotNull);
      expect(heard, [(newest: 5, fresh: false)]);

      // Backed off to 30s after failing.
      async.elapse(const Duration(seconds: 29));
      expect(asked, 1);
      async.elapse(const Duration(seconds: 1));
      expect(asked, 2);
      // And on to a minute at most.
      async.elapse(const Duration(seconds: 60));
      expect(asked, 3);
      async.elapse(const Duration(seconds: 60));
      expect(asked, 4);
      thread.dispose();
    });
  });

  test('a thread archived without new posts says so', () {
    fakeAsync((FakeAsync async) {
      int asked = 0;
      final ThreadLoader thread = loader((_) {
        asked++;
        return asked == 1
            ? (status: 200, posts: _posts(5), lastModified: 'a')
            : (status: 200, posts: _posts(5, archived: 1), lastModified: 'b');
      });
      thread.open();
      async.flushMicrotasks();
      expect(thread.isLive, isTrue);

      async.elapse(ThreadLoader.minInterval);
      expect(heard.length, 2);
      expect(thread.posts.first.archived, 1);
      expect(thread.isLive, isFalse);

      // Nothing more to ask.
      async.elapse(const Duration(minutes: 5));
      expect(asked, 2);
      thread.dispose();
    });
  });

  test('deleted from 4chan, a saved thread shows what was saved', () {
    fakeAsync((FakeAsync async) {
      save(_posts(5));
      final ThreadLoader thread = loader(
        (_) => (status: 404, posts: null, lastModified: null),
      );
      thread.open();
      async.flushMicrotasks();
      expect(thread.isGone, isTrue);
      expect(thread.isLive, isFalse);
      expect(thread.posts.length, 5);
      expect(heard, [(newest: 5, fresh: false)]);
      thread.dispose();
    });
  });

  test('nothing new backs off, new posts check sooner again', () {
    fakeAsync((FakeAsync async) {
      int newest = 3;
      final ThreadLoader thread = loader(
        (_) => (status: 200, posts: _posts(newest), lastModified: 'a'),
      );
      thread.open();
      async.flushMicrotasks();
      expect(thread.interval, ThreadLoader.minInterval);

      async.elapse(ThreadLoader.minInterval);
      expect(thread.interval, const Duration(seconds: 30));
      async.elapse(const Duration(seconds: 30));
      expect(thread.interval, ThreadLoader.maxInterval);

      newest = 4;
      async.elapse(ThreadLoader.maxInterval);
      expect(heard.last.newest, 4);
      expect(thread.interval, ThreadLoader.minInterval);
      thread.dispose();
    });
  });

  test("covered or in the background, it isn't asked", () {
    fakeAsync((FakeAsync async) {
      bool foreground = true;
      int asked = 0;
      final ThreadLoader thread = loader((_) {
        asked++;
        return asked == 1
            ? (status: 200, posts: _posts(3), lastModified: 'a')
            : (status: 304, posts: null, lastModified: 'a');
      }, inForeground: () => foreground);
      thread.open();
      async.flushMicrotasks();
      expect(asked, 1);

      thread.visible = false;
      async.elapse(const Duration(minutes: 5));
      expect(asked, 1);

      foreground = false;
      thread.visible = true;
      async.elapse(const Duration(minutes: 5));
      expect(asked, 1);

      // Back in the app, at the next check.
      foreground = true;
      async.elapse(ThreadLoader.minInterval);
      expect(asked, 2);
      thread.dispose();
    });
  });

  test('back on screen, or in the app, it asks what it missed at once', () {
    fakeAsync((FakeAsync async) {
      bool foreground = true;
      int asked = 0;
      final ThreadLoader thread = loader((_) {
        asked++;
        return asked == 1
            ? (status: 200, posts: _posts(3), lastModified: 'a')
            : (status: 304, posts: null, lastModified: 'a');
      }, inForeground: () => foreground);
      thread.open();
      async.flushMicrotasks();
      expect(asked, 1);

      // Covered only a moment: the next check comes when it would have.
      thread.visible = false;
      async.elapse(const Duration(seconds: 5));
      thread.visible = true;
      async.flushMicrotasks();
      expect(asked, 1);

      // Covered past a check.
      thread.visible = false;
      async.elapse(const Duration(minutes: 5));
      thread.visible = true;
      async.flushMicrotasks();
      expect(asked, 2);

      // Away from the app past a check.
      foreground = false;
      async.elapse(const Duration(minutes: 5));
      expect(asked, 2);
      foreground = true;
      [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ].forEach(WidgetsBinding.instance.handleAppLifecycleStateChanged);
      async.flushMicrotasks();
      expect(asked, 3);
      thread.dispose();
    });
  });

  group('asking what changed', () {
    test(
      'since what was saved, which is the thread as it is if nothing has',
      () {
        fakeAsync((FakeAsync async) {
          save(_posts(5), lastModified: _at(1));
          final List<String> asked = <String>[];
          final ThreadLoader thread = loader((String since) {
            asked.add(since);
            if (asked.length == 1) {
              throw const SocketException('offline');
            }
            return (status: 304, posts: null, lastModified: _at(1));
          });
          thread.open();
          async.flushMicrotasks();
          expect(heard, [(newest: 5, fresh: false)]);

          // Back online.
          async.elapse(const Duration(seconds: 30));
          expect(asked, ['', _at(1)]);
          expect(heard, [(newest: 5, fresh: false), (newest: 5, fresh: true)]);
          expect(thread.copySavedAt, isNull);
          expect(thread.lastModified, _at(1));
          thread.dispose();
        });
      },
    );

    test('an answer from before what is on show is left out', () {
      fakeAsync((FakeAsync async) {
        int asked = 0;
        final ThreadLoader thread = loader((_) {
          asked++;
          return asked == 1
              ? (status: 200, posts: _posts(6), lastModified: _at(2))
              : (status: 200, posts: _posts(4), lastModified: _at(1));
        });
        thread.open();
        async.flushMicrotasks();
        async.elapse(ThreadLoader.minInterval);

        expect(asked, 2);
        expect(heard, [(newest: 6, fresh: true)]);
        expect(thread.posts.length, 6);
        expect(thread.lastModified, _at(2));
        thread.dispose();
      });
    });

    test('an archived thread is only asked once', () {
      fakeAsync((FakeAsync async) {
        int asked = 0;
        final ThreadLoader thread = loader((_) {
          asked++;
          return (
            status: 200,
            posts: _posts(5, archived: 1),
            lastModified: _at(1),
          );
        });
        thread.open();
        async.elapse(const Duration(minutes: 5));
        expect(asked, 1);
        expect(thread.isLive, isFalse);
        thread.dispose();
      });
    });

    test('is kept with what is saved', () async {
      save(_posts(2));
      final ThreadLoader thread = loader(
        (_) => (status: 200, posts: _posts(3), lastModified: _at(4)),
      );
      await thread.open();
      await pumpEventQueue();
      expect(store.copies['g_1']!.lastModified, _at(4));
      thread.dispose();
    });

    test('asked again meanwhile, it waits for the answer on its way', () {
      fakeAsync((FakeAsync async) {
        int asked = 0;
        final Completer<ThreadUpdate> later = Completer<ThreadUpdate>();
        final ThreadLoader thread = loader((_) {
          asked++;
          return asked == 1
              ? (status: 200, posts: _posts(3), lastModified: _at(1))
              : later.future;
        });
        thread.open();
        async.flushMicrotasks();

        final Future<int?> first = thread.update();
        final Future<int?> again = thread.update();
        async.flushMicrotasks();
        expect(asked, 2);
        expect(identical(first, again), isTrue);

        later.complete((status: 200, posts: _posts(5), lastModified: _at(2)));
        async.flushMicrotasks();
        expect(thread.posts.length, 5);
        thread.dispose();
      });
    });
  });

  group('posts 4chan deleted', () {
    test('stay, marked deleted, where they were', () {
      final List<Post> merged = mergeFreshPosts(_posts(5), <Post>[
        for (final Post post in _posts(6))
          if (post.no != 3) post,
      ]);
      expect(merged.map((Post p) => p.no), [1, 2, 3, 4, 5, 6]);
      expect(merged.where((Post p) => p.deleted).map((Post p) => p.no), [3]);
    });

    test('come back as they are if 4chan has them again', () {
      final List<Post> merged = mergeFreshPosts(<Post>[
        for (final Post post in _posts(4)) post.markedDeleted,
      ], _posts(4));
      expect(merged.where((Post p) => p.deleted), isEmpty);
    });

    test('newer than what 4chan answered are left out', () {
      // An answer from before they were posted.
      final List<Post> merged = mergeFreshPosts(_posts(6), _posts(4));
      expect(merged.map((Post p) => p.no), [1, 2, 3, 4]);
    });

    test('the newest too, once 4chan says it changed since', () {
      final List<Post> merged = mergeFreshPosts(
        _posts(6),
        _posts(5),
        newer: true,
      );
      expect(merged.map((Post p) => p.no), [1, 2, 3, 4, 5, 6]);
      expect(merged.last.deleted, isTrue);
    });

    test('the newest, while it is open', () {
      fakeAsync((FakeAsync async) {
        int asked = 0;
        final ThreadLoader thread = loader((_) {
          asked++;
          return (
            status: 200,
            posts: _posts(asked == 1 ? 5 : 4),
            lastModified: _at(asked),
          );
        });
        thread.open();
        async.flushMicrotasks();
        async.elapse(ThreadLoader.minInterval);

        expect(asked, 2);
        expect(thread.posts.map((Post p) => p.no), [1, 2, 3, 4, 5]);
        expect(thread.posts.last.deleted, isTrue);
        thread.dispose();
      });
    });

    test('are kept with the copy', () {
      final Post post = Post(board: 'g', no: 2, com: 'Hi').markedDeleted;
      final Post read = Post.fromJson(post.toJson(), 'g');
      expect(read.deleted, isTrue);
      expect(read.com, 'Hi');
      expect(
        Post.fromJson(Post(board: 'g', no: 2).toJson(), 'g').deleted,
        isFalse,
      );
    });

    test('while it is open, stay on show', () {
      fakeAsync((FakeAsync async) {
        save(_posts(5));
        int asked = 0;
        final ThreadLoader thread = loader((_) {
          asked++;
          return (
            status: 200,
            posts: asked == 1
                ? _posts(5)
                : <Post>[
                    for (final Post post in _posts(6))
                      if (post.no != 2) post,
                  ],
            lastModified: '$asked',
          );
        });
        thread.open();
        async.flushMicrotasks();
        async.elapse(ThreadLoader.minInterval);

        expect(thread.posts.map((Post p) => p.no), [1, 2, 3, 4, 5, 6]);
        expect(thread.posts[1].deleted, isTrue);
        expect(store.copies['g_1']!.posts[1].deleted, isTrue);
        thread.dispose();
      });
    });
  });
}
