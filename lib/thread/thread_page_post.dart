import 'dart:math';

import 'package:country_flags/country_flags.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_chan/chan/post.dart';
import 'package:flutter_chan/chan/post_text.dart';
import 'package:flutter_chan/media/image_cache.dart';
import 'package:flutter_chan/media/inline_video.dart';
import 'package:flutter_chan/media/post_thumbnail.dart';
import 'package:flutter_chan/media/spoiler_cover.dart';
import 'package:flutter_chan/settings/settings_model.dart';
import 'package:flutter_chan/thread/media_viewer_route.dart';
import 'package:flutter_chan/thread/post_menu.dart';
import 'package:flutter_chan/thread/posts_by_id_page.dart';
import 'package:flutter_chan/thread/thread_post_comment.dart';
import 'package:flutter_chan/thread/thread_posts.dart';
import 'package:flutter_chan/thread/thread_replies.dart';
import 'package:flutter_chan/ui/back_swipe_route.dart';
import 'package:flutter_chan/ui/colors.dart';
import 'package:flutter_chan/ui/window_size.dart';
import 'package:provider/provider.dart';

/// A post as a row: a one-line header, then its text, then its image or
/// video. Tapping it folds it down to its header, along with any replies
/// listed below it; holding it offers to hide it, or posts like it.
class ThreadPagePost extends StatefulWidget {
  const ThreadPagePost({
    super.key,
    required this.post,
    required this.thread,
    this.onViewerMovedTo,
    this.mediaOrder,
    this.replyCount = 0,
    this.preloadVideo = false,
    this.onToggleFold,
    this.folded = false,
    this.isPreview = false,
    this.countOpensReplies = false,
    this.newReplies = 0,
    this.onTapQuote,
    this.repliedTo,
    this.hiddenBecause,
    this.onReveal,
    this.revealedBecause,
    this.onHideAgain,
  });

  final ThreadPosts thread;
  final Post post;

  /// The media viewer was left on another post.
  final ValueChanged<int>? onViewerMovedTo;

  /// The order to swipe through media in, if not the thread's.
  final List<Post>? mediaOrder;
  final int replyCount;

  /// Download the video ahead of time, as it's about to scroll into view.
  final bool preloadVideo;

  /// It can fold: without this, its count opens its replies on their own page.
  final VoidCallback? onToggleFold;
  final bool folded;

  /// Shown in full elsewhere: this is a short, dimmed preview, and
  /// [onToggleFold] moves it here.
  final bool isPreview;

  /// Its count opens its replies on their own page even though it can fold, as
  /// they aren't listed below it.
  final bool countOpensReplies;

  /// How many unseen posts folding hides below it.
  final int newReplies;

  /// See [ThreadPostComment.onTapQuote].
  final bool Function(int post)? onTapQuote;

  /// See [ThreadPostComment.repliedTo].
  final int? repliedTo;

  /// Why it's hidden, if it is: it's just this line then, until tapped to
  /// [onReveal] it.
  final String? hiddenBecause;
  final VoidCallback? onReveal;

  /// Why it's hidden, if it is but was tapped to show anyway: the line saying
  /// so stays above it, to [onHideAgain] it.
  final String? revealedBecause;
  final VoidCallback? onHideAgain;

  @override
  State<ThreadPagePost> createState() => _ThreadPagePostState();
}

class _ThreadPagePostState extends State<ThreadPagePost> {
  final GlobalKey _mediaBoxKey = GlobalKey();

  /// Lifted off the list with its menu: the copy over the page shows instead.
  bool _isLifted = false;

  Future<void> _showMenu() async {
    setState(() => _isLifted = true);
    await showPostMenu(
      context,
      post: widget.post,
      thread: widget.thread,
      // Its video is the one playing here: every place that shows a video
      // shares its player, so the copy goes on with it.
      preview: (_) => ThreadPagePost(
        post: widget.post,
        thread: widget.thread,
        replyCount: widget.replyCount,
        // Only to look the same: the copy takes no taps.
        onToggleFold: widget.onToggleFold == null ? null : () {},
        folded: widget.folded,
        isPreview: widget.isPreview,
        countOpensReplies: widget.countOpensReplies,
        newReplies: widget.newReplies,
        repliedTo: widget.repliedTo,
        hiddenBecause: widget.hiddenBecause,
        revealedBecause: widget.revealedBecause,
      ),
    );
    if (mounted) {
      setState(() => _isLifted = false);
    }
  }

