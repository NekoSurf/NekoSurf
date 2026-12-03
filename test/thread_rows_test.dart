import 'package:flutter_chan/chan/post.dart';
import 'package:flutter_chan/thread/thread_branch.dart';
import 'package:flutter_chan/thread/thread_posts.dart';
import 'package:flutter_chan/thread/thread_rows.dart';
import 'package:flutter_chan/ui/colors.dart';
import 'package:flutter_test/flutter_test.dart';

/// A reply's comment quoting [ids], as 4chan marks quotes up.
String _quoting(List<int> ids) => [
  for (final int id in ids)
    '<a href="#p$id" class="quotelink">&gt;&gt;$id</a><br>',
].join();

List<int?> _numbers(List<ThreadRow> rows) => [for (final r in rows) r.post.no];

/// The parts of [posts] split by number: those up to the first of [bounds]
/// are the thread, each later part goes up to the next, and the rest are
/// the last.
Map<int, int> _partsBy(List<Post> posts, List<int> bounds) {
  int partOf(int no) {
    for (int index = 0; index < bounds.length; index++) {
      if (no <= bounds[index]) {
        return index;
      }
    }
    return bounds.length;
  }

  return <int, int>{
    for (final Post post in posts)
      if (partOf(post.no) > 0) post.no: partOf(post.no),
  };
}

List<ThreadRow> _nested(
  List<Post> posts, {
  Set<String> collapsed = const <String>{},
  Map<int, int> primaryParents = const <int, int>{},
  Set<int>? treePosts,
  List<int> batches = const <int>[],
  Map<int, int>? parts,
  Set<int> hidden = const <int>{},
}) {
  return buildNestedRows(
    posts,
    children: buildReplyChildrenIndex(posts),
    collapsed: collapsed,
    primaryParents: primaryParents,
    treePosts: treePosts,
    parts: parts ?? _partsBy(posts, batches),
    hidden: hidden,
  );
}

ThreadRow _row(List<ThreadRow> rows, int no) =>
    rows.firstWhere((r) => r.post.no == no);

