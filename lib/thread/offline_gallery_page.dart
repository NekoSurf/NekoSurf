import 'dart:async';
import 'dart:math';

import 'package:flutter/cupertino.dart';
import 'package:flutter_chan/chan/post.dart';
import 'package:flutter_chan/history/thread_store.dart';
import 'package:flutter_chan/history/watched_posts_model.dart';
import 'package:flutter_chan/offline/offline_threads.dart';
import 'package:flutter_chan/saved/download_folder.dart';
import 'package:flutter_chan/settings/settings_model.dart';
import 'package:flutter_chan/thread/gallery_selection.dart';
import 'package:flutter_chan/thread/media_viewer_route.dart';
import 'package:flutter_chan/thread/post_hiding.dart';
import 'package:flutter_chan/thread/thread_gallery_page.dart';
import 'package:flutter_chan/ui/colors.dart';
import 'package:flutter_chan/ui/dash_header.dart';
import 'package:flutter_chan/ui/dash_scaffold.dart';
import 'package:flutter_chan/ui/empty_state.dart';
import 'package:flutter_chan/ui/open.dart';
import 'package:flutter_chan/ui/pills.dart';
import 'package:provider/provider.dart';

/// The images and videos of every thread saved for offline, thread by
/// thread, in the order they're listed in, or all mixed up. Tapping a
/// thread's title folds its files away, or shows them again.
class OfflineGalleryPage extends StatefulWidget {
  const OfflineGalleryPage({super.key});

  @override
  State<OfflineGalleryPage> createState() => _OfflineGalleryPageState();
}

class _OfflineGalleryPageState extends State<OfflineGalleryPage> {
  MediaFilter _filter = MediaFilter.all;
  final GallerySelection _selection = GallerySelection();

  @override
  void dispose() {
    _selection.dispose();
    super.dispose();
  }

  /// The threads folded away, by key: kept while the app runs, so the
  /// gallery opens again as it was left.
  static final Set<String> _folded = <String>{};

  void _fold(String key) => setState(() {
    if (!_folded.remove(key)) {
      _folded.add(key);
    }
  });

  /// Shuffled, what the order is made from, so it stays the same as more
  /// threads are read; null for thread by thread. Kept as [_folded] is.
  static int? _shuffle;

