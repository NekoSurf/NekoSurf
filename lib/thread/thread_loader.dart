import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:flutter_chan/chan/api.dart';
import 'package:flutter_chan/chan/archives.dart';
import 'package:flutter_chan/chan/load_errors.dart';
import 'package:flutter_chan/chan/post.dart';
import 'package:flutter_chan/history/thread_store.dart';
import 'package:flutter_chan/offline/offline_threads.dart';

/// Hears of each lot of posts to show: [fresh] if they came from 4chan or an
/// archive just now, rather than from what was saved for offline.
typedef ThreadPostsListener =
    void Function(List<Post> posts, {required bool fresh});

/// How 4chan answered a check for what's changed.
typedef ThreadUpdate = ({int status, List<Post>? posts, String? lastModified});

/// The thread as 4chan has it now, [fresh], with the posts [shown] before
/// that 4chan has since deleted, marked so, oldest first. Unless [fresh] is
/// known to be [newer] than [shown], only those older than the newest it
/// has: an answer that's behind can't have the newest.
List<Post> mergeFreshPosts(
  List<Post> shown,
  List<Post> fresh, {
  bool newer = false,
}) {
  if (shown.isEmpty || fresh.isEmpty) {
    return fresh;
  }
  final Set<int> there = <int>{for (final Post post in fresh) post.no};
  final int newest = fresh.map((Post post) => post.no).reduce(max);
  final List<Post> gone = <Post>[
    for (final Post post in shown)
      if (!there.contains(post.no) && (newer || post.no < newest))
        post.markedDeleted,
  ];
  if (gone.isEmpty) {
    return fresh;
  }
  return <Post>[...fresh, ...gone]
    ..sort((Post a, Post b) => a.no.compareTo(b.no));
}

/// Loads a thread as 4chan has it, and keeps it up to date while it's open:
/// whatever changes, every so often while it's on screen. A thread saved for
/// offline keeps what loads ([ThreadStore]) and the files of new posts, and
/// shows what was saved when 4chan can't be reached or has deleted it.
///
/// What's read in a thread is only ever told from [onPosts]'s fresh posts:
/// what was saved can be older than what was read, here or on another
/// device.
class ThreadLoader extends ChangeNotifier {
  ThreadLoader({
    required this.board,
    required this.thread,
    required this.onPosts,
    @visibleForTesting
    Future<ThreadUpdate> Function(String lastModified)? fetch,
    @visibleForTesting bool Function()? inForeground,
  }) : _fetch = fetch,
       _inForeground = inForeground {
    _lifecycle = AppLifecycleListener(onResume: _cameBack);
  }

  final String board;
  final int thread;
  final ThreadPostsListener onPosts;
  final Future<ThreadUpdate> Function(String lastModified)? _fetch;
  final bool Function()? _inForeground;

  // 4chan's API rules ask for at least 10s between requests for a thread;
  // idle threads back off to a minute.
  static const Duration minInterval = Duration(seconds: 15);
  static const Duration maxInterval = Duration(seconds: 60);

  /// The posts on show, oldest first; empty till something's loaded.
  List<Post> get posts => _posts;
  List<Post> _posts = const <Post>[];

  /// When what's on show was saved, while it's shown in place of the thread
  /// as 4chan has it, which couldn't be loaded.
  DateTime? get copySavedAt => _copySavedAt;
  DateTime? _copySavedAt;

  /// The archive what's on show was saved from, if it was (its name).
  String? get copySource => _copySource;
  String? _copySource;

  /// The archive the deleted thread on show came from.
  ThreadArchive? get archive => _archive;
  ThreadArchive? _archive;

  /// Where the posts on show came from, to keep with what's saved of them.
  String? get source => _archive?.name ?? _copySource;

  /// When 4chan last changed the posts on show, as its Last-Modified header
  /// gave it; null if they came from an archive, or it isn't known.
  String? get lastModified => _archive == null ? _lastModified : null;

  /// 4chan no longer has it.
  bool get isGone => _isGone;
  bool _isGone = false;

  /// Whether the thread can still change: not archived, closed or gone.
  bool get isLive => !_stopped;

  Timer? _timer;
  Duration _interval = minInterval;
  String? _lastModified;
  bool _stopped = false;
  bool _refreshing = false;
  bool _disposed = false;

  /// Whether it's on screen: covered by another page, it's not checked.
  bool get visible => _visible;
  bool _visible = true;
  set visible(bool value) {
    if (value == _visible) {
      return;
    }
    _visible = value;
    if (value) {
      _cameBack();
    }
  }

