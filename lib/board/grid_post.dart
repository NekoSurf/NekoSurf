import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_chan/board/thread_filters.dart';
import 'package:flutter_chan/bookmarks/bookmark.dart';
import 'package:flutter_chan/bookmarks/bookmarks_model.dart';
import 'package:flutter_chan/chan/post.dart';
import 'package:flutter_chan/chan/thread_status.dart';
import 'package:flutter_chan/history/new_replies.dart';
import 'package:flutter_chan/media/image_cache.dart';
import 'package:flutter_chan/media/post_thumbnail.dart';
import 'package:flutter_chan/media/spoiler_cover.dart';
import 'package:flutter_chan/settings/settings_model.dart';
import 'package:flutter_chan/ui/colors.dart';
import 'package:flutter_chan/ui/haptics.dart';
import 'package:flutter_chan/ui/hover.dart';
import 'package:flutter_chan/ui/image_frost.dart';
import 'package:flutter_chan/ui/open.dart';
import 'package:flutter_chan/ui/pills.dart';
import 'package:provider/provider.dart';

const Color _chipTint = Color(0x40000000);

// Where the number chip and the bookmark button sit on the card.
const double _chipInset = 10;

class GridPost extends StatelessWidget {
  const GridPost({
    super.key,
    required this.post,
    this.showBoard = false,
    this.status = ThreadStatus.online,
  });

  final Post post;
  final bool showBoard;

  /// Whether the thread is still up, as far as is known; an archived or
  /// deleted one says so on its card.
  final ThreadStatus status;