  /// [sections]' files in one list, in the order [seed] gives.
  static List<(OfflineThread, Post)> _shuffled(
    List<(OfflineThread, List<Post>)> sections,
    MediaFilter filter,
    int seed,
  ) {
    final List<(int, OfflineThread, Post)> files = [
      for (final (OfflineThread thread, List<Post> media) in sections)
        for (final Post post in media)
          if (filter.shows(isVideo: post.isVideo))
            (Object.hash(seed, thread.key, post.no), thread, post),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    return [
      for (final (_, OfflineThread thread, Post post) in files) (thread, post),
    ];
  }

  /// What each thread's kept text says is in it, by the thread's key, with
  /// the save it was read for: it's read again once that's another.
  final Map<String, (OfflineThread, List<Post>)> _posts =
      <String, (OfflineThread, List<Post>)>{};
  bool _reading = false;

  /// What [_mediaOf] found in each thread, as a build may only show how far
  /// a save is, many times over; let go of once what's hidden changes.
  final Map<String, (List<Post>, List<Post>)> _media =
      <String, (List<Post>, List<Post>)>{};
  List<PostFilter>? _filters;
  int? _hidingChanges;

  /// Reads the text of the threads whose save is new, one after another, each
  /// showing as it's there.
  Future<void> _read(OfflineThreads offline, SettingsProvider settings) async {
    if (_reading) {
      return;
    }
    _reading = true;
    try {
      // Looked for anew after each, as saves go on meanwhile.
      while (mounted) {
        final OfflineThread? next = _shownOf(
          offline,
          settings,
        ).where((t) => !identical(_posts[t.key]?.$1, t)).firstOrNull;
        if (next == null) {
          return;
        }
        final ThreadCopy? copy = await ThreadStore.instance.read(
          next.board,
          next.no,
        );
        if (mounted) {
          setState(
            () => _posts[next.key] = (next, copy?.posts ?? const <Post>[]),
          );
        }
      }
    } finally {
      _reading = false;
    }
  }

  static Iterable<OfflineThread> _shownOf(
    OfflineThreads offline,
    SettingsProvider settings,
  ) => offline.threads.where((t) => !settings.hidesBoard(t.board));

  /// The files of [thread] that are on the phone, without those of posts
  /// hidden in it.
  List<Post> _mediaOf(
    OfflineThread thread,
    OfflineThreads offline,
    SettingsProvider settings,
    WatchedPostsProvider watched,
  ) {
    final List<Post> posts = _posts[thread.key]?.$2 ?? const <Post>[];
    if (!identical(_filters, settings.postFilters) ||
        _hidingChanges != watched.hidingChanges) {
      _media.clear();
      _filters = settings.postFilters;
      _hidingChanges = watched.hidingChanges;
    }
    final (List<Post>, List<Post>)? found = _media[thread.key];
    if (found != null && identical(found.$1, posts)) {
      return found.$2;
    }
    final Map<int, String> hidden = PostHiding.of(
      watched.threadMemory(thread.no),
      filters: settings.postFilters,
    ).reasonsIn(posts);
    final List<Post> media = <Post>[
      for (final Post post in posts)
        if (post.hasFile &&
            !hidden.containsKey(post.no) &&
            offline.fileFor(post.fileUrl) != null)
          post,
    ];
    _media[thread.key] = (posts, media);
    return media;
  }

  /// The folder of the thread each post in [files] is from.
  static String Function(Post post) _folderIn(
    Iterable<(OfflineThread, Post)> files,
  ) {
    final Map<Post, OfflineThread> threadOf = _threadsOf(files);
    return (Post post) =>
        threadFolderName(threadOf[post]!.no, threadOf[post]!.toPost().title);
  }

  static Map<Post, OfflineThread> _threadsOf(
    Iterable<(OfflineThread, Post)> files,
  ) => Map<Post, OfflineThread>.identity()
    ..addEntries([
      for (final (OfflineThread thread, Post post) in files)
        MapEntry(post, thread),
    ]);

  /// Swiping in the viewer stays within [files]: what's shown of a thread
  /// here, or of all of them when shuffled.
  void _open(List<(OfflineThread, Post)> files, int index) {
    final Map<Post, OfflineThread> threadOf = _threadsOf(files);
    // Over the whole window, even from a pane beside another.
    Navigator.of(context, rootNavigator: true).push<int>(
      ThreadMediaViewerRoute(
        mediaPosts: [for (final (_, Post post) in files) post],
        initialIndex: index,
        threadFolder: _folderIn(files),
        onShowInThread: (Post post) =>
            openThread(context, threadOf[post]!.toPost(), atPost: post.no),
      ),
    );
  }

  @override
  Widget build(BuildContext context) =>
      ListenableBuilder(listenable: _selection, builder: _page);

  Widget _page(BuildContext context, Widget? _) {
    final OfflineThreads offline = context.watch<OfflineThreads>();
    final SettingsProvider settings = context.watch<SettingsProvider>();
    final WatchedPostsProvider watched = context.watch<WatchedPostsProvider>();
    final List<OfflineThread> threads = _shownOf(offline, settings).toList();
    final bool reading = threads.any((t) => !_posts.containsKey(t.key));
    if (threads.any((t) => !identical(_posts[t.key]?.$1, t))) {
      unawaited(_read(offline, settings));
    }

    final List<(OfflineThread, List<Post>)> sections = [
      for (final OfflineThread thread in threads)
        (thread, _mediaOf(thread, offline, settings, watched)),
    ];
    final Iterable<Post> all = sections.expand((section) => section.$2);
    final int videos = all.where((post) => post.isVideo).length;
    final int images = all.length - videos;
    // With only one kind, there's nothing to choose between.
    final bool both = images > 0 && videos > 0;
    final MediaFilter filter = both ? _filter : MediaFilter.all;
    final GalleryGrid grid = GalleryGrid.of(context);
    final List<String> shownKeys = [
      for (final (OfflineThread thread, List<Post> media) in sections)
        if (media.any((post) => filter.shows(isVideo: post.isVideo)))
          thread.key,
    ];
    final bool allFolded = shownKeys.every(_folded.contains);
    // A single file has no order.
    final int? seed = all.length > 1 ? _shuffle : null;
    final List<(OfflineThread, Post)> shuffled = seed == null
        ? const []
        : _shuffled(sections, filter, seed);

    return DashScaffold(
      title: _selection.selecting ? _selection.title : 'Offline gallery',
      subtitle: _selection.selecting
          ? _selection.subtitle
          : images + videos == 0
          ? null
          : describeMedia(images: images, videos: videos),
      actions: _selection.selecting
          ? _selectingActions(context, sections, filter, shuffled)
          : [
              if (all.isNotEmpty) SelectButton(selection: _selection),
              // Shuffled, there are no threads to fold.
              if (seed == null && shownKeys.length > 1)
                DashIconButton(
                  label: allFolded ? 'Unfold all' : 'Fold all',
                  icon: Icon(
                    allFolded
                        ? CupertinoIcons.rectangle_expand_vertical
                        : CupertinoIcons.rectangle_compress_vertical,
                    size: 20,
                  ),
                  onPressed: () => setState(() {
                    if (allFolded) {
                      _folded.removeAll(shownKeys);
                    } else {
                      _folded.addAll(shownKeys);
                    }
                  }),
                ),
              // At the end, so it's in the same place to go back.
              if (all.length > 1)
                DashIconButton(
                  label: seed == null ? 'Shuffle' : 'Show by thread',
                  icon: Icon(
                    CupertinoIcons.shuffle,
                    size: 20,
                    color: seed == null ? null : context.accent,
                  ),
                  onPressed: () => setState(
                    () => _shuffle = seed == null
                        ? Random().nextInt(1 << 32)
                        : null,
                  ),
                ),
            ],
      slivers: [
        if (both)
          SliverToBoxAdapter(
            child: MediaFilterPills(
              filter: filter,
              images: images,
              videos: videos,
              sidePadding: 8,
              onChanged: (MediaFilter filter) =>
                  setState(() => _filter = filter),
            ),
          ),
        if (seed != null)
          SliverPadding(
            key: const ValueKey<String>('shuffled'),
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 12),
            sliver: _grid(shuffled, grid),
          )
        else
          for (final (OfflineThread thread, List<Post> media) in sections)
            ..._section(thread, [
              for (final Post post in media)
                if (filter.shows(isVideo: post.isVideo)) (thread, post),
            ], grid),
        if (reading)
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CupertinoActivityIndicator()),
            ),
          )
        else if (images + videos == 0)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: DashEmptyState(
              icon: CupertinoIcons.photo_on_rectangle,
              title: 'No images or videos',
              message:
                  'The images and videos of the threads you save for offline '
                  'show here.',
            ),
          ),
      ],
    );
  }

  /// Select all picks what's shown: not the files of threads folded away.
  List<Widget> _selectingActions(
    BuildContext context,
    List<(OfflineThread, List<Post>)> sections,
    MediaFilter filter,
    List<(OfflineThread, Post)> shuffled,
  ) {
    final List<(OfflineThread, Post)> files = shuffled.isNotEmpty
        ? [
            ...shuffled,
            // Picked before only images or only videos were shown.
            for (final (OfflineThread thread, List<Post> media) in sections)
              for (final Post post in media)
                if (!filter.shows(isVideo: post.isVideo)) (thread, post),
          ]
        : [
            for (final (OfflineThread thread, List<Post> media) in sections)
              for (final Post post in media) (thread, post),
          ];
    return _selection.actions(
      context,
      files: [for (final (_, Post post) in files) post],
      shown: [
        for (final (OfflineThread thread, Post post) in files)
          if (filter.shows(isVideo: post.isVideo) &&
              (shuffled.isNotEmpty || !_folded.contains(thread.key)))
            post,
      ],
      threadFolder: _folderIn(files),
    );
  }

  List<Widget> _section(
    OfflineThread thread,
    List<(OfflineThread, Post)> shown,
    GalleryGrid grid,
  ) => [
    if (shown.isNotEmpty) ...[
      SliverToBoxAdapter(
        key: ValueKey<String>('title ${thread.key}'),
        child: _ThreadTitle(
          thread: thread,
          count: shown.length,
          folded: _folded.contains(thread.key),
          onFold: () => _fold(thread.key),
        ),
      ),
      if (!_folded.contains(thread.key))
        SliverPadding(
          key: ValueKey<String>('media ${thread.key}'),
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
          sliver: _grid(shown, grid),
        ),
    ],
  ];

  Widget _grid(List<(OfflineThread, Post)> files, GalleryGrid grid) =>
      SliverGrid.builder(
        itemCount: files.length,
        gridDelegate: grid.delegate,
        itemBuilder: (context, index) => GalleryTile(
          key: ValueKey<int>(files[index].$2.no),
          post: files[index].$2,
          decodeWidth: grid.decodeWidth,
          selection: _selection,
          onOpen: () => _open(files, index),
        ),
      );
}

