import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_chan/chan/post.dart';
import 'package:flutter_chan/media/post_thumbnail.dart';
import 'package:flutter_chan/thread/media_viewer_route.dart';
import 'package:flutter_chan/ui/colors.dart';
import 'package:flutter_chan/ui/dash_scaffold.dart';
import 'package:flutter_chan/ui/pills.dart';

class ThreadGalleryPage extends StatefulWidget {
  const ThreadGalleryPage({
    super.key,
    required this.mediaPosts,
    this.threadFolder,
    this.onShowPost,
  });

  final List<Post> mediaPosts;

  /// The thread's folder, for Save to Photos with a folder per thread.
  final String? threadFolder;

  /// Shows a post in the thread behind, once this page has gone back to it:
  /// what the viewer's Show in thread does.
  final ValueChanged<int>? onShowPost;

  @override
  State<ThreadGalleryPage> createState() => _ThreadGalleryPageState();
}

class _ThreadGalleryPageState extends State<ThreadGalleryPage> {
  MediaFilter _filter = MediaFilter.all;

  /// Swiping in the viewer stays within what's shown here.
  void _open(List<Post> shown, int index) {
    // Over the whole window, even from a pane beside another.
    Navigator.of(context, rootNavigator: true).push<int>(
      ThreadMediaViewerRoute(
        mediaPosts: shown,
        initialIndex: index,
        threadFolder: switch (widget.threadFolder) {
          final String folder => (_) => folder,
          null => null,
        },
        onShowInThread: widget.onShowPost == null
            ? null
            : (Post post) {
                Navigator.of(context).pop();
                widget.onShowPost!(post.no);
              },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final List<Post> mediaPosts = widget.mediaPosts;
    final int videos = mediaPosts.where((post) => post.isVideo).length;
    final int images = mediaPosts.length - videos;
    final List<Post> shown = mediaPosts
        .where((post) => _filter.shows(isVideo: post.isVideo))
        .toList();
    final GalleryGrid grid = GalleryGrid.of(context);

    return DashScaffold(
      title: 'Gallery',
      subtitle: describeMedia(images: images, videos: videos),
      slivers: [
        // With only one kind, there's nothing to choose between.
        if (images > 0 && videos > 0)
          SliverToBoxAdapter(
            child: MediaFilterPills(
              filter: _filter,
              images: images,
              videos: videos,
              sidePadding: 8,
              onChanged: (MediaFilter filter) =>
                  setState(() => _filter = filter),
            ),
          ),
        if (mediaPosts.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: Text(
                'No images or videos in this thread.',
                style: TextStyle(color: DashColors.muted(context)),
              ),
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 16),
            sliver: SliverGrid.builder(
              itemCount: shown.length,
              gridDelegate: grid.delegate,
              itemBuilder: (context, index) {
                final Post post = shown[index];
                return GalleryTile(
                  key: ValueKey<int>(post.no),
                  post: post,
                  decodeWidth: grid.decodeWidth,
                  onTap: () => _open(shown, index),
                );
              },
            ),
          ),
      ],
    );
  }
}

/// How many [images] and [videos] there are, like "3 images · 1 video".
String describeMedia({required int images, required int videos}) => [
  if (images > 0) '$images ${images == 1 ? 'image' : 'images'}',
  if (videos > 0) '$videos ${videos == 1 ? 'video' : 'videos'}',
].join(' · ');

/// How a gallery's tiles are laid out on a screen as wide as this one.
class GalleryGrid {
  GalleryGrid.of(BuildContext context)
    : this._(
        MediaQuery.sizeOf(context).width,
        MediaQuery.devicePixelRatioOf(context),
      );

  GalleryGrid._(double width, double pixelRatio)
    : _columns = (width / 130).floor().clamp(3, 8),
      _width = width * pixelRatio;

  final int _columns;
  final double _width;

  /// How wide a tile's picture is, in pixels.
  int get decodeWidth => (_width / _columns).round();

  SliverGridDelegate get delegate => SliverGridDelegateWithFixedCrossAxisCount(
    crossAxisCount: _columns,
    crossAxisSpacing: 4,
    mainAxisSpacing: 4,
  );
}

/// An image or video in a gallery.
class GalleryTile extends StatelessWidget {
  const GalleryTile({
    super.key,
    required this.post,
    required this.decodeWidth,
    required this.onTap,
  });

  final Post post;
  final int decodeWidth;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(color: DashColors.border(context)),
            // A widget of its own: one tile rebuilds when what's
            // covered changes, not the grid.
            PostThumbnail(
              post: post,
              showsLoading: false,
              decodeWidth: decodeWidth,
            ),
            if (post.isVideo)
              const Positioned(right: 6, bottom: 6, child: _VideoBadge()),
          ],
        ),
      ),
    );
  }
}

class _VideoBadge extends StatelessWidget {
  const _VideoBadge();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(6),
      ),
      child: const Icon(
        CupertinoIcons.play_fill,
        size: 12,
        color: Colors.white,
      ),
    );
  }
}