  late final AppLifecycleListener _lifecycle;

  /// A check came due while it was covered, or the app was away.
  bool _missed = false;

  /// Shows the thread as 4chan has it, once it's loaded. A thread saved for
  /// offline keeps the posts 4chan has deleted since, and shows what was
  /// saved if 4chan can't be reached or has deleted it, till 4chan answers.
  /// Fails if it can't show anything: [ThreadNotFound] if 4chan deleted it.
  Future<List<Post>> open() async {
    _timer?.cancel();
    _archive = null;
    _isGone = false;
    _stopped = false;
    _lastModified = null;
    _copySavedAt = null;
    _copySource = null;
    _keptBefore = false;
    // Read meanwhile, rather than after. Till it's known which threads are
    // saved, as at launch, a thread with its text kept may be one.
    final Future<ThreadCopy?> saved = _mayBeSaved
        ? ThreadStore.instance.read(board, thread)
        : Future<ThreadCopy?>.value();
    ThreadUpdate? answer;
    Object? failure;
    StackTrace? failedAt;
    try {
      answer = await _ask();
    } catch (error, stack) {
      failure = error;
      failedAt = stack;
    }
    final ThreadCopy? copy = await saved;
    if (_disposed) {
      return const <Post>[];
    }
    _keptBefore = copy != null && copy.posts.isNotEmpty;
    final List<Post>? posts = answer?.posts;
    if (answer != null &&
        answer.status == 200 &&
        posts != null &&
        posts.isNotEmpty) {
      _lastModified = answer.lastModified;
      _stopped = !_isLiveIn(posts);
      _applyFresh(copy == null ? posts : mergeFreshPosts(copy.posts, posts));
      _schedule();
      return _posts;
    }

    final bool gone = answer?.status == 404;
    if (copy == null || copy.posts.isEmpty) {
      if (gone) {
        throw const ThreadNotFound();
      }
      if (failure != null) {
        Error.throwWithStackTrace(failure, failedAt ?? StackTrace.current);
      }
      throw ApiException(answer?.status ?? 0, 'thread');
    }
    // What was saved, till 4chan answers: offline, it's asked again like a
    // live thread is, what's changed since it was saved.
    _copySavedAt = copy.savedAt;
    _copySource = copy.source;
    _lastModified = copy.lastModified;
    _isGone = gone;
    _stopped = gone || !_isLiveIn(copy.posts);
    _backOff();
    _show(copy.posts, fresh: false);
    _schedule();
    return copy.posts;
  }

  /// Whether the thread is saved for offline, or may be, as it isn't known
  /// yet which are.
  bool get _mayBeSaved =>
      OfflineThreads.instance.isSaved(board, thread) ||
      !OfflineThreads.instance.isLoaded;

  /// It had its text kept as it opened: while it isn't known yet which
  /// threads are saved for offline, it's kept up to date, as it may be one.
  bool _keptBefore = false;

  /// Only a thread saved for offline keeps its text.
  bool get _keepsText =>
      OfflineThreads.instance.isSaved(board, thread) ||
      (_keptBefore && !OfflineThreads.instance.isLoaded);

  Future<ThreadUpdate> _ask() {
    final Future<ThreadUpdate> Function(String lastModified)? fetch = _fetch;
    final String? since = _lastModified;
    if (fetch != null) {
      return fetch(since ?? '');
    }
    return fetchThreadUpdate(board, thread, lastModified: since);
  }

  /// Asks 4chan what's changed. Returns how many posts arrived; null if it
  /// couldn't tell. Asked again while it's asking, it waits for that answer,
  /// so an older one can't come last.
  Future<int?> update() =>
      _updating ??= _update().whenComplete(() => _updating = null);
  Future<int?>? _updating;