  @override
  Widget build(BuildContext context) {
    final bookmarks = Provider.of<BookmarksProvider>(context);
    final bool isDark = context.isDark;
    final Color cardColor = DashColors.card(context);
    final Color boardTint = boardColor(post.board);
    final String headline = post.title;
    final String excerpt = post.commentText;

    final Bookmark bookmark = Bookmark.fromPost(post);
    final bool isBookmarked = bookmarks.isBookmarked(bookmark);
    // A thread highlight matches it: outlined in the accent colour.
    final bool isHighlighted = context.select<SettingsProvider?, bool>(
      (SettingsProvider? settings) =>
          settings?.isThreadHighlighted(post) ?? false,
    );
    // A covered picture stays hidden, even this blurry.
    final ImageProvider? frost =
        post.tim != null && coveredUpload(context, post) == null
        ? thumbnailImage(post.thumbnailUrl)
        : null;

    return GestureDetector(
      onTap: () => openThread(context, post),
      onLongPress: () => showThreadFilterMenu(context, post),
      // A right click, with a trackpad or mouse, does what holding does.
      onSecondaryTap: () => showThreadFilterMenu(context, post),
      child: HoverHighlight(
        radius: DashColors.cardRadius,
        child: Container(
          decoration: BoxDecoration(
            color: cardColor,
            borderRadius: BorderRadius.circular(DashColors.cardRadius),
            border: isHighlighted
                ? Border.all(color: context.accent, width: 2)
                : Border.all(color: DashColors.border(context)),
            boxShadow: DashColors.cardShadow(isDark),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(DashColors.cardRadius),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final Size card = constraints.biggest;
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    Opacity(
                      opacity: status == ThreadStatus.deleted ? 0.45 : 1,
                      child: PostThumbnail(
                        post: post,
                        // Above the title and counts at the bottom.
                        coverAlignment: const Alignment(0, -0.25),
                      ),
                    ),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          // Darkest behind the title, above the counts.
                          stops: const [0, 0.4, 0.8],
                          colors: [
                            Colors.black.withValues(alpha: 0.08),
                            Colors.black.withValues(alpha: 0.02),
                            Colors.black.withValues(alpha: 0.58),
                          ],
                        ),
                      ),
                    ),
                    Positioned(
                      top: 10,
                      left: 10,
                      // Clear of the bookmark button.
                      right: 50,
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          // First, so that its place on the card is known.
                          ImageFrost(
                            image: frost,
                            card: card,
                            anchor: Alignment.topLeft,
                            inset: const Offset(-_chipInset, -_chipInset),
                            radius: 8,
                            tint: _chipTint,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                'No.${post.no}',
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.9),
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                          if (showBoard)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: boardTint.withValues(alpha: 0.65),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                '/${post.board}/',
                                style: const TextStyle(
                                  color: CupertinoColors.white,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          if (post.isSticky)
                            const _Tag(
                              color: CupertinoColors.systemOrange,
                              icon: CupertinoIcons.pin,
                              label: 'Sticky',
                            ),
                        ],
                      ),
                    ),
                    Positioned(
                      top: 10,
                      right: 10,
                      child: GestureDetector(
                        onTap: () {
                          keepFeedback();
                          bookmarks.toggleBookmark(bookmark);
                        },
                        child: ImageFrost(
                          image: frost,
                          card: card,
                          anchor: Alignment.topRight,
                          inset: const Offset(_chipInset, -_chipInset),
                          radius: 8,
                          tint: _chipTint,
                          child: SizedBox(
                            width: 32,
                            height: 32,
                            child: Icon(
                              isBookmarked
                                  ? CupertinoIcons.bookmark_fill
                                  : CupertinoIcons.bookmark,
                              color: Colors.white,
                              size: 16,
                            ),
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  headline,
                                  style: const TextStyle(
                                    height: 1.1,
                                    color: Colors.white,
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                  ),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                if (excerpt.isNotEmpty) ...[
                                  const SizedBox(height: 3),
                                  Text(
                                    excerpt,
                                    style: TextStyle(
                                      color: Colors.white.withValues(
                                        alpha: 0.9,
                                      ),
                                      fontSize: 12,
                                      height: 1.3,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ],
                              ],
                            ),
                          ),
                          ImageFrost(
                            image: frost,
                            card: card,
                            anchor: Alignment.bottomCenter,
                            inset: Offset.zero,
                            radius: 0,
                            tint: cardColor.withValues(
                              alpha: isDark ? 0.7 : 0.85,
                            ),
                            padding: const EdgeInsets.fromLTRB(10, 8, 10, 9),
                            child: NewRepliesCount(
                              thread: post.no,
                              replies: post.replies,
                              builder: (context, newReplies) => Row(
                                children: [
                                  Flexible(
                                    child: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      alignment: Alignment.centerLeft,
                                      child: RepliesRow(
                                        replies: post.replies,
                                        imageReplies: post.images,
                                      ),
                                    ),
                                  ),
                                  if (newReplies > 0) ...[
                                    const SizedBox(width: 6),
                                    NewRepliesBadge(
                                      count: newReplies,
                                      short: true,
                                    ),
                                  ],
                                  // Here rather than over the picture,
                                  // where a long title ran into it.
                                  if (status case ThreadStatus.archived) ...[
                                    const SizedBox(width: 6),
                                    _Tag(
                                      color: CupertinoColors.systemGrey,
                                      icon: CupertinoIcons.archivebox,
                                      label: 'Archived',
                                      // Room for the counts beside it.
                                      iconOnly:
                                          newReplies > 0 ||
                                          post.replies != null,
                                    ),
                                  ],
                                  if (status case ThreadStatus.deleted) ...[
                                    const SizedBox(width: 6),
                                    _Tag(
                                      color: DashColors.danger,
                                      icon: CupertinoIcons.trash,
                                      label: 'Deleted',
                                      iconOnly:
                                          newReplies > 0 ||
                                          post.replies != null,
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ],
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

/// A coloured chip on a card's picture, like Sticky.
class _Tag extends StatelessWidget {
  const _Tag({
    required this.color,
    required this.icon,
    required this.label,
    this.iconOnly = false,
  });

  final Color color;
  final IconData icon;
  final String label;

  /// Only the icon, where there's little room; the label is still read out.
  final bool iconOnly;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(8),
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              color: CupertinoColors.white,
              size: 12,
              semanticLabel: iconOnly ? label : null,
            ),
            if (!iconOnly) ...[
              const SizedBox(width: 4),
              Text(
                label,
                style: const TextStyle(
                  color: CupertinoColors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
