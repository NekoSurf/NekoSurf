import 'package:flutter/cupertino.dart';
import 'package:flutter_chan/chan/post.dart';
import 'package:flutter_chan/media/image_cache.dart';
import 'package:flutter_chan/media/load_again.dart';
import 'package:flutter_chan/media/spoiler_cover.dart';
import 'package:flutter_chan/ui/colors.dart';

/// Corner radius of media in a post; the zoom into fullscreen rounds it off.
const double mediaInlineRadius = 12;

/// [post]'s thumbnail, covered if it's a spoiler or NSFW, as posts show it
/// everywhere.
class PostThumbnail extends StatelessWidget {
  const PostThumbnail({
    super.key,
    required this.post,
    this.coverAlignment = Alignment.center,
    this.canReveal = false,
    this.showsLoading = true,
    this.fadesIn = true,
    this.decodeWidth,
    this.playIconSize,
  });

  final Post post;

  /// Where a cover's icon goes ([SpoilerCover.alignment]).
  final AlignmentGeometry coverAlignment;

  /// Whether tapping its cover shows it ([SpoilerCover.canReveal]).
  final bool canReveal;

  /// A spinner while it loads.
  final bool showsLoading;

  /// Whether it fades in once loaded ([fadeInImageFrame]).
  final bool fadesIn;

  /// How wide to decode it, in pixels, if smaller than it is.
  final int? decodeWidth;

  /// A video's play icon in the middle, this big; none without it.
  final double? playIconSize;

  @override
  Widget build(BuildContext context) {
    if (post.tim == null) {
      return imageErrorPlaceholder(context, 'No file', null);
    }
    final Widget image = LoadAgainImage(
      image: ResizeImage.resizeIfNeeded(
        decodeWidth,
        null,
        thumbnailImage(post.thumbnailUrl),
      ),
      fit: BoxFit.cover,
      loadingBuilder: showsLoading
          ? (context, child, loadingProgress) => loadingProgress == null
                ? child
                : const Center(child: CupertinoActivityIndicator())
          : null,
      frameBuilder: fadesIn ? fadeInImageFrame : null,
      errorBuilder: imageErrorPlaceholder,
    );
    final double? playIconSize = this.playIconSize;
    return SpoilerCover(
      upload: coveredUpload(context, post),
      label: coverLabel(post),
      alignment: coverAlignment,
      canReveal: canReveal,
      child: playIconSize == null || !post.isVideo
          ? image
          : Stack(
              fit: StackFit.expand,
              children: [
                image,
                Center(
                  child: Icon(
                    CupertinoIcons.play_circle_fill,
                    color: CupertinoColors.white,
                    size: playIconSize,
                    semanticLabel: 'Video',
                  ),
                ),
              ],
            ),
    );
  }
}

/// Fades an image in once its first frame is decoded, instead of popping in.
/// Images already in memory (e.g. scrolled back to) show immediately.
Widget fadeInImageFrame(
  BuildContext context,
  Widget child,
  int? frame,
  bool wasSynchronouslyLoaded,
) {
  if (wasSynchronouslyLoaded) {
    return child;
  }

  return AnimatedOpacity(
    opacity: frame == null ? 0 : 1,
    duration: const Duration(milliseconds: 180),
    curve: Curves.easeOut,
    child: child,
  );
}

/// Shown instead of Flutter's debug error box when an image fails to load,
/// e.g. a thumbnail 4chan has already deleted.
Widget imageErrorPlaceholder(
  BuildContext context,
  Object error,
  StackTrace? stackTrace,
) {
  final bool isDark = context.isDark;

  return ColoredBox(
    color: isDark ? const Color(0xFF1C1F26) : const Color(0xFFE6E8EC),
    child: Center(
      child: Icon(
        CupertinoIcons.photo,
        size: 28,
        color: isDark ? const Color(0xFF4B5160) : const Color(0xFFA3A9B5),
      ),
    ),
  );
}