/// A thread's title over its images and videos: tapping it folds them away
/// or shows them again, and the arrow at the end opens the thread.
class _ThreadTitle extends StatelessWidget {
  const _ThreadTitle({
    required this.thread,
    required this.count,
    required this.folded,
    required this.onFold,
  });

  final OfflineThread thread;
  final int count;
  final bool folded;
  final VoidCallback onFold;

  @override
  Widget build(BuildContext context) {
    final Color muted = DashColors.muted(context);
    return Row(
      children: [
        Expanded(
          child: Semantics(
            button: true,
            expanded: !folded,
            onTapHint: folded ? 'Show files' : 'Fold away',
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onFold,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 12, 4, 8),
                child: Row(
                  children: [
                    AnimatedRotation(
                      turns: folded ? -0.25 : 0,
                      duration: const Duration(milliseconds: 150),
                      child: Icon(
                        CupertinoIcons.chevron_down,
                        size: 13,
                        color: muted,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '/${thread.board}/',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: boardTextColor(context, thread.board),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        thread.headline,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: DashColors.text(context),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '$count',
                      style: TextStyle(fontSize: 13, color: muted),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        Semantics(
          button: true,
          label: 'Open thread',
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => openThread(context, thread.toPost()),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 12, 12, 8),
              child: Icon(
                CupertinoIcons.arrow_up_right_square,
                size: 18,
                color: muted,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