  Future<int?> _update() async {
    if (_isGone || _archive != null) {
      return 0;
    }
    // What's on show is the thread as 4chan had it then.
    final String? since = _lastModified;
    try {
      final ThreadUpdate answer = await _ask();
      if (_disposed) {
        return null;
      }

      if (answer.status == 404) {
        _isGone = true;
        _stopped = true;
        notifyListeners();
        return 0;
      }

      final List<Post>? posts = answer.posts;
      if (posts == null || posts.isEmpty) {
        _backOff();
        if (answer.status != 304) {
          return null;
        }
        // What was saved, on show, is the thread as it is now.
        _lastModified = answer.lastModified ?? since;
        if (_copySavedAt != null) {
          _copySavedAt = null;
          _copySource = null;
          _show(_posts, fresh: true);
          _saveNewFiles(_posts, _posts);
        }
        return 0;
      }
      // From before what's on show: a server that hadn't caught up yet.
      if (_isBefore(answer.lastModified, since)) {
        _backOff();
        return 0;
      }
      _lastModified = answer.lastModified;
      final Set<int> shown = <int>{for (final Post post in _posts) post.no};
      final int added = posts.where((Post p) => !shown.contains(p.no)).length;
      if (added == 0) {
        _backOff();
      } else {
        _interval = minInterval;
      }
      _stopped = !_isLiveIn(posts);
      // Whatever changed, even with nothing new: a post's text, a file
      // deleted, or the thread archived or closed. Posts deleted since stay,
      // the newest too if 4chan said it's changed since what's on show.
      _applyFresh(
        mergeFreshPosts(
          _posts,
          posts,
          newer: _isBefore(since, answer.lastModified),
        ),
      );
      return added;
    } catch (_) {
      _backOff();
      return null;
    }
  }

  /// Whether [lastModified] is before [than], both as 4chan's headers give
  /// them; false if either isn't known.
  static bool _isBefore(String? lastModified, String? than) {
    if (lastModified == null || than == null) {
      return false;
    }
    try {
      return HttpDate.parse(lastModified).isBefore(HttpDate.parse(than));
    } on FormatException {
      return false;
    } on HttpException {
      return false;
    }
  }

  /// Checks now, rather than at the next check; null if it couldn't tell.
  /// Returns how many posts arrived.
  Future<int?> refresh() async {
    if (_refreshing || _posts.isEmpty) {
      return 0;
    }
    _refreshing = true;
    _timer?.cancel();
    final int? added = await update();
    _refreshing = false;
    _schedule();
    return added;
  }

  /// Shows the deleted thread as [archive] has it, with what's on show.
  void showArchived(List<Post> archived, ThreadArchive archive) {
    _timer?.cancel();
    _stopped = true;
    _isGone = true;
    _archive = archive;
    _applyFresh(mergeArchivedPosts(_posts, archived));
  }

  void _applyFresh(List<Post> posts) {
    final List<Post> before = _posts;
    _copySavedAt = null;
    _copySource = null;
    _show(posts, fresh: true);
    if (_keepsText) {
      unawaited(
        ThreadStore.instance.keep(
          board,
          thread,
          posts,
          source: _archive?.name,
          lastModified: _archive == null ? _lastModified : null,
        ),
      );
    }
    _saveNewFiles(before, posts);
  }

  /// A thread saved for offline saves the files it hasn't yet, of posts
  /// that came since or that failed before, in the background: its text is
  /// kept already.
  void _saveNewFiles(List<Post> before, List<Post> posts) {
    final OfflineThreads offline = OfflineThreads.instance;
    if (before.isEmpty ||
        !offline.isSaved(board, thread) ||
        !offline.lacksFilesOf(posts)) {
      return;
    }
    unawaited(
      offline.save(
        posts,
        source: _archive?.name,
        lastModified: _archive == null ? _lastModified : null,
        inBackground: true,
      ),
    );
  }

  void _show(List<Post> posts, {required bool fresh}) {
    _posts = posts;
    onPosts(posts, fresh: fresh);
    notifyListeners();
  }

  /// Archived and closed threads can't get new posts.
  static bool _isLiveIn(List<Post> posts) =>
      posts.isNotEmpty &&
      (posts.first.archived ?? 0) != 1 &&
      (posts.first.closed ?? 0) != 1;

  void _backOff() {
    _interval = Duration(
      seconds: min(_interval.inSeconds * 2, maxInterval.inSeconds),
    );
  }

  /// How long till the next check.
  @visibleForTesting
  Duration get interval => _interval;

  void _schedule() {
    _timer?.cancel();
    if (_stopped || _disposed) {
      return;
    }
    _timer = Timer(_interval, _poll);
  }

  bool get _foreground =>
      _inForeground?.call() ??
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  Future<void> _poll() async {
    if (_disposed || _stopped) {
      return;
    }
    if (visible && _foreground) {
      _missed = false;
      await update();
    } else {
      _missed = true;
    }
    _schedule();
  }

  /// On screen again, or back in the app: a check it missed meanwhile is
  /// made now, rather than at the next.
  void _cameBack() {
    if (!_missed || _disposed || _stopped || !visible || !_foreground) {
      return;
    }
    _timer?.cancel();
    unawaited(_poll());
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _lifecycle.dispose();
    super.dispose();
  }
}
