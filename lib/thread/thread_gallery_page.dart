import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_chan/chan/post.dart';
import 'package:flutter_chan/media/post_thumbnail.dart';
import 'package:flutter_chan/thread/gallery_selection.dart';
import 'package:flutter_chan/thread/media_viewer_route.dart';
import 'package:flutter_chan/ui/colors.dart';
import 'package:flutter_chan/ui/dash_header.dart';
import 'package:flutter_chan/ui/dash_scaffold.dart';
import 'package:flutter_chan/ui/pills.dart';
import 'package:flutter_chan/ui/progress_ring.dart';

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
  final GallerySelection _selection = GallerySelection();

  @override
  void dispose() {
    _selection.dispose();
    super.dispose();
  }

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
  Widget build(BuildContext context) =>
      ListenableBuilder(listenable: _selection, builder: _page);

  Widget _page(BuildContext context, Widget? _) {
    final List<Post> mediaPosts = widget.mediaPosts;
    final int videos = mediaPosts.where((post) => post.isVideo).length;
    final int images = mediaPosts.length - videos;
    final List<Post> shown = mediaPosts
        .where((post) => _filter.shows(isVideo: post.isVideo))
        .toList();
    final GalleryGrid grid = GalleryGrid.of(context);

    return DashScaffold(
      title: _selection.selecting ? _selection.title : 'Gallery',
      subtitle: _selection.selecting
          ? _selection.subtitle
          : describeMedia(images: images, videos: videos),
      actions: [
        if (_selection.selecting)
          ..._selection.actions(
            context,
            files: mediaPosts,
            shown: shown,
            threadFolder: (_) => widget.threadFolder,
          )
        else if (mediaPosts.isNotEmpty)
          SelectButton(selection: _selection),
      ],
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
                  selection: _selection,
                  onOpen: () => _open(shown, index),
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

/// Starts picking files in a gallery, as holding one does.
class SelectButton extends StatelessWidget {
  const SelectButton({super.key, required this.selection});

  final GallerySelection selection;

  @override
  Widget build(BuildContext context) => DashIconButton(
    label: 'Select',
    icon: const Icon(CupertinoIcons.checkmark_circle, size: 20),
    onPressed: selection.start,
  );
}

/// An image or video in a gallery: opens when tapped, or, while picking, is
/// picked. Its page rebuilds it when [selection] changes.
class GalleryTile extends StatelessWidget {
  const GalleryTile({
    super.key,
    required this.post,
    required this.decodeWidth,
    required this.selection,
    required this.onOpen,
  });

  final Post post;
  final int decodeWidth;
  final GallerySelection selection;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final bool selecting = selection.selecting;
    final bool selected = selecting && selection.contains(post);
    // While the picked ones are saved, the gallery can still be looked at.
    final bool picking = selecting && !selection.batch.isRunning;
    return Semantics(
      selected: selecting ? selected : null,
      child: GestureDetector(
        onTap: picking ? () => selection.toggle(post) : onOpen,
        onLongPress: () => selection.hold(post),
        // A right click, with a trackpad or mouse, does what holding does.
        onSecondaryTap: () => selection.hold(post),
        child: AnimatedScale(
          scale: selected ? 0.95 : 1,
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOutCubic,
          child: _picture(context, selecting: selecting, selected: selected),
        ),
      ),
    );
  }

  Widget _picture(
    BuildContext context, {
    required bool selecting,
    required bool selected,
  }) {
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        border: selected ? Border.all(color: context.accent, width: 2.5) : null,
      ),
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
            if (selecting)
              Positioned(
                right: 6,
                top: 6,
                child: _PickedBadge(
                  post: post,
                  selection: selection,
                  selected: selected,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Whether a file is picked, or, once the picked ones are being saved, how far
/// along it is.
class _PickedBadge extends StatelessWidget {
  const _PickedBadge({
    required this.post,
    required this.selection,
    required this.selected,
  });

  final Post post;
  final GallerySelection selection;
  final bool selected;

  static const double _size = 18;

  @override
  Widget build(BuildContext context) {
    final bool saving = selected && selection.batch.isRunning;
    final ValueListenable<double?>? progress = saving
        ? selection.batch.tasks.progressOf(post.uploadId)
        : null;
    final Widget icon;
    if (progress != null) {
      icon = ValueListenableBuilder<double?>(
        valueListenable: progress,
        builder: (context, value, _) => ProgressRing(
          value: value ?? 0,
          size: _size,
          duration: const Duration(milliseconds: 200),
        ),
      );
    } else if (saving && !selection.batch.isDone(post.uploadId)) {
      // Waiting for its turn, or failed.
      icon = const Icon(
        CupertinoIcons.ellipsis,
        color: Colors.white,
        size: _size,
      );
    } else {
      icon = Icon(
        selected
            ? CupertinoIcons.check_mark_circled_solid
            : CupertinoIcons.circle,
        color: selected ? context.accent : Colors.white,
        size: _size,
      );
    }
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.55),
        shape: BoxShape.circle,
      ),
      child: icon,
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
