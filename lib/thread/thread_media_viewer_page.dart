import 'package:flutter/cupertino.dart';
import 'package:flutter_chan/chan/post.dart';
import 'package:flutter_chan/media/image_cache.dart';
import 'package:flutter_chan/media/media_video.dart';
import 'package:flutter_chan/media/reverse_image_search.dart';
import 'package:flutter_chan/media/shared_media_viewer.dart';
import 'package:flutter_chan/media/spoiler_cover.dart';
import 'package:flutter_chan/saved/media_tasks.dart';
import 'package:flutter_chan/saved/photos_record.dart';
import 'package:flutter_chan/saved/post_media_actions.dart';
import 'package:flutter_chan/saved/saved_attachments_model.dart';
import 'package:flutter_chan/settings/settings_model.dart';
import 'package:provider/provider.dart';

class ThreadMediaViewerPage extends StatefulWidget {
  const ThreadMediaViewerPage({
    super.key,
    required this.mediaPosts,
    required this.initialIndex,
    required this.currentPost,
    this.threadFolder,
    this.onShowInThread,
  });

  final List<Post> mediaPosts;
  final int initialIndex;

  /// The folder of a post's thread, for Save to Photos with a folder per
  /// thread.
  final String Function(Post post)? threadFolder;

  /// Given, a button closes the viewer and shows the post on screen in its
  /// thread: from a gallery, which doesn't show it.
  final ValueChanged<Post>? onShowInThread;

  /// Told which post is on screen, as the route returns it when closed.
  final ValueNotifier<int?> currentPost;

  @override
  State<ThreadMediaViewerPage> createState() => _ThreadMediaViewerPageState();
}

class _ThreadMediaViewerPageState extends State<ThreadMediaViewerPage> {
  late int _currentIndex = widget.initialIndex;

  // Each upload is on its own, by its `tim`, so several can be under way at
  // once; saving is in SavedAttachmentsProvider.
  final MediaTasks _removals = MediaTasks();
  final MediaTasks _toPhotos = MediaTasks();
  final MediaTasks _shares = MediaTasks();

  @override
  void initState() {
    super.initState();
    widget.currentPost.value = _currentPost.no;
    for (final MediaTasks tasks in [_removals, _toPhotos, _shares]) {
      tasks.addListener(_rebuild);
    }
  }

  void _rebuild() => setState(() {});

  @override
  void dispose() {
    _removals.dispose();
    _toPhotos.dispose();
    _shares.dispose();
    super.dispose();
  }

  Post get _currentPost => widget.mediaPosts[_currentIndex];

  // The boards of the posts, which may each be covered as NSFW.
  late final List<String> _boards = <String>{
    for (final Post post in widget.mediaPosts) post.board,
  }.toList();

  List<SharedMediaViewerItem>? _items;
  String? _itemsCovered;

  /// The posts as the viewer shows them, with the uploads on the boards in
  /// [covered] (joined by spaces) covered as NSFW. Made again only when
  /// those change: built on every swipe, every save or share update, made
  /// an item and two images for each post in the thread each time.
  List<SharedMediaViewerItem> _itemsCoveringOn(String covered) {
    final List<SharedMediaViewerItem>? made = _items;
    if (made != null && covered == _itemsCovered) {
      return made;
    }
    final Set<String> boards = covered.split(' ').toSet();
    _itemsCovered = covered;
    return _items = widget.mediaPosts
        .map((Post post) {
          return SharedMediaViewerItem(
            // By its board too: the offline gallery's can be from several.
            id: '${post.board}/${post.no}',
            name: post.posterFileName,
            source: post.fileUrl,
            isVideo: post.isVideo,
            imageProvider: fullImage(post.fileUrl),
            thumbnail: thumbnailImage(post.thumbnailUrl),
            width: post.w,
            height: post.h,
            fileSize: post.fsize,
            spoilerUpload:
                post.spoilerUpload ??
                (boards.contains(post.board) ? post.tim : null),
            coverLabel: coverLabel(post),
          );
        })
        .toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final SavedAttachmentsProvider saved = context
        .watch<SavedAttachmentsProvider>();
    final Post post = _currentPost;
    final String key = post.uploadId;
    final bool inPhotos =
        context.watch<PhotosRecord?>()?.contains(key) ?? false;

    // As coveredUpload says, once for them all.
    final String covered = context.select<SettingsProvider, String>(
      (SettingsProvider settings) => settings.blurNsfwImages.value
          ? _boards.where(settings.isNsfwBoard).join(' ')
          : '',
    );

    return SharedMediaViewer(
      items: _itemsCoveringOn(covered),
      index: _currentIndex,
      savesData: context.watch<SettingsProvider>().dataSaver.value,
      onClose: () => Navigator.of(context).pop(post.no),
      onIndexChanged: (int index) {
        if (index == _currentIndex) {
          return;
        }
        setState(() {
          _currentIndex = index;
        });
        widget.currentPost.value = _currentPost.no;
      },
      actions: [
        if (saved.contains(key))
          SharedMediaViewerAction(
            icon: CupertinoIcons.trash,
            label: 'Remove from Saved',
            onPressed: (_) =>
                removeSavedPostMedia(context, post, tasks: _removals),
            isBusy: _removals.isRunning(key),
          )
        else
          SharedMediaViewerAction(
            icon: CupertinoIcons.add_circled,
            label: 'Save',
            onPressed: (BuildContext button) =>
                savePostMedia(context, button, post),
            isBusy: saved.saves.isRunning(key),
            progress: saved.saves.progressOf(key),
          ),
        SharedMediaViewerAction(
          icon: inPhotos
              ? CupertinoIcons.checkmark_circle
              : CupertinoIcons.arrow_down_to_line,
          label: inPhotos ? 'In Photos, save again' : 'Save to Photos',
          onPressed: (_) => savePostToPhotos(
            context,
            post,
            threadFolder: widget.threadFolder?.call(post),
            tasks: _toPhotos,
          ),
          isBusy: _toPhotos.isRunning(key),
          progress: _toPhotos.progressOf(key),
          isCompleted: _toPhotos.isDone(key),
        ),
        SharedMediaViewerAction(
          icon: CupertinoIcons.share,
          label: 'Share',
          onPressed: (BuildContext button) =>
              sharePostMedia(context, button, post, tasks: _shares),
          isBusy: _shares.isRunning(key),
          progress: _shares.progressOf(key),
        ),
        if (widget.onShowInThread case final ValueChanged<Post> show)
          SharedMediaViewerAction(
            icon: CupertinoIcons.text_bubble,
            label: 'Show in thread',
            onPressed: (_) {
              Navigator.of(context).pop(post.no);
              show(post);
            },
          ),
        SharedMediaViewerAction(
          icon: CupertinoIcons.search,
          label: post.isVideo
              ? 'Search for this video'
              : 'Search for this image',
          onPressed: (BuildContext anchor) => showReverseImageSearchMenu(
            anchor,
            post,
            frame: () async => MediaVideo.showing(post.fileUrl)?.currentFrame(),
          ),
        ),
      ],
    );
  }
}
