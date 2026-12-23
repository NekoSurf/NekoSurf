import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_chan/chan/post.dart';
import 'package:flutter_chan/saved/download_folder.dart';
import 'package:flutter_chan/saved/downloads.dart';
import 'package:flutter_chan/saved/give_media.dart';
import 'package:flutter_chan/saved/media_tasks.dart';
import 'package:flutter_chan/saved/saved_folders.dart';

/// How a [MediaBatch] went.
class BatchResult {
  const BatchResult({
    required this.done,
    required this.failed,
    required this.stopped,
  });

  /// The uploads that worked, by id.
  final Set<String> done;

  /// How many didn't.
  final int failed;

  /// Stopped before it got to them all.
  final bool stopped;
}

/// Saves or shares the files of many posts, a few at a time so 4chan doesn't
/// refuse them, and knows how far along it is, until it's done or stopped.
class MediaBatch extends ChangeNotifier {
  static const int _parallel = 2;

  /// How far along each file is.
  final MediaTasks tasks = MediaTasks();

  Set<String> _done = <String>{};
  int _total = 0;
  Completer<void>? _stop;
  bool _disposed = false;

  bool get isRunning => _stop != null;

  /// How many files there are, and how many of them are done, while it runs.
  int get total => _total;
  int get doneCount => _done.length;

  /// Whether the upload [id] is done, while it runs.
  bool isDone(String id) => _done.contains(id);

  /// Ends it at once. The files under way may still finish by themselves.
  void stop() {
    final Completer<void>? stop = _stop;
    if (stop != null && !stop.isCompleted) {
      stop.complete();
    }
  }

  /// Runs [each] for all of [posts], in order. One that fails doesn't keep the
  /// others from working, except for what would fail them all, like no access
  /// to Photos: that ends it, and is thrown.
  Future<BatchResult> run(
    List<Post> posts,
    Future<void> Function(Post post, SaveProgress onProgress) each,
  ) async {
    assert(!isRunning);
    final Completer<void> stop = _stop = Completer<void>();
    // This run's own, as a file under way when it's stopped may finish later.
    final Set<String> done = _done = <String>{};
    _total = posts.length;
    _changed();

    int next = 0;
    int failed = 0;
    (Object, StackTrace)? fatal;
    Future<void> worker() async {
      while (!stop.isCompleted && next < posts.length) {
        final Post post = posts[next++];
        try {
          await tasks.run(
            post.uploadId,
            (SaveProgress onProgress) => each(post, onProgress),
          );
          done.add(post.uploadId);
        } catch (e, stack) {
          if (e is PhotosDenied ||
              e is StorageDenied ||
              e is DownloadFolderGone) {
            fatal ??= (e, stack);
            if (!stop.isCompleted) {
              stop.complete();
            }
          } else {
            debugPrint('${post.uploadId} failed: $e');
            failed++;
          }
        }
        _changed();
      }
    }

    await Future.any(<Future<void>>[
      stop.future,
      Future.wait(<Future<void>>[for (int i = 0; i < _parallel; i++) worker()]),
    ]);
    _stop = null;
    _changed();
    if (fatal case (final Object e, final StackTrace stack)) {
      Error.throwWithStackTrace(e, stack);
    }
    return BatchResult(
      done: done.toSet(),
      failed: failed,
      stopped: done.length + failed < posts.length,
    );
  }

  void _changed() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  /// What's under way goes on, though nothing shows it any more.
  @override
  void dispose() {
    _disposed = true;
    tasks.dispose();
    super.dispose();
  }
}
