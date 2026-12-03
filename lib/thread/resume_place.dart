import 'package:flutter_chan/history/thread_memory.dart';
import 'package:flutter_chan/thread/thread_rows.dart';

/// Where to open a thread to carry on from where [memory] says the reader was:
/// a row, and how far down the screen it starts.
///
/// The list keeps its shape from one visit to the next, what's below the
/// thread too (see [ThreadMemory.bottomAfter]), so that's the row
/// remembered; a post that's moved, or is hidden now, opens at the one
/// nearest to it. Only when everything below the thread had been read, and
/// moved into it as it opened to make room for what's new (those after
/// [movedFrom]), does a reader who was down there open at the first of
/// what's new, with the post it answers if that's shown above it, or at the
/// end if none of it shows.
///
/// Null when there's nothing to go back to: the thread starts at the top.
({int row, double alignment})? resumePlace(
  ThreadMemory? memory,
  List<ThreadRow> rows, {
  required double belowHeader,
  int? movedFrom,
}) {
  final String? path = memory?.topPath;
  final int? post = memory?.topPost;
  if (rows.isEmpty || path == null && post == null) {
    return null;
  }
  final double alignment = memory?.topAlignment ?? belowHeader;

  if (movedFrom != null && post != null && post > movedFrom) {
    final int firstNew = rows.indexWhere((ThreadRow row) => row.part > 0);
    // The list stops at its end, whatever's asked for.
    return firstNew < 0
        ? (row: rows.length - 1, alignment: 0)
        : (row: firstNew, alignment: belowHeader);
  }

  final int byPath = rows.indexWhere((ThreadRow row) => row.path == path);
  if (byPath >= 0) {
    return (row: byPath, alignment: alignment);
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
