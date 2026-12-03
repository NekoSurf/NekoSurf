import 'package:flutter_chan/history/thread_memory.dart';
import 'package:flutter_chan/thread/thread_rows.dart';

/// Where to open a thread to carry on from where [memory] says the reader was:
/// a row, and how far down the screen it starts.
///
/// Each time it opens, what's been read is in the thread, and only what's
/// new and unread is below it (see [buildNestedRows]). Left partway through
/// that, it opens there again. Once everything in the thread has been read,
/// it opens at the first of what's new, with the post it answers if that's
/// shown above it. Otherwise it's the remembered row, if it's still there;
/// if the reader was below the thread, among what was new then, the end, as
/// that's in the thread now; and a post that's moved, or is hidden now,
/// opens at the one nearest to it.
///
/// Null when there's nothing to go back to: the thread starts at the top.
({int row, double alignment})? resumePlace(
  ThreadMemory? memory,
  List<ThreadRow> rows, {
  required double belowHeader,
}) {
  final String? path = memory?.topPath;
  final int? post = memory?.topPost;
  if (rows.isEmpty || path == null && post == null) {
    return null;
  }
  final double alignment = memory?.topAlignment ?? belowHeader;

  final int firstNew = rows.indexWhere((ThreadRow row) => row.part > 0);
  final int byPath = rows.indexWhere((ThreadRow row) => row.path == path);
  // Partway through what's new: there again.
  if (byPath >= 0 && rows[byPath].part > 0) {
    return (row: byPath, alignment: alignment);
  }

  if (firstNew >= 0) {
    final Set<int> unseen = memory?.unseen ?? const <int>{};
    final bool threadRead = !rows.any(
      (ThreadRow row) =>
          row.part == 0 &&
          !row.isPreview &&
          !row.hidden &&
          unseen.contains(row.post.no),
    );
    if (threadRead) {
      return (row: firstNew, alignment: belowHeader);
    }
  }

  if (byPath >= 0) {
    return (row: byPath, alignment: alignment);
  }

  // What was below the thread has been read, and is in the thread now.
  if (path != null && isLatePath(path)) {
    if (firstNew >= 0) {
      return (row: firstNew, alignment: belowHeader);
    }
    // The list stops at its end, whatever's asked for.
    return (row: rows.length - 1, alignment: 0);
  }

  // Posts are numbered in the order they came.
  int? before;
  int? after;
  for (int index = 0; index < rows.length; index++) {
    final ThreadRow row = rows[index];
    if (row.isPreview) {
      continue;
    }
    final int no = row.post.no;
    if (no == post) {
      return (row: index, alignment: alignment);
    }
    if (post == null) {
      continue;
    }
    if (no < post) {
      if (before == null || no > rows[before].post.no) {
        before = index;
      }
    } else if (after == null || no < rows[after].post.no) {
      after = index;
    }
  }
  final int? near = before ?? after;
  return near == null ? null : (row: near, alignment: belowHeader);
}
