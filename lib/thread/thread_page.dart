import 'dart:async';
import 'dart:math';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_chan/bookmarks/bookmark.dart';
import 'package:flutter_chan/bookmarks/bookmark_button.dart';
import 'package:flutter_chan/chan/archives.dart';
import 'package:flutter_chan/chan/load_errors.dart';
import 'package:flutter_chan/chan/post.dart';
import 'package:flutter_chan/chan/urls.dart' as urls;
import 'package:flutter_chan/history/history_model.dart';
import 'package:flutter_chan/history/thread_memory.dart';
import 'package:flutter_chan/history/watched_posts_model.dart';
import 'package:flutter_chan/media/image_cache.dart';
import 'package:flutter_chan/media/video_server.dart';
import 'package:flutter_chan/offline/offline_threads.dart';
import 'package:flutter_chan/saved/give_media.dart';
import 'package:flutter_chan/settings/settings_model.dart';
import 'package:flutter_chan/thread/reply_sheet.dart';
import 'package:flutter_chan/thread/resume_place.dart';
import 'package:flutter_chan/thread/thread_digest.dart';
import 'package:flutter_chan/thread/thread_digest_sheet.dart';
import 'package:flutter_chan/thread/thread_gallery_page.dart';
import 'package:flutter_chan/thread/thread_loader.dart';
import 'package:flutter_chan/thread/thread_posts.dart';
import 'package:flutter_chan/thread/thread_rows.dart';
import 'package:flutter_chan/thread/thread_rows_list.dart';
import 'package:flutter_chan/thread/thread_search.dart';
import 'package:flutter_chan/thread/thread_search_bar.dart';
import 'package:flutter_chan/ui/back_swipe_route.dart';
import 'package:flutter_chan/ui/checked_browser.dart';
import 'package:flutter_chan/ui/colors.dart';
import 'package:flutter_chan/ui/dash_header.dart';
import 'package:flutter_chan/ui/dash_menu.dart';
import 'package:flutter_chan/ui/dash_scaffold.dart';
import 'package:flutter_chan/ui/frosted.dart';
import 'package:flutter_chan/ui/keys.dart';
import 'package:flutter_chan/ui/open_url.dart';
import 'package:flutter_chan/ui/reload.dart';
import 'package:flutter_chan/ui/row_list.dart';
import 'package:flutter_chan/ui/time_ago.dart';
import 'package:flutter_chan/ui/toast.dart';
import 'package:flutter_chan/ui/window_size.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ThreadPage extends StatefulWidget {
  const ThreadPage({super.key, required this.post, this.initialPost});

  /// What's known of the thread's opening post; just its board and number if
  /// it's opened by its number, like from a link.
  final Post post;

  String get board => post.board;
  int get thread => post.no;

  /// Post to show once the thread loads, instead of resuming at the
  /// last-read one.
  final int? initialPost;

  @override
  State<ThreadPage> createState() => _ThreadPageState();
}