void main() {
  // 1 is the opening post.
  // 2 and 6 answer it, 5 answers nothing; 3 and 4 hang under 2, 7 under 3.
  final List<Post> posts = [
    Post(board: 'g', no: 1),
    Post(board: 'g', no: 2, com: _quoting([1])),
    Post(board: 'g', no: 3, com: _quoting([2])),
    Post(board: 'g', no: 4, com: _quoting([2])),
    Post(board: 'g', no: 5, com: 'no quote'),
    Post(board: 'g', no: 6, com: _quoting([1])),
    Post(board: 'g', no: 7, com: _quoting([3])),
  ];

  group('buildNestedRows', () {
    group('with replies that came while away', () {
      // Read up to 6 before; 7 to 10 came since. 7 answers 3, which was
      // read, 8 answers 7, 9 answers the opening post, 10 answers 4.
      final List<Post> later = [
        ...posts,
        Post(board: 'g', no: 8, com: _quoting([7])),
        Post(board: 'g', no: 9, com: _quoting([1])),
        Post(board: 'g', no: 10, com: _quoting([4])),
      ];
      const Set<int> away = {7, 8, 9, 10};
      const List<int> read = [6];

      test('lists them at the bottom, oldest first, as previews above', () {
        final List<ThreadRow> rows = _nested(later, batches: read);
        expect(_numbers(rows), [1, 2, 3, 7, 4, 10, 5, 6, 3, 7, 8, 9, 4, 10]);
      });

      test('in the thread, each is a preview under the post it answers', () {
        final List<ThreadRow> rows = _nested(later, batches: read);
        final ThreadRow standIn = rows[3];
        expect(standIn.post.no, 7);
        // A preview like any other: tapping shows it in full there.
        expect(standIn.isContext, isFalse);
        expect(standIn.isPreview, isTrue);
        expect(standIn.inFullAt, isNull);
        expect(standIn.ancestors, [2, 3]);
        // Its replies are with it at the bottom.
        expect(rows.where((r) => r.post.no == 8), hasLength(1));
        expect(standIn.replyCount, 1);
      });

      test('each under a preview of the post it answers', () {
        final List<ThreadRow> rows = _nested(later, batches: read);
        final ThreadRow context = rows[8];
        expect(context.post.no, 3);
        expect(context.isContext, isTrue);
        expect(context.isPreview, isTrue);
        final ThreadRow reply = rows[9];
        expect(reply.post.no, 7);
        expect(reply.ancestors, [3]);
        expect(reply.isPreview, isFalse);
        // A reply to a new reply stays under it.
        expect(_row(rows, 8).ancestors, [3, 7]);
        // One to the opening post is just new.
        expect(_row(rows, 9).ancestors, isEmpty);
        expect(_row(rows, 9).isContext, isFalse);
        expect(rows.map((r) => r.path).toSet(), hasLength(rows.length));
      });

      test('tapped in the thread, it is in full there, a preview below', () {
        final List<ThreadRow> rows = buildNestedRows(
          later,
          children: buildReplyChildrenIndex(later),
          parts: _partsBy(later, read),
          primaryParents: {7: 3},
        );
        expect(_numbers(rows), [1, 2, 3, 7, 8, 4, 10, 5, 6, 3, 7, 9, 4, 10]);
        final ThreadRow inThread = rows[3];
        expect(inThread.isPreview, isFalse);
        expect(rows[4].ancestors, [2, 3, 7]);
        final ThreadRow below = rows[10];
        expect(below.post.no, 7);
        expect(below.isPreview, isTrue);
        // Tapped, it goes back down.
        expect(below.inFullAt, ThreadRow.bottom);
        expect(rows.map((r) => r.path).toSet(), hasLength(rows.length));
      });

      test('tapped at the bottom again, it is back as it was', () {
        expect(
          _numbers(
            buildNestedRows(
              later,
              children: buildReplyChildrenIndex(later),
              parts: _partsBy(later, read),
              primaryParents: {7: ThreadRow.bottom},
            ),
          ),
          _numbers(_nested(later, batches: read)),
        );
      });

      test('on the next visit, it is in the thread wherever it was', () {
        final List<ThreadRow> rows = buildNestedRows(
          later,
          children: buildReplyChildrenIndex(later),
          primaryParents: {7: ThreadRow.bottom},
        );
        expect(_numbers(rows), [1, 2, 3, 7, 8, 4, 10, 5, 6, 9]);
        expect(rows[3].isPreview, isFalse);
      });

      test('a folded post still counts them as new', () {
        final List<ThreadRow> rows = buildNestedRows(
          later,
          children: buildReplyChildrenIndex(later),
          collapsed: {'2'},
          unseen: away,
          parts: _partsBy(later, read),
        );
        expect(_row(rows, 2).newReplies, 3);
        expect(_numbers(rows), [1, 2, 5, 6, 3, 7, 8, 9, 4, 10]);
      });

      test('nothing moves when nothing was new', () {
        expect(
          _numbers(_nested(later)),
          _numbers(
            buildNestedRows(later, children: buildReplyChildrenIndex(later)),
          ),
        );
        expect(_numbers(_nested(later)), [1, 2, 3, 7, 8, 4, 10, 5, 6, 9]);
      });
    });

    test('puts each reply under the post it answers', () {
      expect(_numbers(_nested(posts)), [1, 2, 3, 7, 4, 5, 6]);
    });

    test('keeps replies to the opening post at the top level', () {
      final List<ThreadRow> rows = _nested(posts);
      expect(_row(rows, 1).ancestors, isEmpty);
      expect(_row(rows, 2).ancestors, isEmpty);
      expect(_row(rows, 5).ancestors, isEmpty);
      expect(_row(rows, 6).ancestors, isEmpty);
      expect(_row(rows, 3).ancestors, [2]);
      expect(_row(rows, 4).ancestors, [2]);
      expect(_row(rows, 7).ancestors, [2, 3]);
    });

    test('counts the replies below each post', () {
      final List<ThreadRow> rows = _nested(posts);
      expect(_row(rows, 2).replyCount, 3);
      expect(_row(rows, 3).replyCount, 1);
      expect(_row(rows, 4).replyCount, 0);
    });

    test('remembers where each post is in the thread', () {
      final List<ThreadRow> rows = _nested(posts);
      for (final ThreadRow row in rows) {
        expect(posts[row.postIndex].no, row.post.no);
      }
    });

    test('folding hides the whole branch, but not the post itself', () {
      final List<ThreadRow> rows = _nested(posts, collapsed: {'2'});
      expect(_numbers(rows), [1, 2, 5, 6]);
      expect(_row(rows, 2).collapsed, isTrue);
      expect(_row(rows, 2).replyCount, 3);
      expect(_row(rows, 5).collapsed, isFalse);
    });

    test('counts the unseen posts folded away below a post', () {
      final List<ThreadRow> rows = buildNestedRows(
        posts,
        children: buildReplyChildrenIndex(posts),
        collapsed: {'2'},
        unseen: {3, 7, 6},
      );

      expect(_row(rows, 2).newReplies, 2);
      expect(_row(rows, 6).newReplies, 0);
    });

    test("doesn't count unseen posts that aren't hidden", () {
      final List<ThreadRow> rows = buildNestedRows(
        posts,
        children: buildReplyChildrenIndex(posts),
        unseen: {3, 7},
      );

      expect(_row(rows, 2).newReplies, 0);
    });

    test('folding inside a branch leaves the rest of it', () {
      expect(_numbers(_nested(posts, collapsed: {'2/3'})), [1, 2, 3, 4, 5, 6]);
    });

    test('folds a reply without replies, but never the opening post', () {
      final List<ThreadRow> rows = _nested(posts, collapsed: {'1', '2/4'});
      expect(_numbers(rows), [1, 2, 3, 7, 4, 5, 6]);
      expect(_row(rows, 1).collapsed, isFalse);
      expect(_row(rows, 4).collapsed, isTrue);
    });

    test('names each row by the way down to it', () {
      final List<ThreadRow> rows = _nested(posts);
      expect(_row(rows, 2).path, '2');
      expect(_row(rows, 7).path, '2/3/7');
      expect(_row(rows, 7).parent, 3);
      expect(_row(rows, 2).parent, ThreadRow.topLevel);
    });

    group('with posts that came while it was open', () {
      // 8 and 9 came while 1 to 7 were on screen: 8 answers 3, 9 answers 8.
      final List<Post> withNew = [
        ...posts,
        Post(board: 'g', no: 8, com: _quoting([3])),
        Post(board: 'g', no: 9, com: _quoting([8])),
      ];

      test('lists them at the bottom, leaving what is above as it was', () {
        final List<ThreadRow> rows = _nested(
          withNew,
          treePosts: {1, 2, 3, 4, 5, 6, 7},
          batches: [7],
        );
        expect(_numbers(rows), [1, 2, 3, 7, 4, 5, 6, 3, 8, 9]);
        expect(rows[7].isContext, isTrue);
        expect(_row(rows, 8).path, 'new:3/8');
        // A reply to one of them stays under it.
        expect(_row(rows, 9).ancestors, [3, 8]);
        // The counts match what's actually below the post.
        expect(_row(rows, 3).replyCount, 1);
      });

      test('the next time, they are at the bottom just the same', () {
        final List<ThreadRow> during = _nested(
          withNew,
          treePosts: {1, 2, 3, 4, 5, 6, 7},
          batches: [7],
        );
        final List<ThreadRow> next = _nested(withNew, batches: [7, 9]);
        final Iterable<String> bottom = during.skip(7).map((r) => r.path);
        expect(next.skip(next.length - 3).map((r) => r.path), bottom);
        // And a preview in the thread, under the post it answers.
        expect(_numbers(next), [1, 2, 3, 7, 8, 4, 5, 6, 3, 8, 9]);
        expect(next[4].isPreview, isTrue);
      });

      test('each new lot goes below the one before', () {
        final List<Post> more = [
          ...withNew,
          Post(board: 'g', no: 10, com: _quoting([8])),
        ];
        // 10 came after 8 and 9 were listed.
        final List<ThreadRow> rows = _nested(
          more,
          treePosts: {1, 2, 3, 4, 5, 6, 7, 8, 9},
          batches: [7, 9],
        );
        expect(_numbers(rows), [1, 2, 3, 7, 8, 4, 5, 6, 3, 8, 9, 8, 10]);
        expect(rows[11].isContext, isTrue);
        expect(_row(rows, 9).ancestors, [3, 8]);
      });
    });

    test('a reply whose parent was deleted moves to the top level', () {
      final List<ThreadRow> rows = _nested([
        Post(board: 'g', no: 1),
        Post(board: 'g', no: 3, com: _quoting([2])),
      ]);
      expect(_numbers(rows), [1, 3]);
      expect(_row(rows, 3).ancestors, isEmpty);
    });

    test('shows the count passed for the opening post', () {
      final List<ThreadRow> rows = buildNestedRows(
        posts,
        children: buildReplyChildrenIndex(posts),
        opReplyCount: 42,
      );
      expect(_row(rows, 1).replyCount, 42);
    });

    test('keeps a part of a thread where it is in the thread', () {
      final List<ThreadRow> rows = buildNestedRows(
        [posts[1], posts[2], posts[3], posts[6]],
        children: buildReplyChildrenIndex(posts),
        positions: {for (int i = 0; i < posts.length; i++) posts[i].no: i},
      );

      // 2 as the root, with 3 and 4 as the top level below it, and 7 under 3.
      expect(_numbers(rows), [2, 3, 7, 4]);
      expect(_row(rows, 3).ancestors, isEmpty);
      expect(_row(rows, 7).ancestors, [3]);
      expect(_row(rows, 7).postIndex, 6);
    });

    test('nests as deep as people reply', () {
      final List<Post> chain = [
        Post(board: 'g', no: 1),
        for (int no = 2; no <= 200; no++)
          Post(board: 'g', no: no, com: _quoting([no - 1])),
      ];

      final List<ThreadRow> rows = _nested(chain);

      expect(rows, hasLength(200));
      expect(_row(rows, 200).ancestors, hasLength(198));
    });

    group('a reply quoting several posts', () {
      // 1 is the opening post. 4 quotes 2 and 3, 5 quotes 2 twice, and 6 quotes
      // both 2 and 5, which is itself below 2.
      final List<Post> quoting = [
        Post(board: 'g', no: 1),
        Post(board: 'g', no: 2, com: _quoting([1])),
        Post(board: 'g', no: 3, com: _quoting([1])),
        Post(board: 'g', no: 4, com: _quoting([2, 3])),
        Post(board: 'g', no: 5, com: _quoting([2, 2])),
        Post(board: 'g', no: 6, com: _quoting([2, 5])),
      ];

      List<ThreadRow> rowsOf({Set<String> collapsed = const <String>{}}) =>
          _nested(quoting, collapsed: collapsed);

      ThreadRow at(List<ThreadRow> rows, String path) =>
          rows.firstWhere((r) => r.path == path);

      test('shows under every one of them', () {
        final List<ThreadRow> rows = rowsOf();

        expect(_numbers(rows), [1, 2, 4, 5, 6, 3, 4]);
        expect(at(rows, '2/4').ancestors, [2]);
        expect(at(rows, '3/4').ancestors, [3]);
      });

      test('shows once under a post it quotes twice', () {
        expect(rowsOf().where((r) => r.post.no == 5), hasLength(1));
      });

      test("doesn't repeat under a post it's already below another way", () {
        final List<ThreadRow> rows = rowsOf();

        expect(at(rows, '2/5/6').ancestors, [2, 5]);
        expect(rows.where((r) => r.path == '2/6'), isEmpty);
      });

      test('is simply repeated if short', () {
        expect(rowsOf().where((r) => r.isPreview), isEmpty);
      });

      test('counts as one reply, however many times it shows', () {
        final List<Post> posts = [
          Post(board: 'g', no: 1),
          Post(board: 'g', no: 2, com: _quoting([1])),
          Post(board: 'g', no: 3, com: _quoting([2])),
          Post(board: 'g', no: 4, com: _quoting([2])),
          Post(board: 'g', no: 5, com: _quoting([3, 4])),
        ];
        final List<ThreadRow> rows = _nested(posts);

        expect(_numbers(rows), [1, 2, 3, 5, 4, 5]);
        expect(_row(rows, 2).replyCount, 3);
      });

      test('shows at the top level too if it quotes the opening post', () {
        final List<Post> posts = [
          Post(board: 'g', no: 1),
          Post(board: 'g', no: 2, com: 'no quote'),
          Post(board: 'g', no: 3, com: _quoting([2, 1])),
        ];
        final List<ThreadRow> rows = _nested(posts);

        expect(_numbers(rows), [1, 2, 3, 3]);
        expect(at(rows, '2/3').ancestors, [2]);
        expect(at(rows, '3').ancestors, isEmpty);
      });

      test('stays below a reply to the opening post it also quotes', () {
        final List<ThreadRow> rows = _nested([
          Post(board: 'g', no: 1),
          Post(board: 'g', no: 2, com: _quoting([1])),
          Post(board: 'g', no: 3, com: _quoting([2, 1])),
        ]);

        expect(_numbers(rows), [1, 2, 3]);
        expect(at(rows, '2/3').ancestors, [2]);
      });

      test('folds in one place, leaving the other', () {
        final List<ThreadRow> rows = rowsOf(collapsed: {'2/4'});

        expect(at(rows, '2/4').collapsed, isTrue);
        expect(at(rows, '3/4').collapsed, isFalse);
      });

      test('folding hides its replies there', () {
        expect(_numbers(rowsOf(collapsed: {'2'})), [1, 2, 3, 4]);
      });

      test('a part of a thread keeps a reply that also quotes outside it', () {
        final List<Post> posts = [
          Post(board: 'g', no: 1),
          Post(board: 'g', no: 2, com: _quoting([1])),
          Post(board: 'g', no: 3, com: _quoting([1])),
          Post(board: 'g', no: 4, com: _quoting([2, 3])),
        ];
        final List<ThreadRow> rows = buildNestedRows([
          posts[1],
          posts[3],
        ], children: buildReplyChildrenIndex(posts));

        expect(_numbers(rows), [2, 4]);
      });

      group('with replies below it', () {
        // 4 quotes 2 and 3, and 5 and 6 answer it.
        final List<Post> branching = [
          Post(board: 'g', no: 1),
          Post(board: 'g', no: 2, com: _quoting([1])),
          Post(board: 'g', no: 3, com: _quoting([1])),
          Post(board: 'g', no: 4, com: _quoting([2, 3])),
          Post(board: 'g', no: 5, com: _quoting([4])),
          Post(board: 'g', no: 6, com: _quoting([4])),
        ];

        test('is shown in full under the first, a preview under the rest', () {
          final List<ThreadRow> rows = _nested(branching);

          expect(_numbers(rows), [1, 2, 4, 5, 6, 3, 4]);
          expect(at(rows, '2/4').isPreview, isFalse);
          expect(at(rows, '3/4').isPreview, isTrue);
        });

        test('its preview still counts its replies', () {
          expect(at(_nested(branching), '3/4').replyCount, 2);
        });

        test('moves to where it was chosen', () {
          final List<ThreadRow> rows = _nested(
            branching,
            primaryParents: {4: 3},
          );

          expect(_numbers(rows), [1, 2, 4, 3, 4, 5, 6]);
          expect(at(rows, '2/4').isPreview, isTrue);
          expect(at(rows, '3/4').isPreview, isFalse);
        });

        test('stays where it is while folded there', () {
          final List<ThreadRow> rows = _nested(branching, collapsed: {'2/4'});

          expect(_numbers(rows), [1, 2, 4, 3, 4]);
          expect(at(rows, '2/4').collapsed, isTrue);
          expect(at(rows, '3/4').isPreview, isTrue);
        });

        test("a preview doesn't fold", () {
          final List<ThreadRow> rows = _nested(branching, collapsed: {'3/4'});

          expect(at(rows, '3/4').collapsed, isFalse);
          expect(at(rows, '3/4').isPreview, isTrue);
        });
      });

      test('with an image is a preview under the rest', () {
        final List<Post> posts = [
          Post(board: 'g', no: 1),
          Post(board: 'g', no: 2, com: _quoting([1])),
          Post(board: 'g', no: 3, com: _quoting([1])),
          Post(board: 'g', no: 4, com: _quoting([2, 3]), tim: 1, ext: '.jpg'),
        ];
        final List<ThreadRow> rows = _nested(posts);

        expect(at(rows, '2/4').isPreview, isFalse);
        expect(at(rows, '3/4').isPreview, isTrue);
      });

      test('with a lot of text is a preview under the rest', () {
        final List<Post> posts = [
          Post(board: 'g', no: 1),
          Post(board: 'g', no: 2, com: _quoting([1])),
          Post(board: 'g', no: 3, com: _quoting([1])),
          Post(
            board: 'g',
            no: 4,
            com: '${_quoting([2, 3])}${'A long line. ' * 80}',
          ),
        ];
        final List<ThreadRow> rows = _nested(posts);

        expect(at(rows, '3/4').isPreview, isTrue);
      });

      test("can't multiply out of hand, and reaches every post", () {
        // Pairs of posts that each quote both of the pair before: repeating
        // what's below them would double the rows with every pair.
        final List<Post> layers = [
          Post(board: 'g', no: 1),
          Post(board: 'g', no: 2, com: _quoting([1])),
          Post(board: 'g', no: 3, com: _quoting([1])),
          for (int pair = 2; pair < 150; pair++) ...[
            Post(
              board: 'g',
              no: pair * 2,
              com: _quoting([pair * 2 - 2, pair * 2 - 1]),
            ),
            Post(
              board: 'g',
              no: pair * 2 + 1,
              com: _quoting([pair * 2 - 2, pair * 2 - 1]),
            ),
          ],
        ];

        final List<ThreadRow> rows = _nested(layers);

        expect(rows.length, lessThan(layers.length * 3));
        expect(
          rows.map((r) => r.post.no).toSet(),
          layers.map((p) => p.no).toSet(),
        );
      });
    });

    test('has nothing to show for an empty thread', () {
      expect(_nested(const <Post>[]), isEmpty);
    });
  });

  group('unread replies below the thread', () {
    // 1 to 4 were read; 5 to 9 are new and unread.
    final List<Post> thread = [
      Post(board: 'g', no: 1),
      Post(board: 'g', no: 2, com: _quoting([1])),
      Post(board: 'g', no: 3, com: _quoting([2])),
      Post(board: 'g', no: 4, com: _quoting([1])),
      Post(board: 'g', no: 5, com: _quoting([2])),
      // A new reply quoting an old post and a new one.
      Post(board: 'g', no: 6, com: _quoting([3, 5])),
      // One quoting the opening post and an old one, which is below it:
      // it answers the old one.
      Post(board: 'g', no: 7, com: _quoting([1, 3])),
      // Two to the same old post, one after the other.
      Post(board: 'g', no: 8, com: _quoting([4])),
      Post(board: 'g', no: 9, com: _quoting([4])),
    ];
    const Map<int, int> unread = {5: 1, 6: 1, 7: 1, 8: 1, 9: 1};

    test('are in full only below, as previews in the thread', () {
      final List<ThreadRow> rows = _nested(thread, parts: unread);
      expect(rows.map((r) => r.path), [
        '1',
        '2',
        '2/3',
        '2/3/6',
        '2/3/7',
        '2/5',
        '4',
        '4/8',
        '4/9',
        'context:5',
        'new:2/5',
        'new:2/5/6',
        'context:7',
        'new:3/7',
        'context:8',
        'new:4/8',
        'new:4/9',
      ]);
      for (final ThreadRow row in rows.take(9)) {
        expect(row.isPreview, row.post.no > 4, reason: row.path);
        expect(row.part, 0, reason: row.path);
      }
      for (final ThreadRow row in rows.skip(9)) {
        expect(row.isPreview, row.isContext, reason: row.path);
        expect(row.part, 1, reason: row.path);
      }
    });

    test('replies to the same post one after another share its preview', () {
      final List<ThreadRow> rows = _nested(thread, parts: unread);
      final ThreadRow context = rows.singleWhere(
        (r) => r.isContext && r.post.no == 4,
      );
      expect(context.contextOf, 8);
      expect(_row(rows.skip(9).toList(), 9).ancestors, [4]);
    });

    test('a hidden post stays hidden above a reply to it', () {
      final List<ThreadRow> rows = _nested(thread, parts: unread, hidden: {4});
      final ThreadRow context = rows.singleWhere((r) => r.path == 'context:8');
      expect(context.hidden, isTrue);
      expect(context.isPreview, isFalse);
    });

    test('a read post newer than an unread one stays in the thread', () {
      // 10 answers the opening post and was read; 5 to 9 weren't.
      final List<ThreadRow> rows = _nested([
        ...thread,
        Post(board: 'g', no: 10, com: _quoting([1])),
      ], parts: unread);
      expect(rows.indexWhere((r) => r.path == '10'), 9);
    });

    test('with nothing unread, it is all the thread', () {
      final List<ThreadRow> rows = _nested(thread);
      expect(rows.where((r) => r.isPreview || r.isContext), isEmpty);
      expect(rows.where((r) => r.part > 0), isEmpty);
    });
  });

  group('replies arriving while it is open', () {
    // All read: 2 and 4 answer the opening post, 3 answers 2.
    final List<Post> read = [
      Post(board: 'g', no: 1),
      Post(board: 'g', no: 2, com: _quoting([1])),
      Post(board: 'g', no: 3, com: _quoting([2])),
      Post(board: 'g', no: 4, com: _quoting([1])),
    ];
    final Set<int> tree = {1, 2, 3, 4};

    // The rows once [arriving] came, one lot after another, each placed as
    // the list was when it came, with [shown] the parts seen meanwhile.
    List<ThreadRow> arrive(
      List<List<Post>> lots, {
      Set<int> shown = const {0},
      Map<int, int> parts = const {},
    }) {
      List<Post> posts = read;
      Map<int, int> placed = parts;
      List<ThreadRow> rows = _nested(posts, treePosts: tree, parts: placed);
      for (final List<Post> lot in lots) {
        posts = [...posts, ...lot];
        placed = {
          ...placed,
          ...partsOfArrivals(
            [for (final Post p in lot) p.no],
            parts: placed,
            children: buildReplyChildrenIndex(posts),
            opId: 1,
            lastRow: rows.last,
            shownParts: shown,
          ),
        };
        rows = _nested(posts, treePosts: tree, parts: placed);
      }
      return rows;
    }

    test('a conversation at the end stays one branch', () {
      final List<ThreadRow> rows = arrive([
        [
          Post(board: 'g', no: 5, com: _quoting([4])),
        ],
        [
          Post(board: 'g', no: 6, com: _quoting([5])),
        ],
        [
          Post(board: 'g', no: 7, com: _quoting([6])),
        ],
      ]);
      expect(rows.map((r) => r.path).skip(4), ['4/5', '4/5/6', '4/5/6/7']);
      expect(rows.where((r) => r.isPreview || r.isContext), isEmpty);
    });

    test('nothing listed before moves', () {
      final List<ThreadRow> before = _nested(read, treePosts: tree);
      final List<ThreadRow> rows = arrive([
        [
          Post(board: 'g', no: 5, com: _quoting([3])),
          Post(board: 'g', no: 6, com: _quoting([4])),
          Post(board: 'g', no: 7, com: _quoting([1])),
        ],
      ]);
      expect(
        rows.take(before.length).map((r) => r.path),
        before.map((r) => r.path),
      );
      // 5 answers a post further up: below, with it as a preview above.
      expect(rows.map((r) => r.path).skip(before.length), [
        '4/6',
        'context:5',
        'new:3/5',
        '7',
      ]);
    });

    test('join a part not on screen yet, then start one below it', () {
      final List<Post> first = [
        Post(board: 'g', no: 5, com: _quoting([3])),
      ];
      final List<Post> second = [
        Post(board: 'g', no: 6, com: _quoting([2])),
      ];
      // 5 hasn't been on screen when 6 comes: the same part.
      final List<ThreadRow> unseen = arrive([first, second]);
      expect(unseen.where((r) => r.isContext).map((r) => r.contextOf), [5, 6]);
      expect(unseen.last.part, 1);
      // It has: one of its own.
      final List<ThreadRow> rows = arrive([first, second], shown: {0, 1});
      expect(rows.where((r) => r.isContext).map((r) => r.contextOf), [5, 6]);
      expect(rows.last.part, 2);
    });

    test('a reply to the last row goes below it if it is not listed there', () {
      Map<int, int> placed(List<Post> posts, List<ThreadRow> rows) =>
          partsOfArrivals(
            [5],
            parts: const {},
            children: buildReplyChildrenIndex(posts),
            opId: 1,
            lastRow: rows.last,
            shownParts: const {0},
          );
      final Post reply = Post(board: 'g', no: 5, com: _quoting([4]));
      final List<Post> withReply = [...read, reply];

      // Folded, or hidden: its replies wouldn't show.
      final List<ThreadRow> folded = _nested(
        read,
        treePosts: tree,
        collapsed: {'4'},
      );
      expect(placed(withReply, folded), {5: 1});
      final List<ThreadRow> hidden = _nested(
        read,
        treePosts: tree,
        hidden: {4},
      );
      expect(placed(withReply, hidden), {5: 1});

      // A preview of a post in full further up: its replies are listed
      // there, above.
      final List<Post> quoted = [
        Post(board: 'g', no: 1),
        Post(board: 'g', no: 2, com: _quoting([1])),
        Post(board: 'g', no: 3, com: _quoting([1])),
        Post(board: 'g', no: 4, com: _quoting([2, 3]), tim: 1, ext: '.jpg'),
      ];
      final List<ThreadRow> before = _nested(quoted, treePosts: tree);
      expect(before.last.path, '3/4');
      expect(before.last.isPreview, isTrue);
      final List<Post> after = [...quoted, reply];
      final List<ThreadRow> rows = _nested(
        after,
        treePosts: tree,
        parts: placed(after, before),
      );
      expect(
        rows.take(before.length).map((r) => r.path),
        before.map((r) => r.path),
      );
      expect(rows.map((r) => r.path).skip(before.length), [
        'context:5',
        'new:4/5',
      ]);
    });

    test('a reply to the post above the last shares its preview', () {
      final List<ThreadRow> rows = arrive(
        [
          [
            Post(board: 'g', no: 5, com: _quoting([3])),
          ],
          [
            Post(board: 'g', no: 6, com: _quoting([3])),
          ],
        ],
        shown: {0, 1},
      );
      expect(rows.where((r) => r.isContext).map((r) => r.contextOf), [5]);
      expect(rows.last.path, 'new:3/6');
    });
  });

  group('postsOnlyBelow', () {
    final List<Post> thread = [
      Post(board: 'g', no: 1),
      Post(board: 'g', no: 2, com: _quoting([1])),
      Post(board: 'g', no: 3, com: _quoting([2])),
      Post(board: 'g', no: 4, com: _quoting([3])),
      Post(board: 'g', no: 5, com: _quoting([3, 1])),
      Post(board: 'g', no: 6, com: _quoting([3, 2])),
      // Answers the opening post too.
      Post(board: 'g', no: 7, com: _quoting([1])),
      Post(board: 'g', no: 8, com: _quoting([7, 3])),
    ];

    test('are those every way to which goes through a hidden post', () {
      expect(
        postsOnlyBelow({2}, thread, children: buildReplyChildrenIndex(thread)),
        {3, 4, 5, 6},
      );
      expect(
        postsOnlyBelow({3}, thread, children: buildReplyChildrenIndex(thread)),
        // 8 can be read under 7.
        {4, 5, 6},
      );
    });
  });

  group('buildFlatRows', () {
    final Map<int, int> counts = ThreadPosts(
      board: 'g',
      number: 1,
      posts: posts,
    ).replyCounts;

    test('lists every post once, in the order it was posted', () {
      final List<ThreadRow> rows = buildFlatRows(posts, replyCounts: counts);

      expect(_numbers(rows), [1, 2, 3, 4, 5, 6, 7]);
      expect(rows.every((r) => r.ancestors.isEmpty), isTrue);
      expect(rows.map((r) => r.path).toSet(), hasLength(posts.length));
    });

    test('counts the replies below each post', () {
      final List<ThreadRow> rows = buildFlatRows(posts, replyCounts: counts);

      expect(_row(rows, 2).replyCount, 3);
      expect(_row(rows, 7).replyCount, 0);
    });

    test('folds a post on its own, but not the first one', () {
      final List<ThreadRow> rows = buildFlatRows(
        posts,
        replyCounts: counts,
        collapsed: {'1', '3'},
      );

      expect(_numbers(rows), [1, 2, 3, 4, 5, 6, 7]);
      expect(_row(rows, 1).collapsed, isFalse);
      expect(_row(rows, 3).collapsed, isTrue);
    });

    test('keeps a part of a thread where it is in the thread', () {
      final List<ThreadRow> rows = buildFlatRows(
        [posts[1], posts[6]],
        replyCounts: counts,
        positions: {for (int i = 0; i < posts.length; i++) posts[i].no: i},
      );

      expect(_row(rows, 7).postIndex, 6);
    });
  });

  group('ThreadBranch', () {
    test('moves each level less than the one before', () {
      expect(ThreadBranch.indentFor(0), 0);
      double last = 0;
      double lastStep = double.infinity;
      for (int depth = 1; depth <= 30; depth++) {
        final double indent = ThreadBranch.indentFor(depth);
        final double step = indent - last;
        expect(step, greaterThan(0));
        expect(step, lessThanOrEqualTo(lastStep));
        last = indent;
        lastStep = step;
      }
      // Still most of a phone's width left, thirty replies deep.
      expect(ThreadBranch.indentFor(30), lessThan(120));
    });

    test('gives neighbouring levels different colours, in every theme', () {
      for (final ThemeColor theme in ThemeColor.values) {
        for (int depth = 1; depth < 40; depth++) {
          expect(
            ThreadBranch.colorFor(depth, theme),
            isNot(ThreadBranch.colorFor(depth + 1, theme)),
            reason: theme.name,
          );
        }
      }
    });
  });
}
