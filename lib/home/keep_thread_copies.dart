import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_chan/bookmarks/bookmarks_model.dart';
import 'package:flutter_chan/history/history_model.dart';
import 'package:flutter_chan/history/thread_store.dart';
import 'package:flutter_chan/history/watched_posts_model.dart';
import 'package:flutter_chan/offline/offline_threads.dart';
import 'package:provider/provider.dart';

/// How long a thread's copy is kept after it was last opened, unless it's
/// bookmarked or saved for offline.
const Duration threadCopiesKeptFor = Duration(days: 7);

/// Keeps the copies in [store] to the threads opened within [keptFor], and
/// those bookmarked or saved for offline, now, whenever those change, and
/// whenever the app is back. Clearing History deletes the copies of the
/// threads that are neither, at once. What's known of the threads
/// bookmarked or saved, in [watched], is kept as long as they are too.
/// Returns what stops it.
VoidCallback keepThreadCopiesOf(
  BookmarksProvider bookmarks,
  HistoryProvider history, {
  WatchedPostsProvider? watched,
  ThreadStore? store,
  OfflineThreads? offline,
  Duration keptFor = threadCopiesKeptFor,
}) {
  final ThreadStore kept = store ?? ThreadStore.instance;
  final OfflineThreads saved = offline ?? OfflineThreads.instance;
  Timer? soon;
  Set<String>? last;
  int cleared = history.timesCleared;
  bool clearing = false;

  // Watched posts go by thread number.
  void keepWatched(Set<String> keys) => watched?.keepThreads(<int>{
    for (final String key in keys)
      if (int.tryParse(key.substring(key.indexOf('/') + 1)) case final int no)
        no,
  });

  void tidy({bool aged = false}) {
    // Till it's known which threads are saved for offline, theirs might go.
    if (!saved.isLoaded) {
      return;
    }
    final Set<String> keys = <String>{
      for (final bookmark in bookmarks.bookmarks) bookmark.key,
      for (final thread in saved.threads) thread.key,
      // Saved threads are listed once their first files are in.
      ...saved.savingKeys,
    };
    if (clearing) {
      clearing = false;
      last = keys;
      keepWatched(keys);
      unawaited(kept.tidy(keys));
      return;
    }
    // Bookmarks are told of every status check; only a change in what's
    // kept, or time going by, is worth a look at the folder.
    if (!aged && last != null && setEquals(last, keys)) {
      return;
    }
    last = keys;
    keepWatched(keys);
    unawaited(kept.tidy(keys, openedWithin: keptFor));
  }

  void changed() {
    soon?.cancel();
    soon = Timer(const Duration(seconds: 1), tidy);
  }

  void historyChanged() {
    if (history.timesCleared == cleared) {
      return;
    }
    cleared = history.timesCleared;
    // Now, before the app may be suspended, or once it's known what's saved.
    clearing = true;
    soon?.cancel();
    tidy();
  }

  final AppLifecycleListener lifecycle = AppLifecycleListener(
    onResume: () {
      // Saved threads that couldn't be read at launch are tried again: till
      // they are, nothing's tidied.
      if (!saved.isLoaded) {
        unawaited(saved.load());
      }
      tidy(aged: true);
    },
  );
  bookmarks.addListener(changed);
  history.addListener(historyChanged);
  saved.addListener(changed);
  tidy(aged: true);
  return () {
    soon?.cancel();
    lifecycle.dispose();
    bookmarks.removeListener(changed);
    history.removeListener(historyChanged);
    saved.removeListener(changed);
  };
}

/// Keeps the copies of threads as [keepThreadCopiesOf] says, for as long as
/// [child] is there.
class KeepThreadCopies extends StatefulWidget {
  const KeepThreadCopies({super.key, required this.child});

  final Widget child;

  @override
  State<KeepThreadCopies> createState() => _KeepThreadCopiesState();
}

class _KeepThreadCopiesState extends State<KeepThreadCopies> {
  late final VoidCallback _stop;

  @override
  void initState() {
    super.initState();
    _stop = keepThreadCopiesOf(
      context.read<BookmarksProvider>(),
      context.read<HistoryProvider>(),
      watched: context.read<WatchedPostsProvider>(),
    );
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