class _ThreadPageState extends State<ThreadPage>
    with ThreadRowsList<ThreadPage> {
  static const int _preloadVideosEachSide = 3;

  @override
  late ThreadPosts thread = ThreadPosts(
    board: widget.board,
    number: widget.thread,
    posts: const <Post>[],
  );

  // The posts there when it opened, and the part of the list each is in, if
  // not the thread itself; see [_setPosts].
  Set<int>? _treePosts;
  Map<int, int> _parts = const <int, int>{};

  /// What was below the thread, those after it, if it all moved into the
  /// thread as it opened; see [WatchedPostsProvider.openThread].
  int? _bottomMovedFrom;

  /// The parts a row of which has been on screen.
  final Set<int> _shownParts = <int>{};

  bool _didRestorePlace = false;
  bool _isListShown = false;
  bool _recordedHistory = false;

  /// Told when the thread's left, as context can't be used in dispose.
  late final WatchedPostsProvider _watched;
  Timer? _preloadDebounce;
  // The topmost row on screen at the last preload, to tell the way it goes.
  int _preloadedFrom = 0;
  final Set<int> _preloadedThumbnailIds = <int>{};

  /// Loads the thread, and keeps it up to date while it's open.
  late final ThreadLoader _loader = ThreadLoader(
    board: widget.board,
    thread: widget.thread,
    onPosts: _onPosts,
  )..addListener(_loaderChanged);

  bool get _isGone => _loader.isGone;
  bool _lookingInArchives = false;

  /// The archives asked so far, which don't have it or showed it (hosts).
  final Set<String> _askedArchives = <String>{};

  /// Reads the archives behind a Cloudflare check; made when first needed.
  CheckedBrowser? _archiveBrowser;

  /// [api]'s answer, read in [_archiveBrowser]; null if it couldn't be, as
  /// when the check was cancelled.
  Future<String?> _browseArchive(Uri api) async {
    if (!mounted) {
      return null;
    }
    CheckedBrowser? browser = _archiveBrowser;
    if (browser == null) {
      setState(() => browser = _archiveBrowser = CheckedBrowser());
      // Its web view has to be on the page before it loads anything.
      await WidgetsBinding.instance.endOfFrame;
    }
    try {
      return await browser!.load(api, jsonInPage);
    } on CheckedBrowserFailed {
      return null;
    }
  }

  /// The archives that keep its board, are on, and haven't been asked yet.
  List<ThreadArchive> get _archivesToAsk => <ThreadArchive>[
    for (final ThreadArchive archive in Provider.of<SettingsProvider>(
      context,
      listen: false,
    ).archivesToAsk(widget.board))
      if (!_askedArchives.contains(archive.host)) archive,
  ];

  /// Whether the archives might have it: it's gone from 4chan, and some
  /// archive not asked yet keeps its board.
  bool get _canLookInArchives => _archivesToAsk.isNotEmpty;

  String get _lookInArchivesTitle =>
      _loader.source == null ? 'Look in archives' : 'Look in other archives';

  /// Looks for the deleted thread in the archives that keep its board, and
  /// shows it from the first that has it.
  Future<void> _lookInArchives() async {
    if (_lookingInArchives) {
      return;
    }
    setState(() => _lookingInArchives = true);
    final SettingsProvider settings = Provider.of<SettingsProvider>(
      context,
      listen: false,
    );
    // While they're being asked anyway: which boards they keep now, for
    // the next time.
    unawaited(
      SharedPreferences.getInstance().then(
        (SharedPreferences prefs) => rememberArchiveBoards(
          prefs,
          ask: true,
          off: settings.archivesOff.value,
        ),
      ),
    );
    final List<ThreadArchive> asking = _archivesToAsk;
    final bool others = _loader.source != null;
    // Archives behind a check that couldn't be read, as when it's cancelled.
    final List<String> unchecked = <String>[];
    String? failed;
    try {
      final found = await fetchArchivedThread(
        widget.board,
        widget.thread,
        archives: asking,
        browse: (Uri api) async {
          final String? answer = await _browseArchive(api);
          if (answer == null) {
            unchecked.add(api.host);
          }
          return answer;
        },
      );
      if (!mounted) {
        return;
      }
      // Those before the one that has it, in order, answered they haven't;
      // those after it may still have another copy.
      final int foundAt = found == null
          ? asking.length
          : asking.indexOf(found.archive);
      final List<ThreadArchive> without = <ThreadArchive>[
        for (final ThreadArchive archive in asking.take(foundAt))
          if (!unchecked.contains(archive.host)) archive,
      ];
      _askedArchives.addAll(without.map((ThreadArchive a) => a.host));
      if (found == null || found.posts.isEmpty) {
        failed = _notFound(without, unchecked, others: others);
      } else {
        _askedArchives.add(found.archive.host);
        // From the error page, it shows the list; a list already on show
        // stays as it is.
        _loader.showArchived(found.posts, found.archive);
      }
    } on ArchivesUnreachable {
      failed = unchecked.isNotEmpty && unchecked.length == asking.length
          ? "${_namesOf(unchecked)} wasn't checked"
          : "Couldn't reach the archives";
    } finally {
      if (mounted) {
        setState(() => _lookingInArchives = false);
      }
    }
    if (failed != null && mounted) {
      showToast(context, failed);
    }
  }

  static String _namesOf(List<String> hosts) => hosts
      .map(
        (String host) =>
            threadArchives.where((a) => a.host == host).firstOrNull?.name ??
            host,
      )
      .join(' and ');

  /// What to say when [without] answered they haven't got it, and the
  /// archives behind a check in [unchecked] couldn't be asked.
  static String _notFound(
    List<ThreadArchive> without,
    List<String> unchecked, {
    required bool others,
  }) {
    final String haveNot = without.length == 1
        ? "${without.single.name} doesn't have it"
        : others
        ? 'None of the other archives have it'
        : 'None of the archives have it';
    if (unchecked.isEmpty) {
      return haveNot;
    }
    return "$haveNot, and ${_namesOf(unchecked)} wasn't checked";
  }

  /// Whether it's saved for offline, and how far along saving it is.
  ({bool saved, double? saving}) _offline = (saved: false, saving: null);

  ({bool saved, double? saving}) _offlineNow() => (
    saved: OfflineThreads.instance.isSaved(widget.board, widget.thread),
    saving: OfflineThreads.instance.savingProgress(widget.board, widget.thread),
  );

  /// Rebuilds only when this thread's saving changes, not another's.
  void _offlineChanged() {
    final ({bool saved, double? saving}) now = _offlineNow();
    if (now != _offline && mounted) {
      setState(() => _offline = now);
    }
  }

  Future<void> _saveOffline() async {
    if (thread.posts.isEmpty) {
      return;
    }
    final OfflineSaveResult result = await OfflineThreads.instance.save(
      thread.posts,
      // A copy on show stays dated when it was loaded.
      copiedAt: _loader.copySavedAt,
      source: _loader.source,
      lastModified: _loader.lastModified,
    );
    if (!mounted) {
      return;
    }
    showToast(
      context,
      result.failed == 0
          ? 'Saved for offline'
          : result.saved == 0
          ? 'Saved the text for offline, but no files could be downloaded. '
                'Check your connection and save it again.'
          : result.failed == 1
          ? "Saved for offline, but 1 file couldn't be downloaded. "
                'Save it again to try once more.'
          : "Saved for offline, but ${result.failed} files couldn't be "
                'downloaded. Save it again to try once more.',
    );
  }

  void _rememberPlace() {
    if (rows.isEmpty) {
      return;
    }
    if (isListSettled) {
      for (final RowPosition position in visiblePositions()) {
        if (position.index < rows.length) {
          _shownParts.add(rows[position.index].part);
        }
      }
    }

    // What's on screen on the way to somewhere else isn't being read.
    if (isListSettled && !isAutoScrolling) {
      // Rows behind the floating header aren't on screen.
      RowPosition? top;
      for (final RowPosition position in visiblePositions()) {
        if (position.index < rows.length &&
            position.itemTrailingEdge > belowHeader &&
            (top == null || position.index < top.index)) {
          top = position;
        }
      }
      if (top != null) {
        _watched.rememberPlace(
          widget.thread,
          // Above a reply, the reply it's there for: the post it answers
          // will be in the thread next time.
          post: rows[top.index].contextOf ?? rows[top.index].post.no,
          path: rows[top.index].path,
          alignment: top.itemLeadingEdge,
        );
      }
    }

    _schedulePreloadRefresh();
  }

  @override
  void initState() {
    super.initState();

    isListSettled = false;
    _watched = Provider.of<WatchedPostsProvider>(context, listen: false);
    final ThreadMemory? memory = _watched.threadMemory(widget.thread);
    collapsedRows.addAll(memory?.folded ?? const <String>{});
    primaryParents.addAll(memory?.primaryParents ?? const <int, int>{});

    loadThread();
    unawaited(
      ThreadDigester.instance.check().then((checked) {
        if (mounted) {
          setState(() => _digestAvailability = checked.availability);
        }
      }),
    );

    rowList.positions.addListener(_rememberPlace);
    _offline = _offlineNow();
    OfflineThreads.instance.addListener(_offlineChanged);
  }

  /// Once per visit, from the loaded opening post: [ThreadPage.post] can be
  /// just a number (e.g. a reply from search).
  void _recordHistory(Post op) {
    if (_recordedHistory || !mounted) {
      return;
    }
    _recordedHistory = true;
    Provider.of<HistoryProvider>(context, listen: false).recordThread(op);
  }

  @override
  void dispose() {
    _watched.leftThread();
    OfflineThreads.instance.removeListener(_offlineChanged);
    rowList.positions.removeListener(_rememberPlace);
    _preloadDebounce?.cancel();
    _preloadDebounce = null;
    _loader
      ..removeListener(_loaderChanged)
      ..dispose();
    _archiveBrowser?.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Covered by the media viewer or gallery: no need to poll meanwhile.
    _loader.visible = TickerMode.valuesOf(context).enabled;
  }

  void _settleList() {
    settleList();
    afterListMoved(() {
      _rememberPlace();
      setState(() => _isListShown = true);
    });
  }

  @override
  void onAutoScrollEnded() => _rememberPlace();

  @override
  void onFoldsChanged() {
    _watched.rememberFolds(
      widget.thread,
      folded: collapsedRows,
      primaryParents: primaryParents,
    );
  }

  /// Lists [posts]: if [fresh], the thread as 4chan or an archive has it now,
  /// or else what was saved for offline, when 4chan couldn't be asked.
  void _onPosts(List<Post> posts, {required bool fresh}) {
    if (!mounted) {
      return;
    }
    setState(() => _setPosts(posts, fresh: fresh));
    if (posts.isNotEmpty) {
      _recordHistory(posts.first);
    }
    if (!fresh) {
      // Its archive has been asked: the others are left to try.
      for (final ThreadArchive archive in threadArchives) {
        if (archive.name == _loader.copySource) {
          _askedArchives.add(archive.host);
        }
      }
    }
    _schedulePreloadRefresh();
  }

  /// Gone from 4chan, archived or closed: the header says so.
  void _loaderChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  void _setPosts(List<Post> posts, {required bool fresh}) {
    final int? known = thread.posts.isEmpty
        ? null
        : thread.posts.map((Post post) => post.no).reduce(max);
    thread = ThreadPosts(
      board: widget.board,
      number: widget.thread,
      posts: posts,
      previous: thread,
    );
    final List<int> numbers = <int>[for (final Post post in posts) post.no];
    final Set<int>? tree = _treePosts;
    // Posts that can't be read where they are, hidden or only below hidden
    // ones, count as read as it opens.
    Set<int> unreadable = const <int>{};
    if (tree == null) {
      if (posts.isNotEmpty) {
        final Set<int> hidden = hiding
            .reasonsIn(posts, quotes: thread.quotes)
            .keys
            .toSet();
        unreadable = <int>{
          ...hidden,
          ...postsOnlyBelow(hidden, posts, children: thread.replies),
        };
        // Before the posts are noted, to tell what's new since.
        _parts = _openingParts(numbers, unreadable: unreadable, fresh: fresh);
        _shownParts.clear();
        _treePosts = thread.places.keys.toSet();
      }
    } else if (known != null) {
      // What came while it's open goes below what's listed so far.
      final List<int> arrived = <int>[
        for (final int post in numbers)
          if (!tree.contains(post) && !_parts.containsKey(post)) post,
      ];
      if (arrived.isNotEmpty) {
        _parts = <int, int>{
          ..._parts,
          ...partsOfArrivals(
            arrived,
            parts: _parts,
            children: thread.replies,
            opId: widget.thread,
            // As listed so far.
            lastRow: rows.lastOrNull,
            shownParts: _shownParts,
          ),
        };
      }
    }
    // What was saved can be older than what's been read, here or on another
    // device: only the thread as it is now says what's new.
    if (fresh) {
      _watched.noteThreadPosts(
        widget.thread,
        numbers,
        deleted: <int>{
          for (final Post post in posts)
            if (post.deleted) post.no,
        },
      );
      // New ones among them too.
      _watched.markPostsSeen(widget.thread, unreadable);
    }
    rebuildRows();
  }

  /// The parts of the thread as it opens with [numbers]: the thread, and
  /// below it what's new since everything there before was read, which
  /// keeps its place there from one visit to the next till it's all been
  /// read (see [WatchedPostsProvider.openThread]). Only the thread as 4chan
  /// has it now, [fresh], tells what's new. Posts that can't be read where
  /// they are, [unreadable], count as read, so they don't keep the rest
  /// there.
  Map<int, int> _openingParts(
    List<int> numbers, {
    required Set<int> unreadable,
    required bool fresh,
  }) {
    final int? after;
    if (fresh) {
      final ({int? bottomAfter, int? movedFrom}) opened = _watched.openThread(
        widget.thread,
        numbers,
        unreadable: unreadable,
      );
      after = opened.bottomAfter;
      _bottomMovedFrom = opened.movedFrom;
    } else {
      _watched.markPostsSeen(widget.thread, unreadable);
      after = _watched.threadMemory(widget.thread)?.bottomAfter;
    }
    if (after == null) {
      return const <int, int>{};
    }
    return <int, int>{
      for (final int post in numbers)
        if (post > after &&
            post != widget.thread &&
            thread.places.containsKey(post))
          post: 1,
    };
  }

  @override
  List<ThreadRow> buildRows() => layOutRows(
    thread.posts,
    parts: _parts,
    opReplyCount: thread.replyCounts[widget.thread] ?? 0,
  );

  void loadThread() {
    setState(_askedArchives.clear);
    // What went wrong shows on the page ([ThreadLoader.openError]).
    unawaited(_loader.open().then((_) {}, onError: (Object _) {}));
  }

  Future<void> _refresh() async {
    if (thread.posts.isEmpty) {
      return;
    }
    final int? added = await _loader.refresh();
    if (!mounted) {
      return;
    }
    showToast(
      context,
      added == null
          ? "Couldn't refresh"
          : _isGone
          ? 'The thread is gone'
          : added == 0
          ? 'No new posts'
          : added == 1
          ? '1 new post'
          : '$added new posts',
    );
  }

  @override
  Future<void> onPulled() => _refresh();

  /// Opened by its number alone, like from a link, it's named once it's loaded.
  Post get _opening => thread.posts.firstOrNull ?? widget.post;

  String get _title {
    final String name = _opening.title;
    return name.isNotEmpty ? name : '/${widget.board}/ No.${widget.thread}';
  }

  /// What's become of the thread, if it isn't live any more.
  String? get _threadStatus {
    final ThreadArchive? archive = _loader.archive;
    if (archive != null) {
      return 'Deleted · from ${archive.name}';
    }
    // What was saved for offline, as 4chan couldn't be asked.
    final DateTime? copySavedAt = _loader.copySavedAt;
    if (copySavedAt != null) {
      final String? source = _loader.copySource;
      if (source != null) {
        return _isGone
            ? 'Deleted · from $source'
            : 'Showing a copy from $source';
      }
      // Offline, or 4chan didn't answer as it should.
      final String copy = 'copy from ${timeAgo(copySavedAt)}';
      return _isGone ? 'Deleted · $copy' : 'Showing a $copy';
    }
    final double? saving = _offline.saving;
    if (saving != null) {
      return 'Saving for offline · ${(saving * 100).round()}%';
    }
    final Post? op = thread.posts.firstOrNull;
    final String? status = _isGone
        ? 'Deleted'
        : op?.isArchived ?? false
        ? 'Archived'
        : op?.isClosed ?? false
        ? 'Closed'
        : null;
    if (!_offline.saved) {
      return status;
    }
    return status == null ? 'Saved for offline' : '$status · saved for offline';
  }

  /// Whether 4chan still takes replies to it.
  bool get _takesReplies {
    final Post? op = thread.posts.firstOrNull;
    return op != null && !_isGone && !op.isArchived && !op.isClosed;
  }

  /// The next few videos below and above what's on screen, to download ahead
  /// of time: first the ones the reader is scrolling to, the nearest first.
  List<Post> _collectPreloadWindow() {
    final Set<int> ids = <int>{};
    final List<Post> posts = <Post>[];
    if (rows.isEmpty ||
        Provider.of<SettingsProvider>(context, listen: false).dataSaver.value) {
      return posts;
    }

    void collect(Iterable<int> indexes) {
      int collected = 0;
      for (final int index in indexes) {
        final Post post = rows[index].post;
        if (post.isVideo && !rows[index].collapsed && ids.add(post.no)) {
          posts.add(post);
          if (++collected == _preloadVideosEachSide) {
            return;
          }
        }
      }
    }

    final List<int> shown = <int>[
      for (final RowPosition position in visiblePositions())
        position.index.clamp(0, rows.length - 1),
    ];
    final int top = shown.isEmpty ? 0 : shown.reduce(min);
    final int bottom = shown.isEmpty ? 0 : shown.reduce(max);
    final Iterable<int> above = Iterable<int>.generate(
      top,
      (int i) => top - 1 - i,
    );
    final Iterable<int> below = Iterable<int>.generate(
      rows.length - bottom - 1,
      (int i) => bottom + 1 + i,
    );
    final bool goesUp = top < _preloadedFrom;
    _preloadedFrom = top;
    collect(goesUp ? above : below);
    collect(goesUp ? below : above);

    return posts;
  }

  Future<void> _preloadThumbnails(List<Post> posts) async {
    for (final Post post in posts) {
      final int? tim = post.tim;
      if (tim == null || !_preloadedThumbnailIds.add(tim)) {
        continue;
      }

      await precacheImage(
        thumbnailImage(post.thumbnailUrl),
        context,
        onError: (_, _) {},
      );
    }
  }

  void _refreshPreloadWindow() {
    if (!mounted || thread.posts.isEmpty) {
      return;
    }

    final List<Post> window = _collectPreloadWindow();
    unawaited(
      VideoServer.instance.prefetchAll(<String>[
        for (final Post post in window) post.fileUrl,
      ]),
    );
    unawaited(_preloadThumbnails(window));
  }

  void _schedulePreloadRefresh() {
    if (thread.posts.isEmpty || !mounted) {
      return;
    }

    _preloadDebounce?.cancel();
    // Longer than between two swipes, so it's not for where they pass.
    _preloadDebounce = Timer(const Duration(milliseconds: 500), () {
      _refreshPreloadWindow();
    });
  }

  void _restorePlace() {
    // Opened at a specific post (e.g. from search): never resume instead,
    // even if that post has since been deleted.
    if (widget.initialPost != null) {
      final int? row = rowByPost[widget.initialPost];
      if (row != null && row > 0) {
        rowList.jumpTo(index: row, alignment: belowHeader);
        flashRow(rows[row].path);
      }
      _settleList();
      return;
    }

    if (!Provider.of<SettingsProvider>(
      context,
      listen: false,
    ).autoScrollToLastSeen.value) {
      _settleList();
      return;
    }

    final ThreadMemory? memory = _watched.threadMemory(widget.thread);
    final place = resumePlace(
      memory,
      rows,
      belowHeader: belowHeader,
      movedFrom: _bottomMovedFrom,
    );

    // Still at the very top: the list starts there anyway.
    if (place != null && (place.row != 0 || place.alignment < 0)) {
      rowList.jumpTo(index: place.row, alignment: place.alignment);
    }
    _settleList();
  }

  void _openGallery() {
    Navigator.of(context).push(
      BackSwipePageRoute<void>(
        // What's hidden stays out of sight here too.
        builder: (_) => ThreadGalleryPage(
          threadFolder: threadFolderOf(thread),
          onShowPost: showPost,
          mediaPosts: <Post>[
            for (final Post post in thread.media)
              if (!isHidden(post.no)) post,
          ],
        ),
      ),
    );
  }

  /// Whether the bar to find posts in the thread is open.
  bool _searchOpen = false;
  final GlobalKey<ThreadSearchBarState> _searchBar =
      GlobalKey<ThreadSearchBarState>();

  /// What the bar searches: made again when the thread or what's hidden
  /// changes.
  ThreadSearch? _search;

  ThreadSearch get _currentSearch {
    final Set<int> skip = <int>{
      for (final int post in hiddenReasons.keys)
        if (isHidden(post)) post,
    };
    final ThreadSearch? search = _search;
    if (search != null &&
        identical(search.thread, thread) &&
        setEquals(search.skipped, skip)) {
      return search;
    }
    return _search = ThreadSearch(thread, skip: skip);
  }

  void _openSearch() {
    if (_searchOpen) {
      _searchBar.currentState?.focus();
      return;
    }
    setState(() => _searchOpen = true);
  }

  void _closeSearch() {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _searchOpen = false);
    showSearchResults(null);
  }

  Future<void> _ask(String question, List<int> places) async {
    await showThreadAnswer(
      context,
      thread: thread,
      question: question,
      places: places,
      onGoToPost: (int post) => goToPost(post),
    );
  }

  /// Whether the menu offers to sum up the thread: not until it's known.
  DigestAvailability _digestAvailability = DigestAvailability.unsupported;

  Future<void> _summarize() async {
    // Asked again, as Apple Intelligence may have been turned on since.
    final DigestAvailability availability =
        (await ThreadDigester.instance.check()).availability;
    if (!mounted) {
      return;
    }
    await showThreadDigest(
      context,
      thread: thread,
      availability: availability,
      onGoToPost: (int post) => goToPost(post),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Rows are built again as posts are read, and this page with them.
    final int unread = unreadToGo;
    // Only rebuilds when it turns, not with each post read.
    final bool hasUnseen = context.select<WatchedPostsProvider, bool>(
      (watched) => watched.unseenPosts(widget.thread).isNotEmpty,
    );
    // With a keyboard: the arrows, or J and K, go post by post; ⌘ with
    // them, to the ends; ⌘R refreshes.
    return NotificationListener<ReplyPosted>(
      onNotification: (_) {
        unawaited(_refresh());
        return true;
      },
      child: CheckedBrowserLayer(
        browser: _archiveBrowser,
        title: 'Complete the check to look in archived.moe',
        child: PageKeys(
          bindings: keyBindings({
            [
              const SingleActivator(LogicalKeyboardKey.arrowDown),
              const SingleActivator(LogicalKeyboardKey.keyJ),
            ]: () =>
                stepRows(1),
            [
              const SingleActivator(LogicalKeyboardKey.arrowUp),
              const SingleActivator(LogicalKeyboardKey.keyK),
            ]: () =>
                stepRows(-1),
            withCommand(LogicalKeyboardKey.arrowUp): () =>
                scrollToRow(0, alignment: 0),
            withCommand(LogicalKeyboardKey.arrowDown): scrollToEnd,
            withCommand(LogicalKeyboardKey.keyR): _refresh,
            [const SingleActivator(LogicalKeyboardKey.keyN)]: goToNextUnread,
            withCommand(LogicalKeyboardKey.keyF): _openSearch,
          }),
          child: DashBarScaffold(
            title: _title,
            onScrollToTop: () => scrollToRow(0, alignment: 0),
            subtitle: _threadStatus,
            actions: [
              if (thread.media.isNotEmpty)
                DashIconButton(
                  label: 'Gallery',
                  icon: const Icon(CupertinoIcons.square_grid_2x2),
                  onPressed: _openGallery,
                ),
              if (_takesReplies)
                Builder(
                  // Below the listener for [ReplyPosted].
                  builder: (BuildContext button) => DashIconButton(
                    label: 'Reply to thread',
                    icon: const Icon(CupertinoIcons.arrowshape_turn_up_left),
                    onPressed: () => showReplySheet(
                      button,
                      board: widget.board,
                      thread: widget.thread,
                    ),
                  ),
                ),
              BookmarkButton(bookmark: Bookmark.fromPost(_opening)),
              Builder(
                builder: (BuildContext menuButton) => DashMenuButton(
                  menuChildren: [
                    if (thread.posts.isNotEmpty)
                      DashMenuEntry(
                        title: 'Search',
                        icon: CupertinoIcons.search,
                        onPressed: _openSearch,
                      ),
                    if (_digestAvailability != DigestAvailability.unsupported &&
                        thread.posts.length > 1)
                      DashMenuEntry(
                        title: 'Summarize',
                        icon: CupertinoIcons.sparkles,
                        onPressed: _summarize,
                      ),
                    DashMenuEntry(
                      title: 'Share',
                      icon: CupertinoIcons.share,
                      onPressed: () => shareLink(
                        Uri.parse(urls.threadPage(widget.board, widget.thread)),
                        from: ShareAnchor(menuButton),
                      ),
                    ),
                    DashMenuEntry(
                      title: 'Open in browser',
                      icon: CupertinoIcons.globe,
                      onPressed: () {
                        openUrl(urls.threadPage(widget.board, widget.thread));
                      },
                    ),
                    DashMenuEntry(
                      title: 'Refresh',
                      icon: CupertinoIcons.arrow_clockwise,
                      onPressed: _refresh,
                    ),
                    if (_isGone && _canLookInArchives)
                      DashMenuEntry(
                        title: _lookInArchivesTitle,
                        icon: CupertinoIcons.archivebox,
                        onPressed: _lookInArchives,
                      ),
                    if (_offline.saving == null && thread.posts.isNotEmpty)
                      DashMenuEntry(
                        title: _offline.saved
                            ? 'Update offline copy'
                            : 'Save for Offline',
                        icon: CupertinoIcons.arrow_down_circle,
                        onPressed: _saveOffline,
                      ),
                    if (_offline.saved && _offline.saving == null)
                      DashMenuEntry(
                        title: 'Remove offline copy',
                        icon: CupertinoIcons.trash,
                        isDestructive: true,
                        onPressed: () => OfflineThreads.instance.remove(
                          widget.board,
                          widget.thread,
                        ),
                      ),
                    if (hasUnseen)
                      DashMenuEntry(
                        title: 'Mark all as read',
                        icon: CupertinoIcons.checkmark_alt,
                        onPressed: () => _watched.markThreadSeen(widget.thread),
                      ),
                    DashMenuEntry(
                      title: 'Scroll to top',
                      icon: CupertinoIcons.arrow_up,
                      onPressed: () {
                        scrollToRow(0, alignment: 0);
                      },
                    ),
                    DashMenuEntry(
                      title: 'Scroll to bottom',
                      icon: CupertinoIcons.arrow_down,
                      onPressed: scrollToEnd,
                    ),
                  ],
                ),
              ),
            ],
            body: ListenableBuilder(
              listenable: _loader,
              builder: (BuildContext context, _) {
                final Object? error = _loader.openError;
                if (_loader.isOpening) {
                  return const Center(child: CupertinoActivityIndicator());
                }
                if (error is ThreadNotFound) {
                  return ReloadWidget(
                    onReload: loadThread,
                    icon: CupertinoIcons.trash,
                    title: 'Thread not found',
                    message: _canLookInArchives
                        ? "It's gone from 4chan, but an archive might still "
                              'have it.'
                        : 'It was deleted or has dropped out of the archive.',
                    secondaryLabel: !_canLookInArchives
                        ? 'Open on 4chan'
                        : _lookingInArchives
                        ? 'Looking in archives…'
                        : 'Look in archives',
                    onSecondary: !_canLookInArchives
                        ? () => openUrl(
                            urls.threadPage(widget.board, widget.thread),
                          )
                        : _lookInArchives,
                  );
                }
                if (error != null) {
                  return ReloadWidget.forError(error, onReload: loadThread);
                }
                if (!_didRestorePlace) {
                  _didRestorePlace = true;
                  // Once the list is there to be told.
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted) {
                      _restorePlace();
                    }
                  });
                }

                // Hidden until it's back in place, so it doesn't show the top of
                // the thread on its way. Always there, as adding it later would
                // start the list over.
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    IgnorePointer(
                      ignoring: !_isListShown,
                      child: Opacity(
                        opacity: _isListShown ? 1 : 0,
                        child: buildRowList(showsBack: !_searchOpen),
                      ),
                    ),
                    if (!_isListShown)
                      const Center(child: CupertinoActivityIndicator()),
                    if (_isListShown && _searchOpen)
                      Positioned(
                        left:
                            readableInset(MediaQuery.sizeOf(context).width) +
                            10,
                        right:
                            readableInset(MediaQuery.sizeOf(context).width) +
                            10,
                        // Above the keyboard while it's up.
                        bottom:
                            max(
                              MediaQuery.viewInsetsOf(context).bottom,
                              MediaQuery.paddingOf(context).bottom,
                            ) +
                            10,
                        child: ThreadSearchBar(
                          key: _searchBar,
                          search: _currentSearch,
                          canAsk:
                              _digestAvailability ==
                              DigestAvailability.available,
                          onResults: showSearchResults,
                          onGoTo: (int post) => goToPost(post),
                          onAsk: _ask,
                          onClose: _closeSearch,
                        ),
                      ),
                    if (_isListShown && unread > 0 && !_searchOpen)
                      Positioned(
                        // In the column the posts keep to, in a wide window.
                        right:
                            readableInset(MediaQuery.sizeOf(context).width) +
                            16,
                        bottom: MediaQuery.paddingOf(context).bottom + 16,
                        // The arrow says which way it goes, from what's on
                        // screen.
                        child: ValueListenableBuilder<int>(
                          valueListenable: rowAtLine,
                          builder: (context, _, _) => _NextUnreadButton(
                            count: unread,
                            up: nextUnreadIsAbove,
                            onPressed: goToNextUnread,
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// Floats over the thread while posts are still unread: goes to the next one.
class _NextUnreadButton extends StatelessWidget {
  const _NextUnreadButton({
    required this.count,
    required this.up,
    required this.onPressed,
  });

  final int count;

  /// Whether it goes up, as nothing below is unread.
  final bool up;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final String label = count == 1 ? '1 unread' : '$count unread';
    return Semantics(
      button: true,
      label: 'Next unread post, $label',
      excludeSemantics: true,
      child: GestureDetector(
        onTap: onPressed,
        child: Frosted(
          radius: 20,
          // Stays over the thread's videos: not blurred, see Frosted.
          blur: 0,
          shadow: true,
          color: DashColors.card(context).withValues(alpha: 0.96),
          borderColor: DashColors.border(context),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                up ? CupertinoIcons.chevron_up : CupertinoIcons.chevron_down,
                size: 15,
                color: context.accent,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: DashColors.text(context),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
