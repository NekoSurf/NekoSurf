import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_chan/bookmarks/bookmark.dart';
import 'package:flutter_chan/bookmarks/bookmarks_model.dart';
import 'package:flutter_chan/chan/catalog.dart';
import 'package:flutter_chan/chan/post.dart';
import 'package:flutter_chan/history/thread_memory.dart';
import 'package:flutter_chan/history/watched_posts_model.dart';
import 'package:flutter_chan/settings/settings_model.dart';
import 'package:flutter_chan/thread/post_hiding.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

String _stored(Bookmark bookmark) => json.encode(bookmark);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('BookmarksProvider', () {
    test('keeps one bookmark per thread, whatever its details', () async {
      SharedPreferences.setMockInitialValues({
        'favoriteThreads': [
          _stored(Bookmark(board: 'g', no: 1, sub: 'Old title')),
          _stored(Bookmark(board: 'g', no: 1, sub: 'New title')),
          _stored(Bookmark(board: 'g', no: 2)),
          'not json',
        ],
      });
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final BookmarksProvider bookmarks = BookmarksProvider(prefs);

      // Newest first; the duplicate and the corrupt entry are gone.
      expect(bookmarks.bookmarks.map((b) => b.key), ['g/2', 'g/1']);
      expect(bookmarks.bookmarks.last.sub, 'Old title');

      // Matched by thread, not by the title or image it was saved with.
      final Bookmark same = Bookmark(board: 'g', no: 1, com: 'Changed');
      expect(bookmarks.isBookmarked(same), isTrue);
      await bookmarks.addBookmark(same);
      expect(bookmarks.bookmarks, hasLength(2));

      await bookmarks.removeBookmark(same);
      expect(bookmarks.bookmarks.map((b) => b.key), ['g/2']);
      // Numbered in the order they were stored, from before when they were
      // bookmarked was kept.
      expect(prefs.getStringList('favoriteThreads'), [
        _stored(Bookmark(board: 'g', no: 2, addedAt: 2)),
      ]);
    });

    test('sorts oldest first on request', () async {
      SharedPreferences.setMockInitialValues({
        'favoriteThreads': [
          _stored(Bookmark(board: 'g', no: 1)),
          _stored(Bookmark(board: 'v', no: 2)),
        ],
      });
      final BookmarksProvider bookmarks = BookmarksProvider(
        await SharedPreferences.getInstance(),
      )..setNewestFirst(false);

      expect(bookmarks.bookmarks.map((b) => b.key), ['g/1', 'v/2']);
    });

    test('remembers the order chosen', () async {
      SharedPreferences.setMockInitialValues({});
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      BookmarksProvider(prefs).setNewestFirst(false);
      expect(BookmarksProvider(prefs).newestFirst, isFalse);
    });

    test('removes several at once, leaving the rest', () async {
      SharedPreferences.setMockInitialValues({
        'favoriteThreads': [
          _stored(Bookmark(board: 'g', no: 1)),
          _stored(Bookmark(board: 'v', no: 2)),
          _stored(Bookmark(board: 'g', no: 3)),
        ],
      });
      final BookmarksProvider bookmarks = BookmarksProvider(
        await SharedPreferences.getInstance(),
      );
      await bookmarks.removeBookmarks({'g/1', 'g/3', 'x/9'});
      expect(bookmarks.bookmarks.map((b) => b.key), ['v/2']);
    });
  });

  group('SettingsProvider', () {
    test(
      'threads are nested until flat is chosen, which is remembered',
      () async {
        SharedPreferences.setMockInitialValues({});
        final SharedPreferences prefs = await SharedPreferences.getInstance();

        final SettingsProvider settings = SettingsProvider(prefs);
        expect(settings.threadLayout.value, ThreadLayout.nested);

        await settings.threadLayout.set(ThreadLayout.flat);
        expect(SettingsProvider(prefs).threadLayout.value, ThreadLayout.flat);
      },
    );

    test('has the saved settings as soon as it exists', () async {
      SharedPreferences.setMockInitialValues({
        'boardSort': 'byReplyCount',
        'boardViewMode': 'no longer a mode',
        'allowNSFW': true,
      });
      final SettingsProvider settings = SettingsProvider(
        await SharedPreferences.getInstance(),
      );

      expect(settings.boardSort.value, Sort.byReplyCount);
      expect(settings.boardViewMode.value, ViewMode.grid);
      expect(settings.allowNSFW.value, isTrue);
      expect(settings.trackHistory.value, isTrue);
    });

    test('saves changes and hides threads by pattern', () async {
      SharedPreferences.setMockInitialValues({});
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final SettingsProvider settings = SettingsProvider(prefs);

      await settings.boardViewMode.set(ViewMode.list);
      await settings.addHiddenThreadPattern('linux');
      // Not a valid regex: matched as plain text instead.
      await settings.addHiddenThreadPattern('(unclosed');

      expect(prefs.getString('boardViewMode'), 'list');
      expect(prefs.getStringList('hiddenThreadPatterns'), [
        'linux',
        '(unclosed',
      ]);
      expect(
        settings.isThreadHidden(Post(board: 'g', no: 1, sub: 'Linux general')),
        isTrue,
      );
      expect(
        settings.isThreadHidden(
          Post(board: 'g', no: 1, com: 'an (unclosed one'),
        ),
        isTrue,
      );
      expect(
        settings.isThreadHidden(Post(board: 'g', no: 1, sub: 'Windows')),
        isFalse,
      );
    });

    test('edits thread filters in place', () async {
      SharedPreferences.setMockInitialValues({});
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final SettingsProvider settings = SettingsProvider(prefs);

      await settings.addHiddenThreadPattern(r'Linux general \#123');
      await settings.addHiddenThreadPattern('crypto');
      await settings.addHiddenThreadPattern('ai');

      await settings.editHiddenThreadPattern(r'Linux general \#123', ' linux ');
      expect(settings.hiddenThreadPatterns, ['linux', 'crypto', 'ai']);
      expect(prefs.getStringList('hiddenThreadPatterns'), [
        'linux',
        'crypto',
        'ai',
      ]);
      expect(
        settings.isThreadHidden(Post(board: 'g', no: 1, sub: 'Linux thread')),
        isTrue,
      );

      // Made the same as another: only one is kept.
      await settings.editHiddenThreadPattern('ai', 'crypto');
      expect(settings.hiddenThreadPatterns, ['linux', 'crypto']);

      // Cleared: removed.
      await settings.editHiddenThreadPattern('crypto', '  ');
      expect(settings.hiddenThreadPatterns, ['linux']);
    });

    test('highlights threads, kept and edited like thread filters', () async {
      SharedPreferences.setMockInitialValues({});
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final SettingsProvider settings = SettingsProvider(prefs);

      await settings.addHighlightPattern('cats?');
      await settings.addHighlightPattern('dogs');
      expect(prefs.getStringList('highlightThreadPatterns'), ['cats?', 'dogs']);
      expect(
        settings.isThreadHighlighted(Post(board: 'an', no: 1, sub: 'CATS')),
        isTrue,
      );
      expect(
        settings.isThreadHighlighted(Post(board: 'an', no: 1, com: 'a dog')),
        isFalse,
      );
      // Highlighting hides nothing.
      expect(
        settings.isThreadHidden(Post(board: 'an', no: 1, sub: 'cats')),
        isFalse,
      );

      await settings.editHighlightPattern('dogs', 'dog');
      expect(settings.highlightThreadPatterns, ['cats?', 'dog']);
      await settings.removeHighlightPattern('cats?');
      expect(SettingsProvider(prefs).highlightThreadPatterns, ['dog']);
    });

    test('lists highlighted threads first, after the stickies', () {
      final List<Post> threads = [
        Post(board: 'g', no: 1, sticky: 1),
        Post(board: 'g', no: 2),
        Post(board: 'g', no: 3, sub: 'cats'),
        Post(board: 'g', no: 4),
        Post(board: 'g', no: 5, sub: 'more cats'),
      ];
      expect(
        highlightedFirst(
          threads,
          (Post post) => post.sub?.contains('cats') ?? false,
        ).map((Post post) => post.no),
        [1, 3, 5, 2, 4],
      );
    });

    test('edits keyword post filters in place', () async {
      SharedPreferences.setMockInitialValues({});
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final SettingsProvider settings = SettingsProvider(prefs);
      final PostFilter spoilers = PostFilter(
        PostFilterKind.text,
        'spoilers ahead',
      );
      final PostFilter anon = PostFilter(PostFilterKind.name, 'Anonymous');

      await settings.addPostFilter(spoilers);
      await settings.addPostFilter(anon);
      await settings.editPostFilter(spoilers, ' spoiler ');

      expect(settings.postFilters, [
        PostFilter(PostFilterKind.text, 'spoiler'),
        anon,
      ]);
      expect(prefs.getStringList('postFilters'), [
        'text:spoiler',
        'name:Anonymous',
      ]);

      await settings.editPostFilter(
        PostFilter(PostFilterKind.text, 'spoiler'),
        '',
      );
      expect(settings.postFilters, [anon]);
    });

    test('turning thread filters off shows matching threads', () async {
      SharedPreferences.setMockInitialValues({});
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final SettingsProvider settings = SettingsProvider(prefs);
      final Post linux = Post(board: 'g', no: 1, sub: 'Linux general');

      await settings.addHiddenThreadPattern('linux');
      expect(settings.isThreadListed(linux), isFalse);

      await settings.hideFilteredThreads.set(false);
      expect(settings.isThreadHidden(linux), isFalse);
      expect(settings.isThreadListed(linux), isTrue);
      // Still known to match, so boards can show it faded.
      expect(settings.matchesThreadFilter(linux), isTrue);
      expect(
        settings.matchesThreadFilter(Post(board: 'g', no: 2, sub: 'Windows')),
        isFalse,
      );
    });
  });

  group('WatchedPostsProvider', () {
    Future<WatchedPostsProvider> watchedProvider() async {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final WatchedPostsProvider watched = WatchedPostsProvider(prefs);
      addTearDown(watched.dispose);
      // Let the cleanup it starts with finish.
      await Future<void>.delayed(Duration.zero);
      return watched;
    }

    // Leaving the app is what stores what hasn't been yet.
    Future<void> goToBackground(WatchedPostsProvider watched) async {
      watched.didChangeAppLifecycleState(AppLifecycleState.paused);
      await Future<void>.delayed(Duration.zero);
    }

    test(
      'a thread opened for the first time is unread, but nothing new',
      () async {
        SharedPreferences.setMockInitialValues({});
        final WatchedPostsProvider watched = await watchedProvider();

        watched.noteThreadPosts(1, [1, 2, 3]);

        // All but the opening post, till they've been on screen.
        expect(watched.unseenPosts(1), {2, 3});
        expect(watched.newPosts(1), isEmpty);
      },
    );

    group('what is listed below the thread', () {
      List<int> upTo(int last) => <int>[for (int no = 1; no <= last; no++) no];

      test('the first time, nothing: what comes while open is', () async {
        SharedPreferences.setMockInitialValues({});
        final WatchedPostsProvider watched = await watchedProvider();

        expect(watched.openThread(1, upTo(10)), (
          bottomAfter: null,
          movedFrom: null,
        ));
        watched.noteThreadPosts(1, upTo(10));
        watched.noteThreadPosts(1, upTo(12));
        watched.markThreadSeen(1);

        // Read, but nothing new since: still below.
        expect(watched.openThread(1, upTo(12)), (
          bottomAfter: 10,
          movedFrom: null,
        ));
      });

      test('stays as it is till all of it is read', () async {
        SharedPreferences.setMockInitialValues({});
        final WatchedPostsProvider watched = await watchedProvider();
        watched.noteThreadPosts(1, upTo(10));
        watched.markThreadSeen(1);

        // 11 and 12 are new: listed below.
        expect(watched.openThread(1, upTo(12)), (
          bottomAfter: 10,
          movedFrom: null,
        ));
        watched.noteThreadPosts(1, upTo(12));
        watched.markPostsSeen(1, [11]);

        // 12 isn't read: 13 joins them.
        expect(watched.openThread(1, upTo(13)), (
          bottomAfter: 10,
          movedFrom: null,
        ));
        watched.noteThreadPosts(1, upTo(13));
        watched.markPostsSeen(1, [12, 13]);

        // All read, but nothing new: as it was.
        expect(watched.openThread(1, upTo(13)), (
          bottomAfter: 10,
          movedFrom: null,
        ));
        // Something new: what was below moves into the thread.
        expect(watched.openThread(1, upTo(14)), (
          bottomAfter: 13,
          movedFrom: 10,
        ));
        expect(watched.threadMemory(1)?.bottomAfter, 13);
      });

      test("posts that can't be read don't keep it from moving", () async {
        SharedPreferences.setMockInitialValues({});
        final WatchedPostsProvider watched = await watchedProvider();
        watched.noteThreadPosts(1, upTo(10));
        watched.markThreadSeen(1);
        watched.openThread(1, upTo(12));
        watched.noteThreadPosts(1, upTo(12));
        watched.markPostsSeen(1, [11]);

        // 12 is hidden.
        expect(watched.openThread(1, upTo(13), unreadable: {12}), (
          bottomAfter: 12,
          movedFrom: 10,
        ));
      });

      test('from before it was kept, all is in the thread', () async {
        SharedPreferences.setMockInitialValues({
          'threadMemory': json.encode(<String, dynamic>{
            '1': ThreadMemory(newestPost: 10, unseen: {9, 10}).toJson(),
          }),
        });
        final WatchedPostsProvider watched = await watchedProvider();

        expect(watched.openThread(1, upTo(12)), (
          bottomAfter: 10,
          movedFrom: null,
        ));
      });
    });

    test('posts after the newest known are new, until seen', () async {
      SharedPreferences.setMockInitialValues({});
      final WatchedPostsProvider watched = await watchedProvider();

      watched.noteThreadPosts(1, [1, 2, 3]);
      watched.noteThreadPosts(1, [1, 2, 3, 4, 5]);
      expect(watched.unseenPosts(1), {2, 3, 4, 5});
      expect(watched.newPosts(1), {4, 5});

      watched.markPostsSeen(1, [4]);
      expect(watched.newPosts(1), {5});
    });

    test('fewer posts than before never bring read ones back', () async {
      SharedPreferences.setMockInitialValues({});
      final WatchedPostsProvider watched = await watchedProvider();

      watched.noteThreadPosts(1, [for (int i = 1; i <= 30; i++) i]);
      watched.markThreadSeen(1);
      // An older list of the thread, as in a copy.
      watched.noteThreadPosts(1, [for (int i = 1; i <= 20; i++) i]);
      watched.noteThreadPosts(1, [for (int i = 1; i <= 35; i++) i]);

      expect(watched.unseenPosts(1), {31, 32, 33, 34, 35});
      expect(watched.newPosts(1), {31, 32, 33, 34, 35});
    });

    test('an answer behind the newest leaves newer posts unread', () async {
      SharedPreferences.setMockInitialValues({});
      final WatchedPostsProvider watched = await watchedProvider();

      watched.noteThreadPosts(1, [1, 2, 3]);
      watched.noteThreadPosts(1, [1, 2, 3, 4, 5]);
      // From a server that hadn't caught up yet.
      watched.noteThreadPosts(1, [1, 2, 3, 4]);
      expect(watched.newPosts(1), {4, 5});

      watched.noteThreadPosts(1, [1, 2, 3, 4, 5]);
      expect(watched.newPosts(1), {4, 5});
    });

    test("posts 4chan deleted aren't unread, or replies", () async {
      SharedPreferences.setMockInitialValues({});
      final WatchedPostsProvider watched = await watchedProvider();

      watched.noteThreadPosts(1, [1, 2, 3]);
      watched.noteThreadPosts(1, [1, 2, 3, 4, 5], deleted: {3, 5});

      expect(watched.unseenPosts(1), {2, 4});
      watched.markPostsSeen(1, [2, 4]);
      // 4chan counts the replies it has: 2, 4 and one that's come since.
      expect(watched.newReplies(1, 3), 1);
    });

    test('marking a thread read clears what was left unread', () async {
      SharedPreferences.setMockInitialValues({});
      final WatchedPostsProvider watched = await watchedProvider();

      watched.noteThreadPosts(1, [1, 2, 3]);
      watched.noteThreadPosts(1, [1, 2, 3, 4, 5]);
      watched.markThreadSeen(1);

      expect(watched.unseenPosts(1), isEmpty);
      expect(watched.newPosts(1), isEmpty);
      expect(watched.newReplies(1, 4), 0);

      // Replies after that are unread again.
      watched.noteThreadPosts(1, [1, 2, 3, 4, 5, 6]);
      expect(watched.unseenPosts(1), {6});
      expect(watched.newReplies(1, 5), 1);
    });

    test(
      'what was skipped the first time counts with what came since',
      () async {
        SharedPreferences.setMockInitialValues({});
        final WatchedPostsProvider watched = await watchedProvider();

        // 200 posts, of which the first 45 replies were read; 4 came since.
        final List<int> thread = [for (int i = 1; i <= 201; i++) i];
        watched.noteThreadPosts(1, thread);
        watched.markPostsSeen(1, [for (int i = 2; i <= 46; i++) i]);

        expect(watched.newReplies(1, 204), 155 + 4);
        watched.noteThreadPosts(1, [...thread, 202, 203, 204, 205]);
        expect(watched.newReplies(1, 204), 159);
        expect(watched.newPosts(1), {202, 203, 204, 205});
      },
    );

    test('a thread first read before unread posts were kept is as it was', () {
      final ThreadMemory memory = ThreadMemory.fromJson({
        'newest': 3,
        'replies': 2,
        'unseen': [4],
      });
      expect(memory.firstNewestPost, isNull);
      expect(ThreadMemory.fromJson(memory.toJson()).unseen, {4});
    });

    test(
      "remembers a thread's place and folds, until it's forgotten",
      () async {
        SharedPreferences.setMockInitialValues({});
        final WatchedPostsProvider watched = await watchedProvider();

        watched.rememberPlace(1, post: 7, path: '3/7', alignment: -0.25);
        watched.rememberFolds(1, folded: {'3', '3/7'}, primaryParents: {7: 3});
        await goToBackground(watched);

        final WatchedPostsProvider again = await watchedProvider();
        expect(again.threadMemory(1)?.topPost, 7);
        expect(again.threadMemory(1)?.topPath, '3/7');
        expect(again.threadMemory(1)?.topAlignment, -0.25);
        expect(again.threadMemory(1)?.folded, {'3', '3/7'});
        expect(again.threadMemory(1)?.primaryParents, {7: 3});
      },
    );

    test(
      'stores each change, encoding only the threads that changed',
      () async {
        SharedPreferences.setMockInitialValues({});
        final WatchedPostsProvider watched = await watchedProvider();

        watched.noteThreadPosts(1, [1, 2, 3]);
        watched.noteThreadPosts(2, [2, 4, 5]);
        await goToBackground(watched);
        watched.markPostsSeen(2, [4]);
        await goToBackground(watched);

        final WatchedPostsProvider again = await watchedProvider();
        expect(again.unseenPosts(1), {2, 3});
        expect(again.unseenPosts(2), {5});
        final SharedPreferences prefs = await SharedPreferences.getInstance();
        expect(
          json.decode(prefs.getString('threadMemory')!),
          json.decode(
            json.encode(<String, dynamic>{
              '1': watched.threadMemory(1)!.toJson(),
              '2': watched.threadMemory(2)!.toJson(),
            }),
          ),
        );
      },
    );

    test('what older versions kept of where posts were listed goes', () async {
      SharedPreferences.setMockInitialValues({
        'threadMemory': json.encode(<String, dynamic>{
          '1': <String, dynamic>{
            'newest': 3,
            'unseen': <int>[],
            'batches': <int>[2, 3],
            'lastRead': DateTime.now().toIso8601String(),
          },
        }),
      });
      final WatchedPostsProvider watched = await watchedProvider();
      expect(watched.threadMemory(1)?.newestPost, 3);
      expect(watched.threadMemory(1)?.toJson(), isNot(contains('batches')));
    });

    String lastOpen(Duration ago) => json.encode(<String, dynamic>{
      '1': ThreadMemory(
        knownReplies: 3,
        lastRead: DateTime.now().subtract(ago),
      ).toJson(),
    });

    test('forgets a thread not open for longer than it should keep', () async {
      SharedPreferences.setMockInitialValues({
        'threadMemory': lastOpen(const Duration(days: 8)),
      });
      final WatchedPostsProvider watched = await watchedProvider();
      // Not till it's known which threads are bookmarked or saved.
      expect(watched.threadMemory(1), isNotNull);

      watched.keepThreads(const {});
      expect(watched.threadMemory(1), isNull);
      expect(watched.newReplies(1, 5), isNull);
    });

    test('keeps a bookmarked or saved thread till it no longer is', () async {
      SharedPreferences.setMockInitialValues({
        'threadMemory': lastOpen(const Duration(days: 8)),
      });
      final WatchedPostsProvider watched = await watchedProvider();
      watched.keepThreads(const {1});
      expect(watched.newReplies(1, 5), 2);

      // Still kept when the app is back.
      watched.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await Future<void>.delayed(Duration.zero);
      expect(watched.newReplies(1, 5), 2);

      watched.keepThreads(const {2});
      expect(watched.threadMemory(1), isNull);
    });

    test('keeps a thread opened recently, and being there renews it', () async {
      SharedPreferences.setMockInitialValues({
        'threadMemory': lastOpen(const Duration(days: 6)),
      });
      final WatchedPostsProvider watched = await watchedProvider();
      expect(watched.newReplies(1, 5), 2);

      watched.rememberPlace(1, post: 7, path: '7', alignment: 0.5);

      expect(
        DateTime.now().difference(watched.threadMemory(1)!.lastRead),
        lessThan(const Duration(minutes: 1)),
      );
    });

    test("a thread that hasn't been open has no count", () async {
      SharedPreferences.setMockInitialValues({});
      final WatchedPostsProvider watched = await watchedProvider();

      expect(watched.newReplies(1, 5), isNull);
    });

    test('what older versions kept is dropped', () async {
      SharedPreferences.setMockInitialValues({
        'watchedPosts': <String>[
          '{"postIndex":2,"thread":1,"watchedAt":"2026-11-05T00:00:00.000"}',
        ],
      });
      final WatchedPostsProvider watched = await watchedProvider();

      expect(watched.newReplies(1, 5), isNull);
      expect(
        (await SharedPreferences.getInstance()).containsKey('watchedPosts'),
        isFalse,
      );
    });

    test('counts what is unseen, and what was posted since loading', () async {
      SharedPreferences.setMockInitialValues({});
      final WatchedPostsProvider watched = await watchedProvider();

      watched.noteThreadPosts(1, [1, 2, 3]);
      watched.markPostsSeen(1, [2, 3]);
      watched.noteThreadPosts(1, [1, 2, 3, 4, 5]);

      expect(watched.newReplies(1, 4), 2);
      expect(watched.newReplies(1, 5), 3);

      watched.markPostsSeen(1, [4]);
      expect(watched.newReplies(1, 4), 1);

      watched.markPostsSeen(1, [5]);
      expect(watched.newReplies(1, 4), 0);
    });

    test('a deleted post is no longer new', () async {
      SharedPreferences.setMockInitialValues({});
      final WatchedPostsProvider watched = await watchedProvider();

      watched.noteThreadPosts(1, [1]);
      watched.noteThreadPosts(1, [1, 2, 3]);
      watched.noteThreadPosts(1, [1, 3]);

      expect(watched.unseenPosts(1), {3});
    });

    test('new posts are remembered, and cleared with watched posts', () async {
      SharedPreferences.setMockInitialValues({});
      final WatchedPostsProvider watched = await watchedProvider();

      watched.noteThreadPosts(1, [1]);
      watched.noteThreadPosts(1, [1, 2]);
      await goToBackground(watched);

      final WatchedPostsProvider again = await watchedProvider();
      expect(again.unseenPosts(1), {2});
    });
  });
}
