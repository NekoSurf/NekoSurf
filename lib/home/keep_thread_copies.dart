import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_chan/bookmarks/bookmarks_model.dart';
import 'package:flutter_chan/history/thread_store.dart';
import 'package:flutter_chan/history/watched_posts_model.dart';
import 'package:flutter_chan/offline/offline_threads.dart';
import 'package:flutter_chan/sync/cloud_sync.dart';
import 'package:provider/provider.dart';

/// Keeps the text in [store] to the threads saved for offline, and deletes
/// the rest, as the copies of threads opened before that versions before
/// kept: now, whenever what's saved changes, and whenever the app is back.
/// What's known of the threads bookmarked or saved, in [watched], is kept as
/// long as they are; the rest of it is forgotten only once what changed on
/// other devices is here ([CloudSync.isCaughtUp]), their bookmarks with
/// it. Returns what stops it.
VoidCallback keepThreadCopiesOf(
  BookmarksProvider bookmarks, {
  WatchedPostsProvider? watched,
  ThreadStore? store,
  OfflineThreads? offline,
  CloudSync? sync,
}) {
  final ThreadStore kept = store ?? ThreadStore.instance;
  final OfflineThreads saved = offline ?? OfflineThreads.instance;
  final CloudSync cloud = sync ?? CloudSync.instance;
  Timer? soon;
  Set<String>? lastSaved;
  Set<String>? lastWatched;

  void tidy({bool aged = false}) {
    // Till it's known which threads are saved for offline, theirs might go.
    if (!saved.isLoaded) {
      return;
    }
    final Set<String> savedKeys = <String>{
      for (final thread in saved.threads) thread.key,
      // Saved threads are listed once their first files are in.
      ...saved.savingKeys,
      // Nor are those this version can't read.
      ...saved.unreadableKeys,
    };
    final Set<String> watchedKeys = <String>{
      for (final bookmark in bookmarks.bookmarks) bookmark.key,
      ...savedKeys,
    };
    // Bookmarks are told of every status check; only a change in what's
    // kept, or time going by for what's known of threads, is worth a look.
    if (aged || lastWatched == null || !setEquals(lastWatched, watchedKeys)) {
      lastWatched = watchedKeys;
      // Watched posts go by thread number.
      watched?.keepThreads(<int>{
        for (final String key in watchedKeys)
          if (int.tryParse(key.substring(key.indexOf('/') + 1))
              case final int no)
            no,
      });
    }
    if (lastSaved == null || !setEquals(lastSaved, savedKeys)) {
      lastSaved = savedKeys;
      unawaited(kept.tidy(savedKeys));
    }
  }

  void changed() {
    soon?.cancel();
    soon = Timer(const Duration(seconds: 1), tidy);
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
  // Caught up: what other devices bookmarked or saved is here, so what's
  // known of their threads is kept.
  void caughtUp() {
    if (cloud.isCaughtUp) {
      soon?.cancel();
      tidy(aged: true);
    }
  }

  bookmarks.addListener(changed);
  saved.addListener(changed);
  cloud.caughtUpChanged.addListener(caughtUp);
  tidy();
  return () {
    soon?.cancel();
    lifecycle.dispose();
    bookmarks.removeListener(changed);
    saved.removeListener(changed);
    cloud.caughtUpChanged.removeListener(caughtUp);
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
