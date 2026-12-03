import 'package:flutter_chan/chan/post.dart';
import 'package:flutter_chan/history/thread_memory.dart';
import 'package:flutter_chan/thread/resume_place.dart';
import 'package:flutter_chan/thread/thread_posts.dart';
import 'package:flutter_chan/thread/thread_rows.dart';
import 'package:flutter_test/flutter_test.dart';

String _quoting(int id) =>
    '<a href="#p$id" class="quotelink">&gt;&gt;$id</a><br>';

/// [unread] are the new posts not read yet, listed below the thread.
List<ThreadRow> _rows(List<Post> posts, {Set<int> unread = const {}}) =>
    buildNestedRows(
      posts,
      children: buildReplyChildrenIndex(posts),
      parts: <int, int>{for (final int post in unread) post: 1},
    );

({int row, double alignment})? _resume(
  List<ThreadRow> rows, {
  int? post,
  String? path,
  double? alignment,
  Set<int> unseen = const {},
  int? movedFrom,
}) => resumePlace(
  ThreadMemory(
    topPost: post,
    topPath: path,
    topAlignment: alignment,
    unseen: unseen,
  ),
  rows,
  belowHeader: 0.1,
  movedFrom: movedFrom,
);

void main() {
  // 1 is the opening post; 2 and 3 answer it; 4 answers 2 and came later.
  final List<Post> posts = <Post>[
    Post(board: 'g', no: 1),
    Post(board: 'g', no: 2, com: _quoting(1)),
    Post(board: 'g', no: 3, com: _quoting(1)),
    Post(board: 'g', no: 4, com: _quoting(2)),
  ];
  final List<Post> more = <Post>[
    ...posts,
    Post(board: 'g', no: 5, com: _quoting(3)),
  ];

  test('opens at the row left, where it is still listed', () {
    final List<ThreadRow> rows = _rows(posts);
    final ({int row, double alignment})? place = _resume(
      rows,
      post: 3,
      path: '3',
      alignment: 0.3,
    );
    expect(rows[place!.row].path, '3');
    expect(place.alignment, 0.3);
  });

  test('a reply left unread at the bottom is found there again', () {
    // 4 came while away, and wasn't read all the way.
    final List<ThreadRow> rows = _rows(posts, unread: {4});
    expect(rows.last.path, 'new:2/4');

    final ({int row, double alignment})? place = _resume(
      rows,
      post: 4,
      path: 'new:2/4',
      alignment: -0.2,
    );
    expect(rows[place!.row].path, 'new:2/4');
    expect(place.alignment, -0.2);
  });

  test('once what was at the bottom is read, opens at what is new', () {
    // 4 was read, and 5 came since: 4 moved into the thread as it opened.
    final List<ThreadRow> rows = _rows(more, unread: {5});
    expect(rows.where((r) => r.path == 'new:2/4'), isEmpty);
    final ({int row, double alignment})? place = _resume(
      rows,
      post: 4,
      path: 'new:2/4',
      alignment: 0,
      movedFrom: 3,
    );
    // At 5, with the post it answers above it.
    expect(rows[place!.row].isContext, isTrue);
    expect(rows[place.row + 1].post.no, 5);
    expect(place.alignment, 0.1);
  });

  test('opens at the end when none of what is new shows', () {
    final List<ThreadRow> rows = _rows(posts);
    final ({int row, double alignment})? place = _resume(
      rows,
      post: 4,
      path: 'new:2/4',
      alignment: 0,
      movedFrom: 3,
    );
    expect(place?.row, rows.length - 1);
  });

  test('what was below moved into the thread, but the reader was in the '
      'thread: opens where it was', () {
    final List<ThreadRow> rows = _rows(more, unread: {5});
    final ({int row, double alignment})? place = _resume(
      rows,
      post: 3,
      path: '3',
      alignment: 0.3,
      movedFrom: 3,
    );
    expect(rows[place!.row].path, '3');
    expect(place.alignment, 0.3);
  });

  test('left above a reply at the bottom, opens there the same', () {
    final List<ThreadRow> rows = _rows(more, unread: {4, 5});
    final ({int row, double alignment})? place = _resume(
      rows,
      post: 5,
      path: 'context:5',
      alignment: 0.2,
    );
    expect(rows[place!.row].contextOf, 5);
  });

  test('a post that is gone opens at the nearest one, not the top', () {
    final List<ThreadRow> rows = _rows(<Post>[posts[0], posts[1], posts[3]]);
    final ({int row, double alignment})? place = _resume(
      rows,
      post: 3,
      path: '3',
      alignment: 0.5,
    );
    expect(rows[place!.row].post.no, 2);
  });

  test('one gone from the bottom opens at the post before it', () {
    // 5 was deleted since; 4 and 6 are still below the thread.
    final List<Post> withSix = <Post>[
      ...posts,
      Post(board: 'g', no: 6, com: _quoting(3)),
    ];
    final List<ThreadRow> rows = _rows(withSix, unread: {4, 6});
    final ({int row, double alignment})? place = _resume(
      rows,
      post: 5,
      path: 'new:3/5',
      alignment: 0,
    );
    expect(rows[place!.row].post.no, 4);
    expect(rows[place.row].isPreview, isFalse);
  });

  test('nothing remembered opens at the top', () {
    expect(resumePlace(null, _rows(posts), belowHeader: 0.1), isNull);
  });

  test('with the thread read, still opens where it was, with what is new '
      'below', () {
    final List<ThreadRow> rows = _rows(more, unread: {5});
    final ({int row, double alignment})? place = _resume(
      rows,
      post: 3,
      path: '3',
      alignment: 0.3,
      unseen: {5},
    );
    expect(rows[place!.row].path, '3');
    expect(place.alignment, 0.3);
  });

  test('left partway through the thread, opens there', () {
    final List<ThreadRow> rows = _rows(more, unread: {5});
    final ({int row, double alignment})? place = _resume(
      rows,
      post: 3,
      path: '3',
      alignment: 0.3,
      // Not read yet, above what's new.
      unseen: {4, 5},
    );
    expect(rows[place!.row].path, '3');
  });
}
