import 'dart:async';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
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
  final List<String> touched = <String>[];

  @override
  Future<void> keep(
    String board,
    int thread,
    List<Post> posts, {
    DateTime? savedAt,
    String? source,
    String? lastModified,
    bool saving = false,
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

  @override
  Future<void> touch(String board, int thread) async =>
      touched.add('${board}_$thread');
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
  late ThreadStore appStore;
  late OfflineThreads appOffline;

  setUp(() {
    appStore = ThreadStore.instance;
    appOffline = OfflineThreads.instance;
    store = _MemoryStore();
    ThreadStore.instance = store;
    // Nothing's saved for offline.
    OfflineThreads.instance = OfflineThreads(() async => Directory.systemTemp);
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

  test('a kept copy shows at once, then the thread as it is now', () {
    fakeAsync((FakeAsync async) {
      store.copies['g_1'] = (
        posts: _posts(20),
        savedAt: DateTime(2026, 12),
        source: null,
        lastModified: null,
      );
      final Completer<ThreadUpdate> answer = Completer<ThreadUpdate>();
      final ThreadLoader thread = loader((_) => answer.future);

      thread.open();
      async.flushMicrotasks();
      expect(heard, [(newest: 20, fresh: false)]);
      expect(thread.copySavedAt, DateTime(2026, 12));
      expect(thread.isCatchingUp, isTrue);
      expect(store.touched, ['g_1']);

      answer.complete((status: 200, posts: _posts(35), lastModified: 'a'));
      async.flushMicrotasks();
      expect(heard.last, (newest: 35, fresh: true));
      expect(thread.copySavedAt, isNull);
      expect(thread.isCatchingUp, isFalse);
      expect(store.copies['g_1']!.posts.last.no, 35);
      thread.dispose();
    });
  });

  test('without a copy, it waits for 4chan', () async {
    final ThreadLoader thread = loader(
      (_) => (status: 200, posts: _posts(3), lastModified: 'a'),
    );
    final List<Post> posts = await thread.open();
    expect(posts.last.no, 3);
    expect(heard, [(newest: 3, fresh: true)]);
    thread.dispose();
  });

  test('without a copy, a deleted thread is an error', () async {
    final ThreadLoader thread = loader(
      (_) => (status: 404, posts: null, lastModified: null),
    );
    await expectLater(thread.open(), throwsA(isA<ThreadNotFound>()));
    thread.dispose();
  });

  test('offline, the copy stays and it tries again', () {
    fakeAsync((FakeAsync async) {
      store.copies['g_1'] = (
        posts: _posts(5),
        savedAt: DateTime(2026, 12),
        source: null,
        lastModified: null,
      );
      int asked = 0;
      final ThreadLoader thread = loader((_) {
        asked++;
        throw const SocketException('offline');
      });
      thread.open();
      async.flushMicrotasks();
      expect(asked, 1);
      expect(thread.isCatchingUp, isFalse);
      // Still the copy, which the header now speaks of.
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

  test('deleted from 4chan, what was shown stays', () {
    fakeAsync((FakeAsync async) {
      store.copies['g_1'] = (
        posts: _posts(5),
        savedAt: DateTime(2026, 12),
        source: null,
        lastModified: null,
      );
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
        return (status: 304, posts: null, lastModified: 'a');
      }, inForeground: () => foreground);
      store.copies['g_1'] = (
        posts: _posts(3),
        savedAt: DateTime(2026, 12),
        source: null,
        lastModified: null,
      );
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

      foreground = true;
      async.elapse(ThreadLoader.maxInterval);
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
        return (status: 304, posts: null, lastModified: 'a');
      }, inForeground: () => foreground);
      store.copies['g_1'] = (
        posts: _posts(3),
        savedAt: DateTime(2026, 12),
        source: null,
        lastModified: null,
      );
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
    test('since the copy, which is the thread as it is if nothing has', () {
      fakeAsync((FakeAsync async) {
        store.copies['g_1'] = (
          posts: _posts(5),
          savedAt: DateTime(2026, 12),
          source: null,
          lastModified: _at(1),
        );
        final List<String> asked = <String>[];
        final ThreadLoader thread = loader((String since) {
          asked.add(since);
          return (status: 304, posts: null, lastModified: _at(1));
        });
        thread.open();
        async.flushMicrotasks();

        expect(asked, [_at(1)]);
        expect(heard, [(newest: 5, fresh: false), (newest: 5, fresh: true)]);
        expect(thread.copySavedAt, isNull);
        expect(thread.lastModified, _at(1));
        thread.dispose();
      });
    });

    test('an answer from before what is on show is left out', () {
      fakeAsync((FakeAsync async) {
        store.copies['g_1'] = (
          posts: _posts(6),
          savedAt: DateTime(2026, 12),
          source: null,
          lastModified: _at(2),
        );
        final ThreadLoader thread = loader(
          (_) => (status: 200, posts: _posts(4), lastModified: _at(1)),
        );
        thread.open();
        async.flushMicrotasks();

        expect(heard, [(newest: 6, fresh: false)]);
        expect(thread.posts.length, 6);
        expect(store.copies['g_1']!.lastModified, _at(2));
        thread.dispose();
      });
    });

    test('a copy of an archived thread is only asked once', () {
      fakeAsync((FakeAsync async) {
        store.copies['g_1'] = (
          posts: _posts(5, archived: 1),
          savedAt: DateTime(2026, 12),
          source: null,
          lastModified: _at(1),
        );
        int asked = 0;
        final ThreadLoader thread = loader((_) {
          asked++;
          return (status: 304, posts: null, lastModified: _at(1));
        });
        thread.open();
        async.elapse(const Duration(minutes: 5));
        expect(asked, 1);
        expect(thread.isLive, isFalse);
        thread.dispose();
      });
    });

    test('is kept with the copy', () async {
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