  void _openPostsById() {
    final String? id = widget.post.id;
    if (id == null) {
      return;
    }
    Navigator.of(context).push(
      BackSwipePageRoute<void>(
        builder: (context) => PostsByIdPage(id: id, thread: widget.thread),
      ),
    );
  }

  /// The line in place of a hidden post, saying why; tapping shows the post.
  /// Over a post shown anyway ([revealed]), tapping hides it again.
  Widget _buildHidden(String reason, {bool revealed = false}) {
    final Color muted = DashColors.muted(context);
    final TextStyle small = TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w500,
      color: muted,
    );
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: revealed ? widget.onHideAgain : widget.onReveal,
      onLongPress: _showMenu,
      onSecondaryTap: _showMenu,
      child: Padding(
        padding: EdgeInsets.fromLTRB(14, 10, 14, revealed ? 0 : 10),
        child: Row(
          children: [
            Icon(CupertinoIcons.eye_slash, size: 13, color: muted),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                reason,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: small,
              ),
            ),
            // Shown, the post says these itself.
            if (!revealed && widget.newReplies > 0)
              Padding(
                padding: const EdgeInsets.only(left: 10),
                child: Text(
                  '${widget.newReplies} unread',
                  style: small.copyWith(
                    fontWeight: FontWeight.w600,
                    color: context.accent,
                  ),
                ),
              ),
            if (!revealed && widget.replyCount > 0) ...[
              const SizedBox(width: 10),
              Text('${widget.replyCount}', style: small),
              const SizedBox(width: 3),
              Icon(CupertinoIcons.reply, size: 12, color: muted),
            ],
            const SizedBox(width: 12),
            Text(
              revealed ? 'Hide' : 'Show',
              style: small.copyWith(
                fontWeight: FontWeight.w600,
                color: context.accent,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Where the viewer zooms the media from: its box in the post, below the
  /// thread's title bar (the body's top padding).
  MediaZoomOrigin? _zoomOrigin() {
    final int? width = widget.post.w;
    final int? height = widget.post.h;
    if (width == null || height == null || height <= 0) {
      return null;
    }
    return MediaZoomOrigin(
      boxKey: _mediaBoxKey,
      postId: widget.post.no,
      clipTop: MediaQuery.paddingOf(context).top,
      aspectRatio: width / height,
      imageSize: widget.post.isVideo
          ? null
          : Size(width.toDouble(), height.toDouble()),
    );
  }

  void _openReplies() {
    Navigator.of(context).push(
      BackSwipePageRoute<void>(
        builder: (context) =>
            ThreadReplies(post: widget.post, thread: widget.thread),
      ),
    );
  }

  Future<void> _openMediaViewer() async {
    final List<Post> mediaPosts = (widget.mediaOrder ?? widget.thread.posts)
        .where((Post post) => post.hasFile)
        .toList();
    final int index = mediaPosts.indexWhere((p) => p.no == widget.post.no);
    if (index < 0) {
      return;
    }
    // Over the whole window, where it zooms from, even from a pane beside
    // another.
    final int? focusedPost = await Navigator.of(context, rootNavigator: true)
        .push<int>(
          ThreadMediaViewerRoute(
            mediaPosts: mediaPosts,
            initialIndex: index,
            origin: _zoomOrigin(),
            threadFolder: threadFolderOf(widget.thread),
          ),
        );
    // Only scroll the thread to a post swiped to in the viewer: scrolling
    // now would also move the video zooming back into this post.
    if (mounted && focusedPost != null && focusedPost != widget.post.no) {
      widget.onViewerMovedTo?.call(focusedPost);
    }
  }

  double _mediaAspectRatio() {
    final int width = widget.post.w ?? widget.post.tnW ?? 1;
    final int height = widget.post.h ?? widget.post.tnH ?? 1;
    final ratio = width / max(height, 1);
    return ratio.clamp(0.65, 1.8);
  }

  Widget _buildVideo() {
    final SettingsProvider settings = Provider.of<SettingsProvider>(context);
    final Post post = widget.post;
    return InlineVideo(
      key: ValueKey('inline-video-${post.board}-${post.no}'),
      videoUrl: post.fileUrl,
      thumbnailUrl: post.thumbnailUrl,
      aspectRatio: _mediaAspectRatio(),
      videoWidth: post.w,
      videoHeight: post.h,
      preload: widget.preloadVideo,
      autoplay: !settings.dataSaver.value,
      startMuted: settings.feedVideosStartMuted.value,
      boxKey: _mediaBoxKey,
      onTap: _openMediaViewer,
    );
  }

  Widget _buildMedia(PostMediaSize size) {
    final Widget media = widget.post.isVideo
        ? _buildVideo()
        : _buildImage(size);
    final int? upload = coveredUpload(context, widget.post);
    if (upload == null) {
      return media;
    }
    return AspectRatio(
      aspectRatio: _mediaAspectRatio(),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(mediaInlineRadius),
        child: SpoilerCover(
          upload: upload,
          label: coverLabel(widget.post),
          child: media,
        ),
      ),
    );
  }

  Color _idColor(String id, bool isDark) => HSLColor.fromAHSL(
    1,
    id.codeUnits
        .fold<int>(0, (int hue, int unit) => (hue * 31 + unit) % 360)
        .toDouble(),
    0.6,
    isDark ? 0.7 : 0.35,
  ).toColor();

  /// How much of the post's width medium media take, at most.
  static const double _mediumWidthFactor = 0.6;

  /// How tall medium media are, at most.
  static const double _mediumMaxHeight = 240;

  /// The longer side of a small thumbnail.
  static const double _thumbnailSide = 110;

  /// The image size chosen in Settings; without settings (as in some
  /// tests), large.
  PostMediaSize _mediaSize(BuildContext context) =>
      context.select<SettingsProvider?, PostMediaSize>(
        (SettingsProvider? settings) =>
            settings?.postMediaSize.value ?? PostMediaSize.large,
      );

  /// Media take the post's width, but at most most of the window's height:
  /// in a wide window, a tall image as wide as the post would be taller than
  /// the screen. Kept to that, it lines up with the text on its left. Medium
  /// media take less of both.
  Widget _fitToWindow(Widget media, PostMediaSize size) {
    final double maxHeight = MediaQuery.sizeOf(context).height * 0.75;
    return Align(
      alignment: AlignmentDirectional.topStart,
      child: size == PostMediaSize.medium
          ? LayoutBuilder(
              builder: (context, constraints) => ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: constraints.maxWidth * _mediumWidthFactor,
                  maxHeight: min(maxHeight, _mediumMaxHeight),
                ),
                child: media,
              ),
            )
          : ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxHeight),
              child: media,
            ),
    );
  }

  int? _imageDecodeWidth(BuildContext context, PostMediaSize size) {
    // No wider than the thread's column (see kReadableWidth), or the part of
    // it medium media take.
    final double target =
        min(MediaQuery.sizeOf(context).width, kReadableWidth) *
        (size == PostMediaSize.medium ? _mediumWidthFactor : 1) *
        MediaQuery.devicePixelRatioOf(context);
    final int? original = widget.post.w;
    return original == null ? target.round() : min(original, target.round());
  }

  Widget _buildLoadingOverlay() {
    return Container(
      color: Colors.black.withValues(alpha: 0.22),
      child: const Center(child: CupertinoActivityIndicator(radius: 12)),
    );
  }

  /// A post shown in full elsewhere: as much as fits a few lines, beside a small
  /// thumbnail, which the whole row reacts to as one.
  Widget _buildPreview() {
    final String? com = widget.post.com;
    return Opacity(
      opacity: 0.6,
      child: IgnorePointer(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 60),
          child: ClipRect(
            child: SingleChildScrollView(
              physics: const NeverScrollableScrollPhysics(),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (widget.post.hasFile)
                    Padding(
                      padding: EdgeInsets.only(right: com == null ? 0 : 10),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: SizedBox.square(
                          dimension: 60,
                          child: SpoilerCover(
                            upload: coveredUpload(context, widget.post),
                            label: coverLabel(widget.post),
                            canReveal: false,
                            child: Image(
                              image: thumbnailImage(widget.post.thumbnailUrl),
                              fit: BoxFit.cover,
                              errorBuilder: imageErrorPlaceholder,
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (com != null)
                    Expanded(
                      child: ThreadPostComment(
                        com: com,
                        thread: widget.thread,
                        repliedTo: widget.repliedTo,
                      ),
                    )
                  else if (widget.post.fileDeleted)
                    Text(
                      'File deleted',
                      style: TextStyle(
                        fontSize: 13,
                        fontStyle: FontStyle.italic,
                        color: DashColors.muted(context),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// A small image or video: only its thumbnail, in its shape, at most
  /// [_thumbnailSide] on a side. Tapping it opens the full one.
  Widget _buildThumbnail() {
    final Post post = widget.post;
    final double ratio = _mediaAspectRatio();
    return GestureDetector(
      onTap: _openMediaViewer,
      child: SizedBox(
        key: _mediaBoxKey,
        width: ratio >= 1 ? _thumbnailSide : _thumbnailSide * ratio,
        height: ratio >= 1 ? _thumbnailSide / ratio : _thumbnailSide,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(mediaInlineRadius),
          child: SpoilerCover(
            upload: coveredUpload(context, post),
            label: coverLabel(post),
            child: Stack(
              fit: StackFit.expand,
              children: [
                Image(
                  image: thumbnailImage(post.thumbnailUrl),
                  fit: BoxFit.cover,
                  frameBuilder: fadeInImageFrame,
                  errorBuilder: imageErrorPlaceholder,
                ),
                if (post.isVideo)
                  const Center(
                    child: Icon(
                      CupertinoIcons.play_circle_fill,
                      color: Colors.white,
                      size: 32,
                      semanticLabel: 'Video',
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildImage(PostMediaSize size) {
    final bool dataSaver = Provider.of<SettingsProvider>(
      context,
    ).dataSaver.value;
    return GestureDetector(
      onTap: _openMediaViewer,
      child: AspectRatio(
        key: _mediaBoxKey,
        aspectRatio: _mediaAspectRatio(),
        child: Stack(
          fit: StackFit.expand,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(mediaInlineRadius),
              child: Image(
                image: thumbnailImage(widget.post.thumbnailUrl),
                fit: BoxFit.cover,
                errorBuilder: imageErrorPlaceholder,
                loadingBuilder: (context, child, loadingProgress) {
                  if (loadingProgress == null) {
                    return child;
                  }

                  return Stack(
                    fit: StackFit.expand,
                    children: [child, _buildLoadingOverlay()],
                  );
                },
              ),
            ),
            if (!dataSaver)
              ClipRRect(
                borderRadius: BorderRadius.circular(mediaInlineRadius),
                child: Image(
                  // Decode at display size: a 4000px original fills ~48 MB once
                  // decoded, for a row about 400pt wide.
                  image: ResizeImage.resizeIfNeeded(
                    _imageDecodeWidth(context, size),
                    null,
                    fullImage(widget.post.fileUrl),
                  ),
                  fit: BoxFit.cover,
                  // The thumbnail underneath stays visible if this fails.
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                  loadingBuilder: (context, child, loadingProgress) {
                    if (loadingProgress == null) {
                      return child;
                    }

                    return Stack(
                      fit: StackFit.expand,
                      children: [child, _buildLoadingOverlay()],
                    );
                  },
                  frameBuilder:
                      (context, child, frame, wasSynchronouslyLoaded) {
                        if (wasSynchronouslyLoaded) {
                          return child;
                        }

                        return AnimatedOpacity(
                          opacity: frame == null ? 0 : 1,
                          duration: const Duration(milliseconds: 250),
                          curve: Curves.easeOut,
                          child: child,
                        );
                      },
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool isDark = context.isDark;
    final Post post = widget.post;
    final int? place = widget.thread.places[post.no];
    final Color muted = DashColors.muted(context);
    final int? time = post.time;
    final String? country = post.country;
    // What's interactive inside, like media or links, takes its own taps.
    final VoidCallback? fold = widget.onToggleFold;
    final bool folded = fold != null && widget.folded;
    final bool isPreview = fold != null && widget.isPreview;
    final bool opensReplies = fold == null || widget.countOpensReplies;
    final bool isHidden = folded || isPreview;
    final String? id = post.id;
    final int idPosts = id == null
        ? 0
        : widget.thread.postsById[id]?.length ?? 0;

    final PostMediaSize mediaSize = _mediaSize(context);
    final bool thumbnailBeside =
        post.hasFile && mediaSize == PostMediaSize.small;
    // Each after a gap, so the first can lose its own beside a thumbnail.
    final List<Widget> textParts = [
      if (post.sub != null) ...[
        const SizedBox(height: 6),
        Text(
          plainText(post.sub ?? ''),
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: DashColors.text(context),
          ),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
      ],
      if (post.com != null) ...[
        const SizedBox(height: 5),
        ThreadPostComment(
          com: post.com ?? '',
          thread: widget.thread,
          onTap: fold,
          onTapQuote: widget.onTapQuote,
          repliedTo: widget.repliedTo,
        ),
      ],
      if (post.fileDeleted) ...[
        const SizedBox(height: 6),
        Text(
          'File deleted',
          style: TextStyle(
            fontSize: 13,
            fontStyle: FontStyle.italic,
            color: muted,
          ),
        ),
      ],
    ];
    final List<Widget> fileDetails = [
      if (post.fileDetails case final String details
          when coveredUpload(context, post) == null) ...[
        const SizedBox(height: 4),
        Text(details, style: TextStyle(fontSize: 12, color: muted)),
      ],
    ];

    if (widget.hiddenBecause case final String reason) {
      return _withTextSize(
        Opacity(opacity: _isLifted ? 0 : 1, child: _buildHidden(reason)),
      );
    }

    final Widget row = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: fold,
      onLongPress: _showMenu,
      // A right click, with a trackpad or mouse, does what holding does.
      onSecondaryTap: _showMenu,
      child: Padding(
        padding: EdgeInsets.fromLTRB(14, 11, 14, folded ? 11 : 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      style: TextStyle(
                        fontSize: 12,
                        letterSpacing: -0.05,
                        color: muted,
                      ),
                      children: [
                        TextSpan(
                          text: plainText(post.name ?? 'Anonymous'),
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            letterSpacing: -0.1,
                            color: DashColors.text(context),
                          ),
                        ),
                        if (post.trip != null) TextSpan(text: ' ${post.trip}'),
                        if (post.capcode != null)
                          TextSpan(
                            text: ' ## ${post.capcode}',
                            style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              color: DashColors.danger,
                            ),
                          ),
                        if (post.deleted)
                          const TextSpan(
                            text: '  Deleted',
                            style: TextStyle(
                              fontSize: 13,
                              fontStyle: FontStyle.italic,
                            ),
                          ),
                        if (id != null) ...[
                          const TextSpan(text: '  '),
                          WidgetSpan(
                            alignment: PlaceholderAlignment.middle,
                            child: _IdChip(
                              id: id,
                              posts: idPosts,
                              color: _idColor(id, isDark),
                              onTap: _openPostsById,
                            ),
                          ),
                        ],
                        if (time != null)
                          TextSpan(
                            text:
                                '   ${_timeAgo(DateTime.fromMillisecondsSinceEpoch(time * 1000))}',
                          ),
                        if (place != null) TextSpan(text: '   #$place'),
                        TextSpan(text: '   ${post.no}'),
                      ],
                    ),
                    // Room for these too, without cutting off the post's number.
                    maxLines:
                        post.id != null ||
                            post.trip != null ||
                            post.capcode != null
                        ? 2
                        : 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (country != null)
                  Padding(
                    padding: const EdgeInsets.only(left: 6),
                    child: SizedBox(
                      width: 16,
                      height: 11,
                      child: CountryFlag.fromCountryCode(country),
                    ),
                  ),
                if (widget.newReplies > 0)
                  Padding(
                    padding: const EdgeInsets.only(left: 10),
                    child: Text(
                      '${widget.newReplies} unread',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: context.accent,
                      ),
                    ),
                  ),
                if (widget.replyCount > 0 || isHidden)
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: opensReplies && widget.replyCount > 0
                        ? _openReplies
                        : fold,
                    child: Padding(
                      padding: const EdgeInsets.only(
                        left: 14,
                        top: 2,
                        bottom: 2,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (widget.replyCount > 0) ...[
                            Text(
                              '${widget.replyCount}',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                                color: muted,
                              ),
                            ),
                            const SizedBox(width: 3),
                          ],
                          Icon(
                            opensReplies && widget.replyCount > 0
                                ? CupertinoIcons.reply
                                : isHidden
                                ? CupertinoIcons.chevron_right
                                : CupertinoIcons.chevron_down,
                            size: 12,
                            color: muted,
                            semanticLabel: widget.replyCount > 0
                                ? 'replies'
                                : isHidden
                                ? 'Folded'
                                : 'Open',
                          ),
                          // Its count opens its replies: this still says it's
                          // folded.
                          if (folded &&
                              widget.countOpensReplies &&
                              widget.replyCount > 0) ...[
                            const SizedBox(width: 6),
                            Icon(
                              CupertinoIcons.chevron_right,
                              size: 12,
                              color: muted,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
              ],
            ),
            if (isPreview) ...[const SizedBox(height: 5), _buildPreview()],
            if (!folded && !isPreview)
              if (thumbnailBeside) ...[
                const SizedBox(height: 8),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildThumbnail(),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        // Level with the thumbnail's top, without the gap
                        // above the first line.
                        children: [
                          ...textParts,
                          ...fileDetails,
                        ].skip(1).toList(),
                      ),
                    ),
                  ],
                ),
              ] else ...[
                ...textParts,
                if (post.hasFile) ...[
                  const SizedBox(height: 8),
                  _fitToWindow(_buildMedia(mediaSize), mediaSize),
                  ...fileDetails,
                ],
              ],
          ],
        ),
      ),
    );
    // Still taking its room, so nothing moves under the copy.
    return _withTextSize(
      Opacity(
        opacity: _isLifted ? 0 : 1,
        child: switch (widget.revealedBecause) {
          final String reason => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [_buildHidden(reason, revealed: true), row],
          ),
          null => row,
        },
      ),
    );
  }

  /// [post] with its text at the size chosen in Settings, on top of the
  /// phone's own.
  Widget _withTextSize(Widget post) {
    // Without settings (as in some tests), at the phone's size.
    final double scale = context.select<SettingsProvider?, double>(
      (SettingsProvider? settings) => settings?.postTextSize.value.scale ?? 1,
    );
    if (scale == 1) {
      return post;
    }
    final MediaQueryData media = MediaQuery.of(context);
    return MediaQuery(
      data: media.copyWith(
        textScaler: TextScaler.linear(media.textScaler.scale(1) * scale),
      ),
      child: post,
    );
  }
}

/// A poster's ID, as a button to their other posts in the thread, with how
/// many there are when there's more than one.
class _IdChip extends StatelessWidget {
  const _IdChip({
    required this.id,
    required this.posts,
    required this.color,
    required this.onTap,
  });

  final String id;
  final int posts;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Posts by ID $id',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(7),
          ),
          child: Text(
            posts > 1 ? 'ID:$id ($posts)' : 'ID:$id',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              letterSpacing: -0.05,
              color: color,
            ),
          ),
        ),
      ),
    );
  }
}

String _timeAgo(DateTime time) {
  final diff = DateTime.now().difference(time);
  if (diff.inMinutes < 1) {
    return 'just now';
  }
  if (diff.inHours < 1) {
    return '${diff.inMinutes}m ago';
  }
  if (diff.inDays < 1) {
    return '${diff.inHours}h ago';
  }
  return '${diff.inDays}d ago';
}
