import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter_chan/chan/post.dart';
import 'package:flutter_chan/history/thread_store.dart';
import 'package:flutter_chan/history/watched_posts_model.dart';
import 'package:flutter_chan/offline/offline_threads.dart';
import 'package:flutter_chan/saved/download_folder.dart';
import 'package:flutter_chan/settings/settings_model.dart';
import 'package:flutter_chan/thread/media_viewer_route.dart';
import 'package:flutter_chan/thread/post_hiding.dart';
import 'package:flutter_chan/thread/thread_gallery_page.dart';
import 'package:flutter_chan/ui/colors.dart';
import 'package:flutter_chan/ui/dash_scaffold.dart';
import 'package:flutter_chan/ui/empty_state.dart';
import 'package:flutter_chan/ui/open.dart';
import 'package:flutter_chan/ui/pills.dart';
import 'package:provider/provider.dart';

/// The images and videos of every thread saved for offline, thread by
/// thread, in the order they're listed in.
class OfflineGalleryPage extends StatefulWidget {
  const OfflineGalleryPage({super.key});

  @override
  State<OfflineGalleryPage> createState() => _OfflineGalleryPageState();
}

class _OfflineGalleryPageState extends State<OfflineGalleryPage> {
  MediaFilter _filter = MediaFilter.all;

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
    final memory = watched.threadMemory(thread.no);
    final Map<int, String> hidden = PostHiding(
      filters: settings.postFilters,
      posts: memory?.hiddenPosts ?? const <int>{},
      ids: memory?.hiddenIds ?? const <String>{},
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

  /// Swiping in the viewer stays within the thread, and within what's shown
  /// of it here.
  void _open(OfflineThread thread, List<Post> shown, int index) {
    // Over the whole window, even from a pane beside another.
    Navigator.of(context, rootNavigator: true).push<int>(
      ThreadMediaViewerRoute(
        mediaPosts: shown,
        initialIndex: index,
        threadFolder: threadFolderName(thread.no, thread.toPost().title),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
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

    return DashScaffold(
      title: 'Offline gallery',
      subtitle: images + videos == 0
          ? null
          : describeMedia(images: images, videos: videos),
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
        for (final (OfflineThread thread, List<Post> media) in sections)
          ..._section(thread, [
            for (final Post post in media)
              if (filter.shows(isVideo: post.isVideo)) post,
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

  List<Widget> _section(
    OfflineThread thread,
    List<Post> shown,
    GalleryGrid grid,
  ) => [
    if (shown.isNotEmpty) ...[
      SliverToBoxAdapter(
        key: ValueKey<String>('title ${thread.key}'),
        child: _ThreadTitle(thread: thread, count: shown.length),
      ),
      SliverPadding(
        key: ValueKey<String>('media ${thread.key}'),
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
        sliver: SliverGrid.builder(
          itemCount: shown.length,
          gridDelegate: grid.delegate,
          itemBuilder: (context, index) => GalleryTile(
            key: ValueKey<int>(shown[index].no),
            post: shown[index],
            decodeWidth: grid.decodeWidth,
            onTap: () => _open(thread, shown, index),
          ),
        ),
      ),
    ],
  ];
}

/// A thread's title over its images and videos, which opens it.
class _ThreadTitle extends StatelessWidget {
  const _ThreadTitle({required this.thread, required this.count});

  final OfflineThread thread;
  final int count;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => openThread(context, thread.toPost()),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
          child: Row(
            children: [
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
                style: TextStyle(
                  fontSize: 13,
                  color: DashColors.muted(context),
                ),
              ),
              const SizedBox(width: 4),
              Icon(
                CupertinoIcons.chevron_right,
                size: 13,
                color: DashColors.muted(context),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
