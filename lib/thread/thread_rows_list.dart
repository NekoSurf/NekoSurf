import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_chan/chan/post.dart';
import 'package:flutter_chan/history/watched_posts_model.dart';
import 'package:flutter_chan/settings/settings_model.dart';
import 'package:flutter_chan/thread/post_hiding.dart';
import 'package:flutter_chan/thread/quoted_post_card.dart';
import 'package:flutter_chan/thread/thread_branch.dart';
import 'package:flutter_chan/thread/thread_page_post.dart';
import 'package:flutter_chan/thread/thread_posts.dart';
import 'package:flutter_chan/thread/thread_rows.dart';
import 'package:flutter_chan/thread/thread_search.dart';
import 'package:flutter_chan/ui/colors.dart';
import 'package:flutter_chan/ui/dash_scaffold.dart';
import 'package:flutter_chan/ui/frosted.dart';
import 'package:flutter_chan/ui/pull_to_refresh.dart';
import 'package:flutter_chan/ui/row_list.dart';
import 'package:flutter_chan/ui/scrollbars.dart';
import 'package:flutter_chan/ui/window_size.dart';
import 'package:provider/provider.dart';

/// A screen listing posts as [ThreadRow]s: how they look, how branches fold
/// without moving what's on screen, and how a jump shows where it landed.
///
/// List positions always mean a place in [rows].
mixin ThreadRowsList<T extends StatefulWidget> on State<T> {
  final RowListController rowList = RowListController();

  late final ThreadLayout _layout;

  /// How posts are listed: as chosen in Settings, unless a page knows better.
  ThreadLayout get layout => _layout;

  /// The folded rows, by [ThreadRow.path].
  final Set<String> collapsedRows = <String>{};

  /// Why each hidden post is, by its number; see [hiding].
  Map<int, String> hiddenReasons = const <int, String>{};

  /// Hidden posts tapped to show anyway, until the page is left.
  final Set<int> revealedPosts = <int>{};

  /// Whether [post] is hidden here at the moment.
  bool isHidden(int post) =>
      hiddenReasons.containsKey(post) && !revealedPosts.contains(post);

  /// Which parent each post was moved to show in full under, by tapping its
  /// preview there.
  final Map<int, int> primaryParents = <int, int>{};
  List<ThreadRow> rows = const <ThreadRow>[];

  /// Where each post is first listed, as it can be listed several times.
  Map<int, int> rowByPost = const <int, int>{};
  Map<String, int> _rowByPath = const <String, int>{};

  // The order to swipe through media in: as listed, leaving out what's folded
  // away and previews, as those are shown in full elsewhere.
  List<Post> _listedPosts = const <Post>[];
  Timer? _highlightTimer;
  String? _highlightedRow;

  // Posts that were new at some point in this visit: they stay tinted until it
  // ends, so they can still be told apart on the way back up.
  final Set<int> _newThisVisit = <int>{};
  bool _isCheckingNewPosts = false;
  // Posts seen on screen, not yet marked so: reading a thread for the first
  // time, every row scrolled in was marked, and laid the thread out again,
  // several times a second.
  final Set<int> _seenToMark = <int>{};
  Timer? _markTimer;
  static const Duration _markEvery = Duration(milliseconds: 250);
  bool _isAutoScrolling = false;

  /// Where the reader was before a quote took them elsewhere in the list,
  /// until they go back: the row, and where its top was on screen.
  ({ThreadRow row, double edge})? _backTo;

  /// The list was dragged since the last quote's jump: getting back to
  /// [_backTo] then means the reader went there.
  bool _draggedSinceJump = false;
  int _drive = 0;
  _Aim? _aim;
  Timer? _autoScrollTimer;

  late final SettingsProvider _settings;
  late final WatchedPostsProvider _watched;

  /// What a search in the list found, while one is open: [_searchMatches]
  /// with what was typed, [_searchRelated] with related words. Null while
  /// none is.
  Set<int>? _searchMatches;
  Set<int> _searchRelated = const <int>{};

  /// Tints and marks what a search found; null when it's closed.
  void showSearchResults(SearchResults? results) {
    setState(() {
      _searchMatches = results?.exact.toSet();
      _searchRelated = results?.related.toSet() ?? const <int>{};
    });
    _updateMarks();
  }

  /// What [RowScrollbar] marks along its track, for [rows].
  final ValueNotifier<List<RowMark>> _marks = ValueNotifier<List<RowMark>>(
    const <RowMark>[],
  );

  // What hiding was last listed by: filters are a new list each time they
  // change.
  List<PostFilter>? _listedFilters;
  int? _listedHidingChanges;
  List<Post>? _filteredPosts;

  @override
  void initState() {
    super.initState();
    _settings = Provider.of<SettingsProvider>(context, listen: false);
    _watched = Provider.of<WatchedPostsProvider>(context, listen: false);
    _layout = _settings.threadLayout.value;
    rowList.positions.addListener(_onPositionsChanged);
    _settings.addListener(_onHidingMaybeChanged);
    _watched.addListener(_onHidingMaybeChanged);
    _watched.addListener(_updateMarks);
  }

  /// Marks what's unread, the busiest branches and the media along the
  /// scrollbar; again as posts are read.
  void _updateMarks() {
    if (!mounted) {
      return;
    }
    final Set<int> unseen = unseenPosts;
    final List<ThreadRow> listed = rows;
    final Set<int>? matches = _searchMatches;
    final Set<int> related = _searchRelated;
    final List<RowMark> marks = rowMarks(
      listed.length,
      isUnread: (int index) {
        final ThreadRow row = listed[index];
        return row.newReplies > 0 ||
            (!row.isPreview && !row.isContext && unseen.contains(row.post.no));
      },
      isMedia: (int index) {
        final ThreadRow row = listed[index];
        return row.post.hasFile &&
            !row.collapsed &&
            !row.hidden &&
            !row.isPreview &&
            !row.isContext;
      },
      // Branches, not each reply in one: a reply's count takes in the
      // replies below it, so only those at the top level count.
      replies: (int index) {
        final ThreadRow row = listed[index];
        return row.postIndex == 0 ||
                row.ancestors.isNotEmpty ||
                row.isPreview ||
                row.isContext ||
                row.hidden
            ? null
            : row.replyCount;
      },
      isMatch: matches == null
          ? null
          : (int index) =>
                !listed[index].isPreview &&
                matches.contains(listed[index].post.no),
      isRelated: matches == null
          ? null
          : (int index) =>
                !listed[index].isPreview &&
                related.contains(listed[index].post.no),
    );
    if (!listEquals(marks, _marks.value)) {
      _marks.value = marks;
    }
  }

  /// What's hidden in [thread]: the posts, IDs and conversations hidden
  /// there, and the filters from Settings.
  PostHiding get hiding => PostHiding.of(
    _watched.threadMemory(thread.number),
    filters: _settings.postFilters,
  );

  // A post or ID hidden here or on a page above, or a filter changed.
  void _onHidingMaybeChanged() {
    if (!mounted ||
        (identical(_settings.postFilters, _listedFilters) &&
            _watched.hidingChanges == _listedHidingChanges)) {
      return;
    }
    // Rows may go above what's on screen: keep the top one where it is, or
    // the post it's under if it went too.
    final RowPosition? top = _topPosition();
    String? path = top != null && top.index < rows.length
        ? rows[top.index].path
        : null;
    setState(rebuildRows);
    while (path != null && !_rowByPath.containsKey(path)) {
      final int parent = path.lastIndexOf('/');
      path = parent < 0 ? null : path.substring(0, parent);
    }
    if (path != null && top != null && rowList.isAttached) {
      rowList.jumpTo(index: _rowByPath[path]!, alignment: top.itemLeadingEdge);
    }
  }

  void _reveal(ThreadRow row) => _setRevealed(row, revealed: true);

  void _hideAgain(ThreadRow row) => _setRevealed(row, revealed: false);

  void _setRevealed(ThreadRow row, {required bool revealed}) {
    final double? edge = _headerEdge(row.path);
    setState(() {
      if (revealed) {
        revealedPosts.add(row.post.no);
      } else {
        revealedPosts.remove(row.post.no);
      }
      rebuildRows();
    });
    _holdPlace(row.path, edge);
  }

  /// Whether the list is scrolling by itself: what passes by isn't being read.
  bool get isAutoScrolling => _isAutoScrolling;

  /// A scroll by itself has ended, leaving the list where the reader is now.
  void onAutoScrollEnded() {}

  /// Pulling past either end of the list asks for this.
  Future<void> onPulled() async {}

  /// What's folded, or where a post shows in full, has changed.
  void onFoldsChanged() {}

  ThreadPosts get thread;

  /// Whether what's on screen is where the reader is, rather than where the
  /// list starts on its way to where they left off; see [settleList].
  bool isListSettled = true;

  /// The posts in the thread that haven't been on screen since they were posted.
  Set<int> get unseenPosts => _watched.unseenPosts(thread.number);

  /// The [unseenPosts] posted since the thread was first read, which are
  /// tinted; the rest were there, just not read.
  Set<int> get newPosts => _watched.newPosts(thread.number);

  /// The rows to show, given [collapsedRows] and [primaryParents].
  List<ThreadRow> buildRows();

  void rebuildRows() {
    _newThisVisit.addAll(newPosts);
    // Filters check every post's text: only again when the posts, the
    // filters, or what's hidden have changed.
    if (!identical(thread.posts, _filteredPosts) ||
        !identical(_settings.postFilters, _listedFilters) ||
        _watched.hidingChanges != _listedHidingChanges) {
      _filteredPosts = thread.posts;
      hiddenReasons = hiding.reasonsIn(thread.posts, quotes: thread.quotes);
    }
    _listedFilters = _settings.postFilters;
    _listedHidingChanges = _watched.hidingChanges;
    // What isn't hidden any more starts out hidden if it's hidden again.
    revealedPosts.retainWhere(hiddenReasons.containsKey);
    rows = buildRows();
    final Map<int, int> byPost = <int, int>{};
    final Map<String, int> byPath = <String, int>{};
    final Map<int, Post> listed = <int, Post>{};
    for (int index = 0; index < rows.length; index++) {
      final ThreadRow row = rows[index];
      byPath[row.path] = index;
      if (row.isPreview) {
        continue;
      }
      byPost.putIfAbsent(row.post.no, () => index);
      if (!row.collapsed && !row.hidden) {
        listed.putIfAbsent(row.post.no, () => row.post);
      }
    }
    // A post only previewed here is at least there to go to.
    for (int index = 0; index < rows.length; index++) {
      byPost.putIfAbsent(rows[index].post.no, () => index);
    }
    rowByPost = byPost;
    _rowByPath = byPath;
    _listedPosts = listed.values.toList();
    _updateMarks();
  }

  List<RowPosition> visiblePositions() {
    return rowList.positions.value
        .where(
          (position) =>
              position.itemTrailingEdge > 0 && position.itemLeadingEdge < 1,
        )
        .toList();
  }

  RowPosition? _topPosition() {
    final positions = visiblePositions();
    if (positions.isEmpty) {
      return null;
    }
    return positions.reduce(
      (a, b) => a.itemLeadingEdge <= b.itemLeadingEdge ? a : b,
    );
  }

  /// Where the top of the row at [path] is on screen; null if it's above the
  /// screen or under the floating header, where its one-line row wouldn't be
  /// seen once folded.
  double? _headerEdge(String path) {
    final int? row = _rowByPath[path];
    for (final RowPosition position in visiblePositions()) {
      if (position.index == row && position.itemLeadingEdge >= belowHeader) {
        return position.itemLeadingEdge;
      }
    }
    return null;
  }

  /// Puts the list back after the row at [path] folded or unfolded.
  ///
  /// The list holds its place by position, so rows coming or going below could
  /// move what's on screen: this pins the row's header to where it was at
  /// [edge], or just below the floating header if it was out of sight.
  void _holdPlace(String path, double? edge) {
    final int? row = _rowByPath[path];
    if (row == null || !rowList.isAttached) {
      return;
    }
    final double alignment = edge ?? belowHeader;
    rowList.jumpTo(index: row, alignment: alignment);
    _checkHeldPlace(path, alignment);
  }

  /// Puts the row back if it didn't stay put, which was seen once and couldn't
  /// be explained: losing the post just folded is worse than a small correction.
  void _checkHeldPlace(String path, double alignment) {
    afterListMoved(() {
      final int? row = _rowByPath[path];
      if (row == null || !rowList.isAttached) {
        return;
      }
      final bool heldPlace = visiblePositions().any(
        (RowPosition position) =>
            position.index == row &&
            (position.itemLeadingEdge - alignment).abs() < 0.02,
      );
      if (!heldPlace) {
        rowList.jumpTo(index: row, alignment: alignment);
      }
    });
  }

  /// Runs [action] once the list has been laid out where it was told to go: the
  /// positions it reports are only up to date two frames later.
  void afterListMoved(VoidCallback action) {
    void afterFrames(int frames) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (frames > 1) {
          afterFrames(frames - 1);
        } else if (mounted) {
          action();
        }
      });
      WidgetsBinding.instance.scheduleFrame();
    }

    afterFrames(2);
  }

  void _toggleRow(String path) {
    final double? edge = _headerEdge(path);
    final bool folding = !collapsedRows.contains(path);
    setState(() {
      if (!collapsedRows.remove(path)) {
        collapsedRows.add(path);
      }
      rebuildRows();
    });
    // Folded away on purpose, what's below it counts as read, as when it's
    // skipped: it would stay unread at the bottom otherwise.
    final int? folded = _rowByPath[path];
    if (folding && folded != null) {
      markRowsSeen(folded, folded);
    }
    onFoldsChanged();
    _holdPlace(path, edge);
    if (edge == null) {
      flashRow(path);
    }
  }

  void _showInFullHere(ThreadRow row) {
    final double? edge = _headerEdge(row.path);
    setState(() {
      primaryParents[row.post.no] = row.parent;
      rebuildRows();
    });
    onFoldsChanged();
    _holdPlace(row.path, edge);
  }

  /// Alignment that puts a post just below the floating header rather than
  /// under it (the list runs behind the header).
  double get belowHeader {
    final double height = MediaQuery.sizeOf(context).height;
    if (height <= 0) {
      return 0;
    }
    return (DashBarScaffold.headerBottom(context) + 8) / height;
  }

  /// Moves on [by] posts from the one at the top, for a keyboard's arrows:
  /// the next, or the one before, comes to just below the header. Back from
  /// a post partly scrolled past goes to its own start first.
  void stepRows(int by) {
    // Pressed again on the way, it goes on from where it was going.
    final int? going = _isAutoScrolling ? _aim?.row : null;
    if (going != null) {
      scrollToRow(
        (going + by).clamp(0, rows.length - 1),
        alignment: belowHeader,
      );
      return;
    }
    final RowPosition? current = _positionAtLine();
    if (current == null || rows.isEmpty) {
      return;
    }
    final double line = belowHeader;
    final bool partway = current.itemLeadingEdge < line - 0.01;
    final int target = by < 0 && partway ? current.index : current.index + by;
    scrollToRow(target.clamp(0, rows.length - 1), alignment: line);
  }

  /// How many posts not read yet [goToNextUnread] can go to: those on show,
  /// and those folded away, but not ones hidden or below a hidden post.
  int get unreadToGo {
    final Set<int> unseen = unseenPosts;
    if (unseen.isEmpty) {
      return 0;
    }
    final Set<int> shown = <int>{};
    int folded = 0;
    for (final ThreadRow row in rows) {
      if (row.isPreview || row.hidden || !unseen.contains(row.post.no)) {
        if (row.collapsed) {
          folded += row.newReplies;
        }
        continue;
      }
      if (row.collapsed) {
        folded += 1 + row.newReplies;
      } else {
        shown.add(row.post.no);
      }
    }
    return shown.length + folded;
  }

  /// Goes to the next post not read yet, below the one at the top of the
  /// screen, or round from the start: scrolled to just below the header, and
  /// unfolded if it was folded away.
  void goToNextUnread() {
    // Pressed again on the way, it goes on from where it was going.
    final int? going = _isAutoScrolling ? _aim?.row : null;
    final _NextUnread? next = _nextUnread(
      going ?? _positionAtLine()?.index ?? -1,
    );
    if (next == null) {
      return;
    }
    final int? index = next.index;
    if (index != null) {
      scrollToRow(index, alignment: belowHeader);
      flashRow(next.row.path);
    } else {
      _goToRow(next.row, belowHeader);
    }
  }

  /// Whether [goToNextUnread] goes up from here, as no post below the top of
  /// the screen is unread.
  bool get nextUnreadIsAbove =>
      _nextUnread(rowAtLine.value, exact: false)?.above ?? false;

  /// Where [goToNextUnread] goes from the row at [from]: a row on show, at
  /// [_NextUnread.index], or one folded away. Unless [exact], a folded post
  /// with new replies counts as the place, without finding which reply.
  _NextUnread? _nextUnread(int from, {bool exact = true}) {
    final Set<int> unseen = unseenPosts;
    if (unseen.isEmpty || rows.isEmpty) {
      return null;
    }
    List<ThreadRow>? open;
    for (int step = 1; step <= rows.length; step++) {
      final int index = (from + step) % rows.length;
      final bool above = from + step >= rows.length;
      final ThreadRow row = rows[index];
      if (row.isPreview || row.hidden) {
        continue;
      }
      if (!row.collapsed) {
        if (unseen.contains(row.post.no)) {
          return (row: row, index: index, above: above);
        }
        continue;
      }
      if (unseen.contains(row.post.no)) {
        return (row: row, index: null, above: above);
      }
      if (row.newReplies > 0) {
        if (!exact) {
          return (row: row, index: null, above: above);
        }
        open ??= _rowsWithoutFolds();
        final ThreadRow? inside = open
            .where(
              (ThreadRow r) =>
                  r.path.startsWith('${row.path}/') &&
                  !r.isPreview &&
                  !r.hidden &&
                  unseen.contains(r.post.no),
            )
            .firstOrNull;
        if (inside != null) {
          return (row: inside, index: null, above: above);
        }
      }
    }
    return null;
  }

  /// Counts the posts in rows [from] to [to] as read, and the replies folded
  /// away in them: the reader skipped over them on purpose, by dragging the
  /// scrollbar or going to the bottom. Hidden posts, and posts only previewed
  /// here, are left as they are.
  void markRowsSeen(int from, int to) {
    final Set<int> unseen = unseenPosts;
    if (unseen.isEmpty || rows.isEmpty) {
      return;
    }
    final int first = (from < to ? from : to).clamp(0, rows.length - 1);
    final int last = (from < to ? to : from).clamp(0, rows.length - 1);
    final Set<int> seen = <int>{};
    List<ThreadRow>? open;
    for (int i = first; i <= last; i++) {
      final ThreadRow row = rows[i];
      if (row.isPreview || row.hidden) {
        continue;
      }
      if (unseen.contains(row.post.no)) {
        seen.add(row.post.no);
      }
      if (row.collapsed && row.newReplies > 0) {
        open ??= _rowsWithoutFolds();
        for (final ThreadRow r in open) {
          if (r.path.startsWith('${row.path}/') &&
              !r.isPreview &&
              !r.hidden &&
              unseen.contains(r.post.no)) {
            seen.add(r.post.no);
          }
        }
      }
    }
    if (seen.isEmpty) {
      return;
    }
    _watched.markPostsSeen(thread.number, seen);
    setState(rebuildRows);
  }

  /// Goes to the end of the list, counting what it goes past as read.
  void scrollToEnd() {
    if (rows.isEmpty) {
      return;
    }
    markRowsSeen(_positionAtLine()?.index ?? 0, rows.length - 1);
    scrollToRow(rows.length - 1, alignment: 0);
  }

  /// The row at the line just below the header, where a jump puts a row; null
  /// if nothing is laid out.
  RowPosition? _positionAtLine() {
    final List<RowPosition> positions = visiblePositions()
      ..sort((a, b) => a.index.compareTo(b.index));
    if (positions.isEmpty) {
      return null;
    }
    final double line = belowHeader;
    return positions.lastWhere(
      (RowPosition position) => position.itemLeadingEdge <= line + 0.01,
      orElse: () => positions.first,
    );
  }

  /// Briefly tints a row so it's clear where a jump landed.
  void flashRow(String path) {
    _highlightTimer?.cancel();
    setState(() => _highlightedRow = path);
    _highlightTimer = Timer(const Duration(milliseconds: 1600), () {
      if (mounted) {
        setState(() => _highlightedRow = null);
      }
    });
  }

  /// The row of [post] nearest to what's on screen, as it may be listed several
  /// times, and shown in full rather than a preview if it can be; -1 if it isn't
  /// listed.
  int _nearestRow(int post) {
    final int here = _topPosition()?.index ?? 0;
    int target = -1;
    for (int index = 0; index < rows.length; index++) {
      final ThreadRow row = rows[index];
      if (row.post.no != post) {
        continue;
      }
      final bool isCloser =
          target < 0 || (index - here).abs() < (target - here).abs();
      final bool isBetter =
          target >= 0 && rows[target].isPreview && !row.isPreview;
      final bool isWorse =
          target >= 0 && !rows[target].isPreview && row.isPreview;
      if (isBetter || (isCloser && !isWorse)) {
        target = index;
      }
    }
    return target;
  }

  void _goToRow(ThreadRow target, double alignment) {
    final int? index = _rowByPath[target.path];
    if (index != null && !rows[index].collapsed) {
      scrollToRow(index, alignment: alignment);
      flashRow(target.path);
      return;
    }

    setState(() {
      collapsedRows.remove(target.path);
      for (int depth = 1; depth <= target.ancestors.length; depth++) {
        collapsedRows.remove(target.ancestors.take(depth).join('/'));
      }
      rebuildRows();
    });
    onFoldsChanged();
    // The list only knows of the rows that came back once it's built them.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final int? index = _rowByPath[target.path];
      if (mounted && index != null && rowList.isAttached) {
        rowList.jumpTo(index: index, alignment: alignment);
        flashRow(target.path);
      }
    });
  }

  /// Goes to [post], unfolding what it's in, and flashes it. Returns false if
  /// it isn't in this list at all.
  bool goToPost(int post) => _showQuotedPost(post);

  /// Goes to the post a quote names. Returns false if it isn't in this list at
  /// all.
  bool _showQuotedPost(int post) {
    final ThreadRow? target = _quotedRow(post);
    if (target == null) {
      return false;
    }

    _goToRow(target, belowHeader);
    return true;
  }

  /// The row a quote of [post] goes to: the nearest, in full if it can be,
  /// unfolding what it's in. Null if it isn't in this list at all.
  ThreadRow? _quotedRow(int post) {
    final int row = _nearestRow(post);
    final ThreadRow? nearest = row >= 0 ? rows[row] : null;
    if (nearest == null || nearest.isPreview) {
      return _rowsWithoutFolds()
              .where((ThreadRow r) => r.post.no == post && !r.isPreview)
              .firstOrNull ??
          nearest;
    }
    return nearest;
  }

  /// A tap on a quote, or on the preview of the post a new reply answers
  /// ([ThreadRow.isContext]): the post shows in a card over the list, or, as chosen
  /// in Settings, the list goes to it, with a button back.
  bool _onTapQuote(int post) {
    if (_settings.quotesJumpToPost.value) {
      return _jumpToQuoted(post);
    }
    showQuotedPost(
      context,
      post: post,
      thread: thread,
      jump: QuoteJump(
        canGo: (int post) => _quotedRow(post) != null,
        go: _jumpToQuoted,
      ),
    );
    return true;
  }

  /// Goes to the post a quote names, keeping where the reader was to go back
  /// to: the first place, if they follow several quotes.
  bool _jumpToQuoted(int post) {
    final ThreadRow? target = _quotedRow(post);
    if (target == null) {
      return false;
    }
    final RowPosition? here = _positionAtLine();
    if (_backTo == null && here != null && here.index < rows.length) {
      final ThreadRow row = rows[here.index];
      if (row.path != target.path) {
        setState(() => _backTo = (row: row, edge: here.itemLeadingEdge));
      }
    }
    _draggedSinceJump = false;
    _goToRow(target, belowHeader);
    return true;
  }

  /// Back to where the reader was before following quotes.
  void _goBack() {
    final ({ThreadRow row, double edge})? back = _backTo;
    if (back == null) {
      return;
    }
    setState(() => _backTo = null);
    _goToRow(back.row, back.edge);
  }

  /// The row at the line just below the header, where a jump puts a row; -1
  /// if nothing is laid out. Told only when another row gets there, rather
  /// than on every scrolled frame as the list's positions are.
  final ValueNotifier<int> rowAtLine = ValueNotifier<int>(-1);

  void _onPositionsChanged() {
    rowAtLine.value = _positionAtLine()?.index ?? -1;
    _forgetBackIfThere();
    if (_isCheckingNewPosts || _isAutoScrolling || !isListSettled) {
      return;
    }
    // Positions can update mid-layout; setState must wait for the frame.
    _isCheckingNewPosts = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _isCheckingNewPosts = false;
      if (mounted) {
        _checkNewPosts();
      }
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  /// Scrolled back by hand to where the quotes started, the button back isn't
  /// needed anymore.
  void _forgetBackIfThere() {
    final ({ThreadRow row, double edge})? back = _backTo;
    final int line = rowAtLine.value;
    if (back == null ||
        !_draggedSinceJump ||
        line < 0 ||
        line >= rows.length ||
        rows[line].path != back.row.path) {
      return;
    }
    _backTo = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        setState(() {});
      }
    });
  }

  /// The list has been told where it's staying, if anywhere else: what's on
  /// screen once it's there is where the reader is. Until then, the list still
  /// says what was on screen before, such as the top of the thread when it
  /// opens at the post last read, which isn't being read.
  void settleList() {
    afterListMoved(() {
      isListSettled = true;
      _checkNewPosts();
    });
  }

  /// A new post counts as seen once it's on screen, unless it's hidden or
  /// only a preview; a folded one by its header.
  void _checkNewPosts() {
    if (_isAutoScrolling || !isListSettled) {
      return;
    }
    final Set<int> unseen = unseenPosts;
    final Set<int> seen = <int>{
      if (unseen.isNotEmpty)
        for (final RowPosition position in visiblePositions())
          if (position.index < rows.length &&
              !rows[position.index].hidden &&
              !rows[position.index].isPreview &&
              unseen.contains(rows[position.index].post.no) &&
              position.itemTrailingEdge > belowHeader)
            rows[position.index].post.no,
    };
    if (seen.isEmpty) {
      return;
    }
    _seenToMark.addAll(seen);
    // Marked at once, then at most every [_markEvery] while reading on.
    if (_markTimer?.isActive ?? false) {
      return;
    }
    _markSeen();
    _markTimer = Timer(_markEvery, () {
      if (mounted) {
        _markSeen();
      }
    });
  }

  /// Marks what's been seen since it was last done. Laying the thread out
  /// again only matters if some row counts unread posts folded away, hidden
  /// or previewed under it: what's in full on screen doesn't change.
  void _markSeen() {
    if (_seenToMark.isEmpty) {
      return;
    }
    final Set<int> seen = Set<int>.of(_seenToMark);
    _seenToMark.clear();
    _watched.markPostsSeen(thread.number, seen);
    if (rows.any((ThreadRow row) => row.newReplies > 0)) {
      setState(rebuildRows);
    } else {
      // The count of what's left to read.
      setState(() {});
    }
  }

  List<ThreadRow> _rowsWithoutFolds() {
    final Set<String> folded = Set<String>.of(collapsedRows);
    collapsedRows.clear();
    final List<ThreadRow> open = buildRows();
    collapsedRows.addAll(folded);
    return open;
  }

  /// Scrolls to [row] by itself, to [alignment] on the screen or as near as the
  /// ends of the list allow.
  ///
  /// A row near the end can't reach the top of the screen, and only the list
  /// knows, once it's on its way: see [_checkAim].
  void scrollToRow(int row, {required double alignment}) {
    if (!rowList.isAttached || rows.isEmpty) {
      return;
    }
    final RowPosition? shown = rowList.positions.value
        .where((RowPosition position) => position.index == row)
        .firstOrNull;
    _aim = (
      row: row,
      alignment: alignment,
      distance: shown == null ? null : shown.itemLeadingEdge - alignment,
    );
    _driveTo(row, alignment);
  }

  /// The scroll is over when the list says so, which it also does if the reader
  /// stops it; the timer is only in case it never does.
  void _driveTo(int row, double alignment) {
    const Duration duration = Duration(milliseconds: 200);
    if (!rowList.isAttached) {
      return;
    }
    final int drive = ++_drive;
    _isAutoScrolling = true;
    _autoScrollTimer?.cancel();
    _autoScrollTimer = Timer(const Duration(seconds: 10), _endAutoScroll);
    rowList
        .scrollTo(
          index: row,
          alignment: alignment,
          duration: duration,
          curve: Curves.easeInOut,
        )
        .then((_) {
          // Once the positions have caught up with where it ended; not if
          // another scroll has taken over since.
          afterListMoved(() {
            if (drive == _drive) {
              _autoScrollTimer?.cancel();
              _endAutoScroll();
            }
          });
        });
  }

  void _endAutoScroll() {
    _isAutoScrolling = false;
    if (mounted) {
      _checkNewPosts();
      onAutoScrollEnded();
    }
  }

  /// Whether the scroll under way can get where it's going, now the list knows
  /// its ends, on its first step. If not, it starts over aiming for as far as it
  /// can go, to slow down into place instead of being cut off at speed. To a row
  /// that isn't laid out, the list fades to another list, not yet showing, which
  /// is at 0 with the row in place, and moving up to that.
  void _checkAim(ScrollMetrics position, double value) {
    final _Aim? aim = _aim;
    if (aim == null) {
      return;
    }
    final double? distance = aim.distance;
    final double beyond;
    if (distance != null) {
      final double destination =
          position.pixels + distance * position.viewportDimension;
      beyond = destination > position.maxScrollExtent
          ? destination - position.maxScrollExtent
          : destination < position.minScrollExtent
          ? destination - position.minScrollExtent
          : 0;
    } else if (value > position.pixels &&
        position.pixels < position.maxScrollExtent &&
        position.maxScrollExtent < 0) {
      beyond = -position.maxScrollExtent;
    } else {
      return;
    }
    _aim = null;
    if (beyond == 0) {
      return;
    }
    final double alignment =
        aim.alignment + beyond / position.viewportDimension;
    // Not in the middle of the list's step.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _driveTo(aim.row, alignment);
      }
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  /// Scrolls to [post], or the nearest row shown of it.
  void showPost(int post) {
    final int target = _nearestRow(post);
    if (target < 0) {
      return;
    }
    scrollToRow(target, alignment: belowHeader);
  }

  /// Goes to the post [to], which the media viewer opened from [from] was left
  /// on. What was [viewed] there counts as read and, further down the thread,
  /// so does all that was skipped on the way, text too, as when scrubbing past
  /// it: it would stay unread above otherwise.
  void _onViewerClosed(ThreadRow from, int to, Set<int> viewed) {
    _watched.markPostsSeen(thread.number, viewed);
    final int? start = _rowByPath[from.path];
    final int end = _nearestRow(to);
    if (start != null && end > start) {
      markRowsSeen(start, end);
    }
    setState(rebuildRows);
    // Not when it's back where it was opened: scrolling now would also move
    // the media zooming back into its post.
    if (to != from.post.no) {
      showPost(to);
    }
  }

  /// The rows for [posts] in the chosen layout, with what's folded. [parts]
  /// and [opReplyCount] are as in [buildNestedRows].
  List<ThreadRow> layOutRows(
    List<Post> posts, {
    Map<int, int> parts = const <int, int>{},
    int opReplyCount = 0,
  }) {
    final Set<int> hidden = <int>{
      for (final int post in hiddenReasons.keys)
        if (!revealedPosts.contains(post)) post,
    };
    return layout == ThreadLayout.flat
        ? buildFlatRows(
            posts,
            replyCounts: thread.replyCounts,
            collapsed: collapsedRows,
            hidden: hidden,
            positions: thread.places,
          )
        : buildNestedRows(
            posts,
            children: thread.replies,
            collapsed: collapsedRows,
            hidden: hidden,
            primaryParents: primaryParents,
            unseen: unseenPosts,
            parts: parts,
            opReplyCount: opReplyCount,
            positions: thread.places,
          );
  }

  /// The list of [rows]. Replies at its top level answer [rootPost], the post
  /// the list is about; the opening post if not said. After following quotes,
  /// a button over it goes back, unless not [showsBack], as when something
  /// else is in its place.
  Widget buildRowList({int? rootPost, bool showsBack = true}) {
    final ({ThreadRow row, double edge})? back = _backTo;
    return Stack(
      fit: StackFit.expand,
      children: [
        NotificationListener<ScrollStartNotification>(
          onNotification: (ScrollStartNotification notification) {
            if (notification.depth == 0 && notification.dragDetails != null) {
              _draggedSinceJump = true;
            }
            return false;
          },
          child: _rowList(rootPost),
        ),
        if (back != null && showsBack)
          Positioned(
            // In the column the posts keep to, in a wide window; across from
            // the button to the next unread post.
            left: readableInset(MediaQuery.sizeOf(context).width) + 16,
            bottom: MediaQuery.paddingOf(context).bottom + 16,
            child: _BackButton(
              label: thread.labelOf(back.row.post.no),
              onPressed: _goBack,
            ),
          ),
      ],
    );
  }

  Widget _rowList(int? rootPost) {
    final bool isFlat = layout == ThreadLayout.flat;

    // In a wide window, the posts keep to a readable column in the middle;
    // the sides still scroll the thread.
    final double side = readableInset(MediaQuery.sizeOf(context).width);
    final double end = MediaQuery.paddingOf(context).bottom + 8;
    return PullToRefresh(
      onRefresh: onPulled,
      fromBottom: true,
      child: RowScrollbar(
        rowCount: rows.length,
        controller: rowList,
        endPadding: end,
        onScrubbed: markRowsSeen,
        marks: _marks,
        child: RowList.builder(
          padding: EdgeInsets.only(left: side, right: side, bottom: end),
          itemCount: rows.length,
          controller: rowList,
          physics: _StopsAtEndsWhenDriven(
            // A thread shorter than the screen can still be pulled to refresh.
            parent: PullToRefresh.pullPhysics,
            isDriven: () => _isAutoScrolling,
            onDrivenStep: _checkAim,
          ),
          itemBuilder: (context, index) {
            final ThreadRow row = rows[index];
            final Post post = row.post;

            return Padding(
              // Folding moves posts to other positions; don't let one take over
              // another's state.
              key: ValueKey<String>(row.path),
              padding: EdgeInsets.only(
                top: index == 0 ? MediaQuery.paddingOf(context).top + 8 : 0,
              ),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 400),
                curve: Curves.easeOut,
                color: row.path == _highlightedRow
                    ? context.accent.withValues(alpha: 0.16)
                    : _searchMatches?.contains(post.no) ?? false
                    ? _found.withValues(alpha: 0.13)
                    : _searchRelated.contains(post.no)
                    ? _found.withValues(alpha: 0.06)
                    : context.accent.withValues(
                        alpha: _newThisVisit.contains(post.no) ? 0.07 : 0,
                      ),
                child: ThreadBranch(
                  ancestors: row.ancestors,
                  previousDepth: index == 0
                      ? null
                      : rows[index - 1].ancestors.length,
                  child: ThreadPagePost(
                    thread: thread,
                    post: post,
                    mediaOrder: _listedPosts,
                    replyCount: row.replyCount,
                    // The opening post's replies are the rest of the thread, not
                    // a branch to fold: its count still opens them on their own.
                    onToggleFold: row.isContext
                        ? () => _onTapQuote(post.no)
                        : row.postIndex == 0
                        ? null
                        : row.isPreview
                        ? () => _showInFullHere(row)
                        : () => _toggleRow(row.path),
                    folded: row.collapsed,
                    isPreview: row.isPreview,
                    hiddenBecause: row.hidden ? hiddenReasons[post.no] : null,
                    onReveal: () => _reveal(row),
                    revealedBecause: revealedPosts.contains(post.no)
                        ? hiddenReasons[post.no]
                        : null,
                    onHideAgain: () => _hideAgain(row),
                    countOpensReplies: isFlat,
                    newReplies: row.newReplies,
                    onTapQuote: _onTapQuote,
                    // The top level answers the post the list is about. Flat, no
                    // post is under another, so none of its quotes stands out.
                    repliedTo: isFlat
                        ? null
                        : row.ancestors.isNotEmpty
                        ? row.ancestors.last
                        : rootPost ?? thread.posts.firstOrNull?.no,
                    onViewerClosed: (int to, Set<int> viewed) =>
                        _onViewerClosed(row, to, viewed),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  @override
  void dispose() {
    _settings.removeListener(_onHidingMaybeChanged);
    _watched.removeListener(_onHidingMaybeChanged);
    _watched.removeListener(_updateMarks);
    _marks.dispose();
    _highlightTimer?.cancel();
    _autoScrollTimer?.cancel();
    _markTimer?.cancel();
    if (_seenToMark.isNotEmpty) {
      // Not while the page is being taken down: that tells other pages.
      final WatchedPostsProvider watched = _watched;
      final int number = thread.number;
      final Set<int> seen = Set<int>.of(_seenToMark);
      scheduleMicrotask(() => watched.markPostsSeen(number, seen));
    }
    rowList.positions.removeListener(_onPositionsChanged);
    rowAtLine.dispose();
    rowList.dispose();
    super.dispose();
  }
}

/// Floats over the list after following quotes: back to where the reader was.
class _BackButton extends StatelessWidget {
  const _BackButton({required this.label, required this.onPressed});

  /// The post it goes back to, like "#38".
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Back to where you were, at $label',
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
                CupertinoIcons.arrow_uturn_left,
                size: 15,
                color: context.accent,
              ),
              const SizedBox(width: 6),
              Text(
                'Back to $label',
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

/// The tint of what a search found, as the scrollbar marks it.
const Color _found = Color(0xFFFFD60A);

/// Stops at the ends of the list while it scrolls by itself, in case it's still
/// told to go past them, and tells of each step. What the reader does still
/// bounces.
class _StopsAtEndsWhenDriven extends ScrollPhysics {
  const _StopsAtEndsWhenDriven({
    required this.isDriven,
    required this.onDrivenStep,
    super.parent,
  });

  final bool Function() isDriven;
  final void Function(ScrollMetrics position, double value) onDrivenStep;

  @override
  _StopsAtEndsWhenDriven applyTo(ScrollPhysics? ancestor) =>
      _StopsAtEndsWhenDriven(
        isDriven: isDriven,
        onDrivenStep: onDrivenStep,
        parent: buildParent(ancestor),
      );

  @override
  double applyBoundaryConditions(ScrollMetrics position, double value) {
    if (!isDriven()) {
      return super.applyBoundaryConditions(position, value);
    }
    onDrivenStep(position, value);
    return const ClampingScrollPhysics().applyBoundaryConditions(
      position,
      value,
    );
  }
}

/// Where [ThreadRowsList.goToNextUnread] goes: [row], at [index] in the rows
/// if it's on show, and whether that's [above] the top of the screen.
typedef _NextUnread = ({ThreadRow row, int? index, bool above});

/// Where [ThreadRowsList.scrollToRow] is going: the row, and where on the
/// screen, and how far off it was there when it started, if it was on screen.
typedef _Aim = ({int row, double alignment, double? distance});
