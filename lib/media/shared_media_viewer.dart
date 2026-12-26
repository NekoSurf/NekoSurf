import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_chan/chan/post.dart' show formatFileSize;
import 'package:flutter_chan/media/load_again.dart';
import 'package:flutter_chan/media/media_video.dart';
import 'package:flutter_chan/media/spoiler_cover.dart';
import 'package:flutter_chan/media/video_scrub_gesture.dart';
import 'package:flutter_chan/media/zoom_bounds.dart';
import 'package:flutter_chan/settings/settings_model.dart';
import 'package:flutter_chan/ui/colors.dart';
import 'package:flutter_chan/ui/dash_dialogs.dart';
import 'package:flutter_chan/ui/dash_menu.dart';
import 'package:flutter_chan/ui/frosted.dart';
import 'package:flutter_chan/ui/keys.dart';
import 'package:flutter_chan/ui/progress_ring.dart';
import 'package:flutter_chan/ui/status_bar.dart';
import 'package:preload_page_view/preload_page_view.dart';
import 'package:provider/provider.dart';

class SharedMediaViewerAction {
  const SharedMediaViewerAction({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.isBusy = false,
    this.progress,
    this.isCompleted = false,
  });

  final IconData icon;

  /// What it does, for VoiceOver.
  final String label;

  /// Gets the button's context, to anchor a menu to it.
  final ValueChanged<BuildContext> onPressed;

  final bool isBusy;

  /// While busy, from 0 to 1 (see SaveProgress): a ring fills up while it's
  /// known, a spinner shows while it's null.
  final ValueListenable<double?>? progress;

  final bool isCompleted;
}

/// The size of a file kept on the phone, read when it's asked for; null for
/// one that's online (a web address) or can't be read.
int? _savedFileSize(String source) {
  if (source.startsWith('http')) {
    return null;
  }
  try {
    final File file = File(source);
    return file.existsSync() ? file.lengthSync() : null;
  } on FileSystemException {
    return null;
  }
}

class SharedMediaViewerItem {
  const SharedMediaViewerItem({
    required this.id,
    required this.name,
    required this.source,
    required this.isVideo,
    required this.imageProvider,
    this.thumbnail,
    this.width,
    this.height,
    this.fileSize,
    this.spoilerUpload,
    this.coverLabel = 'Spoiler',
  });

  final String id;

  /// What its file is called.
  final String name;
  final String source;
  final bool isVideo;
  final ImageProvider<Object> imageProvider;
  final ImageProvider<Object>? thumbnail;

  /// The video's size, when known up front.
  final int? width;
  final int? height;

  /// The file's size in bytes, when known.
  final int? fileSize;

  /// See [SpoilerCover.upload].
  final int? spoilerUpload;

  /// See [SpoilerCover.label].
  final String coverLabel;

  /// The picture decoded no bigger than the screen shows it before it's
  /// zoomed into: at full size, a single big one filled the memory kept for
  /// pictures, and those around it were loaded again and again. A GIF stays
  /// as it is, as it would start over when it changes size.
  ImageProvider<Object> imageFor(BuildContext context) {
    if (source.toLowerCase().endsWith('.gif')) {
      return imageProvider;
    }
    final Size screen =
        MediaQuery.sizeOf(context) * MediaQuery.devicePixelRatioOf(context);
    final int? width = this.width;
    final int? height = this.height;
    if (screen.isEmpty ||
        (width != null &&
            height != null &&
            width <= screen.width &&
            height <= screen.height)) {
      return imageProvider;
    }
    return ResizeImage(
      imageProvider,
      width: screen.width.round(),
      height: screen.height.round(),
      policy: ResizeImagePolicy.fit,
    );
  }

  /// Something small to know it by.
  ImageProvider<Object> get preview =>
      thumbnail ?? ResizeImage(imageProvider, width: 200);
}

/// A scrollable ignores touches while its page settles, which blocks zoom;
/// a stiffer spring keeps that window short.
class _SnappyPagePhysics extends ClampingScrollPhysics {
  const _SnappyPagePhysics({super.parent});

  @override
  _SnappyPagePhysics applyTo(ScrollPhysics? ancestor) =>
      _SnappyPagePhysics(parent: buildParent(ancestor));

  @override
  SpringDescription get spring => SpringDescription.withDampingRatio(
    mass: 0.5,
    stiffness: 1400,
    ratio: 1.0,
  );
}

class SharedMediaViewer extends StatefulWidget {
  const SharedMediaViewer({
    super.key,
    required this.items,
    required this.index,
    required this.onClose,
    required this.actions,
    required this.onIndexChanged,
    this.savesData = false,
  });

  final List<SharedMediaViewerItem> items;

  /// Which is shown. Swiping says so through [onIndexChanged]; another value
  /// from then on jumps there.
  final int index;
  final VoidCallback onClose;
  final List<SharedMediaViewerAction> actions;
  final ValueChanged<int> onIndexChanged;

  /// Loads only what's on screen, with thumbnails ahead of it.
  final bool savesData;

  @override
  State<SharedMediaViewer> createState() => _SharedMediaViewerState();
}

class _SharedMediaViewerState extends State<SharedMediaViewer> {
  static const int _precacheRadius = 3;

  late final PreloadPageController _pageController;
  late int _currentIndex;
  bool _isVideoScrubbing = false;
  bool _isImageZoomed = false;
  bool _chromeVisible = true;

  /// The video of the page shown, or last shown, for the controls.
  MediaVideo? _activeVideo;

  static const List<double> _rates = [1.0, 1.25, 1.5, 2.0, 0.5];

  /// Playback speed for every video in this viewer session.
  double _rate = 1.0;

  /// Whether the video controls are at the bottom, under the thumbnails.
  bool get _controlsUnder =>
      _activeVideo != null && widget.items[_currentIndex].isVideo;

  /// How far the status bar reaches down, also while it's hidden with the
  /// controls: on phones without a camera in the screen, that takes its space
  /// away too, and the top bar would jump as it fades.
  double _topInset = 0;
  Size? _topInsetFor;

  double _keptTopInset(BuildContext context) {
    final Size size = MediaQuery.sizeOf(context);
    final double top = MediaQuery.paddingOf(context).top;
    _topInset = size == _topInsetFor ? max(_topInset, top) : top;
    _topInsetFor = size;
    return _topInset;
  }

  void _toggleChrome() => setState(() => _chromeVisible = !_chromeVisible);

  /// How tall the video controls at the bottom are, for the thumbnails to
  /// sit above them.
  double _controlsHeight = 0;

  /// Where a picture was last held, on screen: [_heldAnchor] marks it, for
  /// what the menu's choices open in turn (a list to save into, a share
  /// sheet on iPad).
  Offset? _heldAt;
  final GlobalKey _heldAnchor = GlobalKey();

  /// Holding a picture offers what the buttons do, by the finger, for one
  /// hand; a video's hold fast-forwards instead.
  Future<void> _showActionsAt(BuildContext page, Offset at) async {
    if (_isImageZoomed || widget.actions.isEmpty) {
      return;
    }
    HapticFeedback.mediumImpact();
    setState(() => _heldAt = at);
    await WidgetsBinding.instance.endOfFrame;
    final BuildContext? anchor = _heldAnchor.currentContext;
    if (!mounted || anchor == null || !anchor.mounted) {
      return;
    }
    await showDashMenu(
      anchor,
      entries: [
        for (final SharedMediaViewerAction action in widget.actions)
          DashMenuEntry(
            title: action.label,
            icon: action.icon,
            onPressed: () =>
                action.onPressed(_heldAnchor.currentContext ?? page),
          ),
      ],
    );
  }

  void _cycleRate() {
    setState(() {
      _rate = _rates[(_rates.indexOf(_rate) + 1) % _rates.length];
    });
  }

  void _advanceAfter(int index) {
    if (!mounted ||
        index != _currentIndex ||
        index >= widget.items.length - 1 ||
        !_pageController.hasClients) {
      return;
    }
    _pageController.nextPage(
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.index;
    _pageController = PreloadPageController(initialPage: _currentIndex);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _precacheAround(_currentIndex);
      }
    });
  }

  /// Only one page per side is built; neighbouring video pages download
  /// their files. Images further out are still warmed up so paging stays
  /// smooth.
  void _precacheAround(int index) {
    for (int i = index - _precacheRadius; i <= index + _precacheRadius; i++) {
      if (i < 0 || i >= widget.items.length || (i - index).abs() <= 1) {
        continue;
      }

      final SharedMediaViewerItem item = widget.items[i];
      final ImageProvider<Object>? image = item.isVideo || widget.savesData
          ? item.thumbnail
          : item.imageFor(context);
      if (image != null) {
        unawaited(precacheImage(image, context, onError: (_, _) {}));
      }
    }
  }

  @override
  void didUpdateWidget(covariant SharedMediaViewer oldWidget) {
    super.didUpdateWidget(oldWidget);

    final bool itemListChanged = oldWidget.items.length != widget.items.length;
    if (!itemListChanged && widget.index == _currentIndex) {
      return;
    }

    _currentIndex = widget.index;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_pageController.hasClients) {
        return;
      }

      _pageController.jumpToPage(_currentIndex);
    });
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = Provider.of<SettingsProvider>(context);
    // The media goes under the window's edges, but not the buttons: on
    // iPhone Duo the camera and status icons sit at the right one.
    final EdgeInsets safe = MediaQuery.paddingOf(context);
    final int itemCount = widget.items.length;
    final String mediaTitle = widget.items[_currentIndex].name;

    void showFileInfo() {
      final SharedMediaViewerItem item = widget.items[_currentIndex];
      final int? bytes = item.fileSize ?? _savedFileSize(item.source);
      final String? size = bytes == null ? null : formatFileSize(bytes);
      final String? dimensions = item.width == null || item.height == null
          ? null
          : '${item.width}×${item.height}';
      showDashDialog<void>(
        context: context,
        builder: (dialogContext) => DashDialog(
          title: const Text('File Information'),
          content: Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              [
                'Filename: $mediaTitle',
                if (size != null) 'Size: $size',
                if (dimensions != null) 'Dimensions: $dimensions',
              ].join('\n'),
            ),
          ),
          actions: [
            DashDialogAction(
              isDefaultAction: true,
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Close'),
            ),
          ],
        ),
      );
    }

    // With a keyboard, the arrows go from one to the next (Esc closes it,
    // as going back does everywhere).
    void step(int by) {
      final int to = _currentIndex + by;
      if (to >= 0 && to < itemCount) {
        _pageController.animateToPage(
          to,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOutCubic,
        );
      }
    }

    return PageKeys(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () => step(-1),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () => step(1),
      },
      child: HidesStatusBar(
        hidden: !_chromeVisible,
        child: Scaffold(
          // Black comes from the background layer, which may fade in.
          backgroundColor: Colors.transparent,
          body: Stack(
            children: [
              if (_heldAt case final Offset at)
                Positioned(
                  left: at.dx,
                  top: at.dy,
                  child: SizedBox.square(key: _heldAnchor, dimension: 1),
                ),
              Positioned.fill(
                child: _zoomed(
                  (zoom) => zoom.buildBackgroundFade,
                  ColoredBox(color: Colors.black, child: _buildPagedBackdrop()),
                ),
              ),
              // Android's smaller platform touch slop lets page drags beat pinch-to-zoom.
              _zoomed(
                (zoom) => zoom.buildMediaZoom,
                MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    gestureSettings: const DeviceGestureSettings(
                      touchSlop: kTouchSlop,
                    ),
                  ),
                  child: PreloadPageView.builder(
                    controller: _pageController,
                    scrollDirection: Axis.vertical,
                    preloadPagesCount: widget.savesData ? 0 : 1,
                    physics: _isVideoScrubbing || _isImageZoomed
                        ? const NeverScrollableScrollPhysics()
                        : const _SnappyPagePhysics(),
                    itemCount: itemCount,
                    onPageChanged: (index) {
                      setState(() {
                        _currentIndex = index;
                        _isVideoScrubbing = false;
                        _isImageZoomed = false;
                      });
                      _precacheAround(index);
                      widget.onIndexChanged(index);
                    },
                    itemBuilder: (context, index) => SpoilerCover(
                      upload: widget.items[index].spoilerUpload,
                      label: widget.items[index].coverLabel,
                      child: Builder(
                        builder: (context) {
                          final SharedMediaViewerItem item =
                              widget.items[index];

                          if (item.isVideo) {
                            return _SharedMediaVideoPage(
                              key: ValueKey('shared-media-video-${item.id}'),
                              item: item,
                              isActive: _currentIndex == index,
                              onTap: _toggleChrome,
                              rate: _rate,
                              muted: settings.fullscreenMuted.value,
                              autoAdvance: settings.fullscreenAutoAdvance.value,
                              onCompleted: () => _advanceAfter(index),
                              onActive: (video) {
                                if (_activeVideo != video) {
                                  setState(() => _activeVideo = video);
                                }
                              },
                              // Its page is gone, and the video may be too:
                              // the controls kept listening to it after it
                              // was disposed. Not setState, as pages go while
                              // the viewer lays out; it isn't the page shown,
                              // so its controls are hidden till the next build
                              // drops them.
                              onGone: (video) {
                                if (_activeVideo == video) {
                                  _activeVideo = null;
                                }
                              },
                              onScrubStateChanged: (isScrubbing) {
                                if (!mounted ||
                                    _isVideoScrubbing == isScrubbing) {
                                  return;
                                }

                                setState(() {
                                  _isVideoScrubbing = isScrubbing;
                                });
                              },
                            );
                          }

                          return _SharedMediaImagePage(
                            key: ValueKey('shared-media-image-${item.id}'),
                            item: item,
                            onTap: _toggleChrome,
                            onHold: _showActionsAt,
                            onZoomStateChanged: (isZoomed) {
                              if (!mounted || _isImageZoomed == isZoomed) {
                                return;
                              }

                              setState(() {
                                _isImageZoomed = isZoomed;
                              });
                            },
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ),
              if (_activeVideo case final MediaVideo video)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  // Not over a covered video: there's nothing to control
                  // till it's revealed, and the last video's would show.
                  child: ValueListenableBuilder<Set<int>>(
                    valueListenable: revealedSpoilers,
                    builder: (context, _, controls) => _Chrome(
                      visible:
                          _chromeVisible &&
                          widget.items[_currentIndex].isVideo &&
                          !isSpoilerCovered(
                            widget.items[_currentIndex].spoilerUpload,
                          ),
                      child: controls!,
                    ),
                    child: _ReportsHeight(
                      onHeight: (double height) {
                        if (mounted && height != _controlsHeight) {
                          setState(() => _controlsHeight = height);
                        }
                      },
                      child: ListenableBuilder(
                        listenable: video,
                        builder: (context, _) => _VideoControls(
                          video: video,
                          rate: _rate,
                          onCycleRate: _cycleRate,
                          muted: settings.fullscreenMuted.value,
                          onToggleMuted: () => settings.fullscreenMuted.set(
                            !settings.fullscreenMuted.value,
                          ),
                          autoAdvance: settings.fullscreenAutoAdvance.value,
                          onToggleAutoAdvance: () => settings
                              .fullscreenAutoAdvance
                              .set(!settings.fullscreenAutoAdvance.value),
                        ),
                      ),
                    ),
                  ),
                ),
              if (settings.viewerThumbnails.value && itemCount > 1)
                AnimatedPositioned(
                  key: const ValueKey<String>('thumbnail strip'),
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  left: 0,
                  right: 0,
                  // Right above a video's bar, over the fade on top of it; the
                  // controls keep the bottom inset.
                  bottom: _controlsUnder
                      ? max(0, _controlsHeight - _VideoControls.fade)
                      : 0,
                  child: _Chrome(
                    visible: _chromeVisible && !_isImageZoomed,
                    child: _ThumbnailStrip(
                      items: widget.items,
                      index: _currentIndex,
                      bottomInset: _controlsUnder ? 0 : safe.bottom,
                      onTap: (int index) {
                        if (index != _currentIndex &&
                            _pageController.hasClients) {
                          _pageController.jumpToPage(index);
                        }
                      },
                    ),
                  ),
                ),
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: _Chrome(
                  visible: _chromeVisible,
                  atTop: true,
                  child: Container(
                    padding: EdgeInsets.fromLTRB(
                      safe.left + 12,
                      _keptTopInset(context) + 8,
                      safe.right + 12,
                      28,
                    ),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.black.withValues(alpha: 0.7),
                          Colors.transparent,
                        ],
                      ),
                    ),
                    child: Row(
                      children: [
                        _OverlayButton(
                          onPressed: widget.onClose,
                          child: const Icon(
                            semanticLabel: 'Back',
                            CupertinoIcons.chevron_left,
                            color: Colors.white,
                            size: 18,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: showFileInfo,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  mediaTitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: -0.3,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '${_currentIndex + 1} of $itemCount',
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.65),
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        Frosted(
                          radius: 16,
                          blur: 0,
                          padding: const EdgeInsets.symmetric(horizontal: 2),
                          color: _buttonBacking,
                          borderColor: _buttonBorder,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              for (final SharedMediaViewerAction action
                                  in widget.actions)
                                _buildActionButton(action),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _zoomed(
    Widget Function(BuildContext, Widget) Function(MediaZoomTransition zoom)
    pick,
    Widget layer,
  ) {
    final Object? route = ModalRoute.of(context);
    if (route is! MediaZoomTransition) {
      return layer;
    }
    return pick(route)(context, layer);
  }

  Widget _buildPagedBackdrop() {
    return AnimatedBuilder(
      // A spoiler's backdrop shows once it's revealed.
      animation: Listenable.merge([_pageController, revealedSpoilers]),
      builder: (BuildContext context, Widget? child) {
        final int itemCount = widget.items.length;
        double page = _currentIndex.toDouble();

        if (_pageController.hasClients) {
          final double? pageValue = _pageController.page;
          if (pageValue != null) {
            page = pageValue;
          }
        }

        final int lower = page.floor().clamp(0, itemCount - 1);
        final int upper = page.ceil().clamp(0, itemCount - 1);
        final double t = (page - lower).abs().clamp(0.0, 1.0);

        final ImageProvider<Object>? lowerImage = _backdrop(
          widget.items[lower],
        );
        final ImageProvider<Object>? upperImage = _backdrop(
          widget.items[upper],
        );

        return Stack(
          fit: StackFit.expand,
          children: [
            if (lowerImage != null)
              _buildBlurredBackdrop(lowerImage, upper == lower ? 1 : 1 - t),
            if (upper != lower && upperImage != null)
              _buildBlurredBackdrop(upperImage, t),
          ],
        );
      },
    );
  }

  ImageProvider<Object>? _backdrop(SharedMediaViewerItem item) =>
      isSpoilerCovered(item.spoilerUpload)
      ? null
      : item.thumbnail ?? item.imageProvider;

  /// Looks blurred, but isn't: a blur over the whole screen was redone for
  /// every frame of a playing video and of a swipe, as iOS keeps no copy of
  /// it. A copy of the image a few pixels wide, stretched over the screen
  /// and smoothed, looks the same and draws like any other image.
  Widget _buildBlurredBackdrop(ImageProvider<Object> image, double opacity) {
    return Opacity(
      opacity: opacity,
      child: Image(
        image: ResizeImage.resizeIfNeeded(20, null, image),
        fit: BoxFit.cover,
        filterQuality: FilterQuality.medium,
        gaplessPlayback: true,
        color: Colors.black.withValues(alpha: 0.4),
        colorBlendMode: BlendMode.darken,
      ),
    );
  }

  Widget _buildActionButton(SharedMediaViewerAction action) {
    return Builder(
      builder: (buttonContext) => _OverlayButton(
        bare: true,
        onPressed: action.isBusy || action.isCompleted
            ? null
            : () => action.onPressed(buttonContext),
        // A busy button can't be pressed, but its spinner must stay visible.
        dimmed: action.isCompleted && !action.isBusy,
        child: action.isBusy
            ? _BusyIndicator(progress: action.progress)
            : Icon(
                action.isCompleted
                    ? CupertinoIcons.check_mark_circled_solid
                    : action.icon,
                color: Colors.white,
                size: 18,
                semanticLabel: action.isCompleted ? 'Done' : action.label,
              ),
      ),
    );
  }
}

/// Behind the top bar's buttons: dark, so their white icons and spinners
/// stand out on bright pictures as well as dark ones.
// Not blurred (see Frosted), so dark enough to read over a bright video.
final Color _buttonBacking = Colors.black.withValues(alpha: 0.55);
final Color _buttonBorder = Colors.white.withValues(alpha: 0.12);

/// The viewer's controls: they slide off towards their edge of the screen and
/// fade when not [visible]. All by the same distance, whatever their height,
/// so the thumbnails and the bar below them go as one.
class _Chrome extends StatelessWidget {
  const _Chrome({
    required this.visible,
    required this.child,
    this.atTop = false,
  });

  final bool visible;
  final bool atTop;
  final Widget child;

  static const double _distance = 44;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      ignoring: !visible,
      child: TweenAnimationBuilder<double>(
        tween: Tween<double>(
          end: visible
              ? 0
              : atTop
              ? -_distance
              : _distance,
        ),
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        builder: (context, double dy, child) =>
            Transform.translate(offset: Offset(0, dy), child: child),
        child: AnimatedOpacity(
          opacity: visible ? 1 : 0,
          duration: const Duration(milliseconds: 200),
          child: _RouteChromeFade(child: child),
        ),
      ),
    );
  }
}

class _OverlayButton extends StatelessWidget {
  const _OverlayButton({
    required this.onPressed,
    required this.child,
    this.bare = false,
    this.dimmed,
  });

  final VoidCallback? onPressed;
  final Widget child;
  final bool bare;

  /// Drawn faded; by default when it can't be pressed.
  final bool? dimmed;

  @override
  Widget build(BuildContext context) {
    final Widget content = SizedBox.square(
      dimension: 40,
      child: Center(
        child: Opacity(
          opacity: (dimmed ?? onPressed == null) ? 0.5 : 1,
          child: child,
        ),
      ),
    );

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onPressed,
      child: bare
          ? content
          : Frosted(
              radius: 14,
              blur: 0,
              color: _buttonBacking,
              borderColor: _buttonBorder,
              child: content,
            ),
    );
  }
}

class _BusyIndicator extends StatelessWidget {
  const _BusyIndicator({this.progress});

  final ValueListenable<double?>? progress;

  static const Widget _spinner = CupertinoActivityIndicator(
    radius: 9,
    color: Colors.white,
  );

  @override
  Widget build(BuildContext context) {
    final ValueListenable<double?>? progress = this.progress;
    if (progress == null) {
      return _spinner;
    }
    return ValueListenableBuilder<double?>(
      valueListenable: progress,
      builder: (BuildContext context, double? value, _) => value == null
          ? _spinner
          // Eases between updates, which come in jumps of whole percent
          // or more.
          : ProgressRing(
              value: value,
              size: 18,
              duration: const Duration(milliseconds: 200),
              semanticsLabel: 'Progress',
            ),
    );
  }
}

class _SharedMediaVideoPage extends StatefulWidget {
  const _SharedMediaVideoPage({
    super.key,
    required this.item,
    required this.isActive,
    required this.onTap,
    required this.onScrubStateChanged,
    required this.rate,
    required this.muted,
    required this.autoAdvance,
    required this.onCompleted,
    required this.onActive,
    required this.onGone,
  });

  final double rate;
  final bool muted;
  final bool autoAdvance;

  /// It's the page shown, with this video for the controls.
  final ValueChanged<MediaVideo> onActive;

  /// The page is going, and gives its video back.
  final ValueChanged<MediaVideo> onGone;

  /// The video reached its end; only fires with [autoAdvance] on.
  final VoidCallback onCompleted;
  final SharedMediaViewerItem item;
  final bool isActive;
  final VoidCallback onTap;
  final ValueChanged<bool> onScrubStateChanged;

  @override
  State<_SharedMediaVideoPage> createState() => _SharedMediaVideoPageState();
}

/// Shows the same [MediaVideo] as the inline post, so a video opened from a
/// thread just continues here (with sound, unless it's off in the viewer). Only the page being shown wants
/// it playing; its neighbours just download theirs.
class _SharedMediaVideoPageState extends State<_SharedMediaVideoPage> {
  late final MediaVideo _video = MediaVideo.obtain(
    widget.item.source,
    width: widget.item.width,
    height: widget.item.height,
  );
  StreamSubscription<void>? _completedSub;

  @override
  void initState() {
    super.initState();
    _completedSub = _video.completed.listen((_) {
      if (mounted && widget.isActive && widget.autoAdvance) {
        widget.onCompleted();
      }
    });
    _video.prefetch();
    if (widget.isActive) {
      _activate();
    }
  }

  @override
  void didUpdateWidget(covariant _SharedMediaVideoPage oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (!oldWidget.isActive && widget.isActive) {
      _activate();
    } else if (oldWidget.isActive && !widget.isActive) {
      _deactivate();
    } else if (widget.isActive) {
      if (oldWidget.rate != widget.rate) {
        _video.setRate(widget.rate);
      }
      if (oldWidget.muted != widget.muted) {
        _want();
      }
      if (oldWidget.autoAdvance != widget.autoAdvance) {
        _video.setLoop(!widget.autoAdvance);
      }
    }
  }

  void _activate() {
    // Not while the viewer is building.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.isActive) {
        widget.onActive(_video);
      }
    });
    _video
      ..setRate(widget.rate)
      ..setLoop(!widget.autoAdvance)
      ..restartIfFinished();
    _want();
  }

  void _want() =>
      _video.want(this, audible: !widget.muted, silent: widget.muted);

  /// Back to how inline posts play it.
  void _deactivate() {
    _video
      ..unwant(this)
      ..setRate(1)
      ..setLoop(true);
  }

  @override
  void deactivate() {
    widget.onScrubStateChanged(false);
    super.deactivate();
  }

  @override
  void dispose() {
    unawaited(_completedSub?.cancel());
    if (widget.isActive) {
      _deactivate();
    }
    widget.onGone(_video);
    _video.release(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ImageProvider<Object>? thumbnail = widget.item.thumbnail;
    final int? width = widget.item.width;
    final int? height = widget.item.height;
    final double? aspectRatio = width != null && height != null && height > 0
        ? width / height
        : null;
    final Widget view = MediaVideoView(
      video: _video,
      fit: BoxFit.contain,
      indicatorSize: 34,
      wakelock: true,
      thumbnail: thumbnail == null
          ? const SizedBox.shrink()
          : Image(image: thumbnail, fit: BoxFit.contain, gaplessPlayback: true),
    );
    // In its own box, centred: the viewer's zoom from an inline video
    // scales exactly this box into the post's.
    final Widget content = aspectRatio == null
        ? view
        : Center(
            child: AspectRatio(aspectRatio: aspectRatio, child: view),
          );

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      child: SizedBox.expand(
        child: VideoScrubGesture(
          video: _video,
          onScrubStateChanged: widget.onScrubStateChanged,
          holdToFastForward: true,
          child: SizedBox.expand(child: content),
        ),
      ),
    );
  }
}

String _formatRate(double rate) {
  final String text = rate == rate.roundToDouble()
      ? rate.toStringAsFixed(0)
      : rate.toString();
  return '$text×';
}

/// The bar under a video, with the shade behind it: the viewer's, at the
/// bottom of the screen, so it stays put while videos are swiped past, and
/// works the one shown.
class _VideoControls extends StatelessWidget {
  const _VideoControls({
    required this.video,
    required this.rate,
    required this.onCycleRate,
    required this.muted,
    required this.onToggleMuted,
    required this.autoAdvance,
    required this.onToggleAutoAdvance,
  });

  final MediaVideo video;
  final double rate;
  final VoidCallback onCycleRate;
  final bool muted;
  final VoidCallback onToggleMuted;
  final bool autoAdvance;
  final VoidCallback onToggleAutoAdvance;

  /// How far the darkening reaches above the bar.
  static const double fade = 44;

  @override
  Widget build(BuildContext context) {
    final EdgeInsets safe = MediaQuery.paddingOf(context);
    final Duration duration = video.duration;
    final double max =
        (duration.inMilliseconds <= 0 ? 1 : duration.inMilliseconds).toDouble();

    return Container(
      padding: EdgeInsets.fromLTRB(
        safe.left + 12,
        fade,
        safe.right + 12,
        safe.bottom + 12,
      ),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [Colors.black.withValues(alpha: 0.75), Colors.transparent],
        ),
      ),
      // No backdrop blur: over a playing video it had to be redone for
      // every frame.
      child: Container(
        padding: const EdgeInsets.fromLTRB(8, 8, 18, 8),
        decoration: BoxDecoration(
          color: const Color(0xFF1C1C1E).withValues(alpha: 0.82),
          borderRadius: BorderRadius.circular(28),
          border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
        ),
        child: Row(
          children: [
            GestureDetector(
              onTap: video.togglePlay,
              child: Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: context.accent,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  video.isPlaying
                      ? CupertinoIcons.pause_fill
                      : CupertinoIcons.play_fill,
                  color: Colors.black,
                  size: 17,
                  semanticLabel: video.isPlaying ? 'Pause' : 'Play',
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: ListenableBuilder(
                listenable: video.progressChanged,
                builder: (context, _) {
                  final Duration shown = video.shownPosition;
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          trackHeight: 4,
                          activeTrackColor: context.accent,
                          inactiveTrackColor: Colors.white.withValues(
                            alpha: 0.22,
                          ),
                          // What has loaded, like a stream's buffer.
                          secondaryActiveTrackColor: Colors.white.withValues(
                            alpha: 0.3,
                          ),
                          trackShape: _LoadedTrackShape(video.loaded.value),
                          thumbColor: Colors.white,
                          thumbShape: const RoundSliderThumbShape(
                            enabledThumbRadius: 6,
                          ),
                          overlayShape: SliderComponentShape.noOverlay,
                        ),
                        child: Slider(
                          value: shown.inMilliseconds.toDouble().clamp(0, max),
                          min: 0,
                          max: max,
                          // Live: the picture follows the thumb.
                          onChangeStart: duration > Duration.zero
                              ? (_) => video.scrubStart()
                              : null,
                          onChanged: duration > Duration.zero
                              ? (value) => video.scrubTo(
                                  Duration(milliseconds: value.round()),
                                )
                              : null,
                          onChangeEnd: (_) => video.scrubEnd(),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              formatVideoTime(shown),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              formatVideoTime(duration),
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.65),
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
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
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onToggleMuted,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 6, 6, 6),
                // As wide either way, so the bar beside it stays put.
                child: SizedBox(
                  width: 24,
                  child: Icon(
                    muted
                        ? CupertinoIcons.speaker_slash_fill
                        : CupertinoIcons.speaker_2_fill,
                    size: 19,
                    semanticLabel: muted ? 'Unmute' : 'Mute',
                    color: muted ? context.accent : Colors.white,
                  ),
                ),
              ),
            ),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onCycleRate,
              child: Container(
                width: 46,
                padding: const EdgeInsets.symmetric(vertical: 6),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: rate == 1.0
                      ? Colors.white.withValues(alpha: 0.12)
                      : context.accent.withValues(alpha: 0.25),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  _formatRate(rate),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onToggleAutoAdvance,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 6, 2, 6),
                child: Icon(
                  autoAdvance
                      ? CupertinoIcons.forward_end_fill
                      : CupertinoIcons.repeat,
                  size: 20,
                  semanticLabel: autoAdvance
                      ? 'Plays the next one after this'
                      : 'Plays on repeat',
                  color: autoAdvance ? context.accent : Colors.white,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LoadedTrackShape extends RoundedRectSliderTrackShape {
  const _LoadedTrackShape(this.loaded);

  final List<(double, double)> loaded;

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required TextDirection textDirection,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isDiscrete = false,
    bool isEnabled = false,
    double additionalActiveTrackHeight = 2,
  }) {
    super.paint(
      context,
      offset,
      parentBox: parentBox,
      sliderTheme: sliderTheme,
      enableAnimation: enableAnimation,
      textDirection: textDirection,
      thumbCenter: thumbCenter,
      isDiscrete: isDiscrete,
      isEnabled: isEnabled,
      additionalActiveTrackHeight: additionalActiveTrackHeight,
    );
    final Rect track = getPreferredRect(
      parentBox: parentBox,
      offset: offset,
      sliderTheme: sliderTheme,
      isEnabled: isEnabled,
      isDiscrete: isDiscrete,
    );
    if (thumbCenter.dx >= track.right) {
      return;
    }
    final Canvas canvas = context.canvas;
    final Paint paint = Paint()
      ..color = sliderTheme.secondaryActiveTrackColor ?? Colors.white24;
    canvas
      ..save()
      ..clipRRect(
        RRect.fromLTRBAndCorners(
          thumbCenter.dx,
          track.top,
          track.right,
          track.bottom,
          topRight: Radius.circular(track.height / 2),
          bottomRight: Radius.circular(track.height / 2),
        ),
      );
    for (final (double start, double end) in loaded) {
      canvas.drawRect(
        Rect.fromLTRB(
          track.left + start * track.width,
          track.top,
          track.left + end * track.width,
          track.bottom,
        ),
        paint,
      );
    }
    canvas.restore();
  }
}

class _SharedMediaImagePage extends StatefulWidget {
  const _SharedMediaImagePage({
    super.key,
    required this.item,
    required this.onTap,
    required this.onHold,
    required this.onZoomStateChanged,
  });

  final SharedMediaViewerItem item;
  final VoidCallback onTap;

  /// Held at a point on screen, to offer what the buttons do.
  final void Function(BuildContext page, Offset at) onHold;
  final ValueChanged<bool> onZoomStateChanged;

  @override
  State<_SharedMediaImagePage> createState() => _SharedMediaImagePageState();
}

Size fittedImageSize(Size imageSize, Size screen) {
  final double scale = min(
    1,
    min(screen.width / imageSize.width, screen.height / imageSize.height),
  );
  return imageSize * scale;
}

class _SharedMediaImagePageState extends State<_SharedMediaImagePage>
    with SingleTickerProviderStateMixin {
  Size? _thumbnailSize(BuildContext context) {
    final SharedMediaViewerItem item = widget.item;
    final int? width = item.width;
    final int? height = item.height;
    if (item.thumbnail == null ||
        width == null ||
        height == null ||
        width <= 0 ||
        height <= 0) {
      return null;
    }
    return fittedImageSize(
      Size(width.toDouble(), height.toDouble()),
      MediaQuery.sizeOf(context),
    );
  }

  /// Zoomed into, so it's shown at its full size; till the page goes.
  bool _full = false;
  // It has shown: while it changes size, that stays.
  bool _shown = false;

  void _zoomed() {
    if (!_full && _isZoomedIn) {
      setState(() => _full = true);
    }
  }

  /// On the picture as it's laid out, to keep the zoom on it.
  final GlobalKey _picture = GlobalKey();

  late final ZoomBoundsController _transformationController =
      ZoomBoundsController(
        viewport: () => _sizeOf(context),
        picture: () => _sizeOf(_picture.currentContext),
      );

  static Size? _sizeOf(BuildContext? context) {
    final RenderObject? box = context?.findRenderObject();
    return box is RenderBox && box.hasSize ? box.size : null;
  }

  // Created eagerly: a lazy `late` first read in dispose() would create the
  // ticker on an already deactivated element.
  late final AnimationController _zoomController;
  Animation<Matrix4>? _zoomAnimation;
  Offset _doubleTapPosition = Offset.zero;
  int _pointerCount = 0;

  @override
  void initState() {
    super.initState();
    _transformationController.addListener(_zoomed);
    _zoomController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
    );
  }

  @override
  void dispose() {
    if (_full) {
      // It may take up most of the memory kept for pictures.
      unawaited(widget.item.imageProvider.evict());
    }
    _zoomController.dispose();
    _transformationController.dispose();
    super.dispose();
  }

  bool get _isZoomedIn =>
      _transformationController.value.getMaxScaleOnAxis() > 1.01;

  void _handleDoubleTap() {
    const double zoomScale = 2.5;
    final Matrix4 target = _isZoomedIn
        ? Matrix4.identity()
        : _transformationController.bounded(
            Matrix4.identity()
              ..translateByDouble(
                -_doubleTapPosition.dx * (zoomScale - 1),
                -_doubleTapPosition.dy * (zoomScale - 1),
                0,
                1,
              )
              ..scaleByDouble(zoomScale, zoomScale, 1, 1),
          );

    _zoomAnimation?.removeListener(_onZoomTick);
    _zoomAnimation =
        Matrix4Tween(
            begin: _transformationController.value,
            end: target,
          ).animate(
            CurvedAnimation(parent: _zoomController, curve: Curves.easeOut),
          )
          ..addListener(_onZoomTick);
    _zoomController.forward(from: 0);
  }

  void _onZoomTick() {
    _transformationController.value = _zoomAnimation!.value;
    _updateZoomState();
  }

  void _updateZoomState() {
    widget.onZoomStateChanged(_pointerCount >= 2 || _isZoomedIn);
  }

  void _pointerGone(PointerEvent _) {
    _pointerCount = (_pointerCount - 1).clamp(0, 10);
    _updateZoomState();
  }

  @override
  Widget build(BuildContext context) {
    final ImageProvider<Object> fitted = widget.item.imageFor(context);
    return Listener(
      onPointerDown: (_) {
        _pointerCount++;
        _updateZoomState();
      },
      onPointerUp: _pointerGone,
      onPointerCancel: _pointerGone,
      child: GestureDetector(
        onTap: widget.onTap,
        onLongPressStart: (details) =>
            widget.onHold(context, details.globalPosition),
        onDoubleTapDown: (details) =>
            _doubleTapPosition = details.localPosition,
        onDoubleTap: _handleDoubleTap,
        child: InteractiveViewer(
          transformationController: _transformationController,
          minScale: 1,
          maxScale: 4,
          onInteractionEnd: (_) => _updateZoomState(),
          child: Center(
            child: LoadAgainImage(
              key: _picture,
              image: _full ? widget.item.imageProvider : fitted,
              fit: BoxFit.contain,
              gaplessPlayback: true,
              // Its thumbnail until it's ready, so that there's something to
              // zoom out of the post while it decodes.
              frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
                final Size? size = _thumbnailSize(context);
                if (frame != null || wasSynchronouslyLoaded) {
                  _shown = true;
                }
                if (_shown || size == null) {
                  return child;
                }
                return SizedBox.fromSize(
                  size: size,
                  child: Image(
                    image: widget.item.thumbnail!,
                    fit: BoxFit.contain,
                    gaplessPlayback: true,
                    errorBuilder: (_, _, _) => const SizedBox.shrink(),
                  ),
                );
              },
              loadingBuilder: (context, child, loadingProgress) {
                if (loadingProgress == null || _shown) {
                  return child;
                }

                return Stack(
                  alignment: Alignment.center,
                  children: [
                    child,
                    const CupertinoActivityIndicator(
                      radius: 14,
                      color: Colors.white,
                    ),
                  ],
                );
              },
              errorBuilder: (context, error, stackTrace) {
                if (_full && _shown) {
                  return Image(image: fitted, fit: BoxFit.contain);
                }
                return const Text(
                  'Unable to load image',
                  style: TextStyle(color: Colors.white),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// Shows the viewer's controls only once its route has (nearly) finished
/// opening, and hides them as soon as it starts closing, so they don't
/// sit under the video zooming in and out of its post.
class _RouteChromeFade extends StatelessWidget {
  const _RouteChromeFade({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final Animation<double>? route = ModalRoute.of(context)?.animation;
    if (route == null) {
      return child;
    }
    return AnimatedBuilder(
      animation: route,
      child: child,
      builder: (context, child) => Opacity(
        opacity: ((route.value - 0.7) / 0.3).clamp(0.0, 1.0),
        child: child,
      ),
    );
  }
}

/// A route that opens the viewer by zooming its media out of somewhere
/// (like the inline video it was opened from). Only the media layer zooms;
/// the background fades in place, and the controls fade in at the end
/// ([_RouteChromeFade]). Both keep the same widgets throughout, so the
/// viewer isn't rebuilt mid-transition.
abstract interface class MediaZoomTransition {
  Widget buildMediaZoom(BuildContext context, Widget media);

  Widget buildBackgroundFade(BuildContext context, Widget background);
}

/// Tells [onHeight] its child's height after each layout that changes it.
class _ReportsHeight extends SingleChildRenderObjectWidget {
  const _ReportsHeight({required this.onHeight, super.child});

  final ValueChanged<double> onHeight;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderReportsHeight(onHeight);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderReportsHeight renderObject,
  ) => renderObject.onHeight = onHeight;
}

class _RenderReportsHeight extends RenderProxyBox {
  _RenderReportsHeight(this.onHeight);

  ValueChanged<double> onHeight;
  double? _reported;

  @override
  void performLayout() {
    super.performLayout();
    final double height = size.height;
    if (height != _reported) {
      _reported = height;
      // Not during layout: what it tells rebuilds.
      WidgetsBinding.instance.addPostFrameCallback((_) => onHeight(height));
    }
  }
}

/// A row of every item's thumbnail at the bottom of the viewer, the one shown
/// marked and kept in sight. Scrolling it moves nothing else; tapping one goes
/// to it.
class _ThumbnailStrip extends StatefulWidget {
  const _ThumbnailStrip({
    required this.items,
    required this.index,
    required this.bottomInset,
    required this.onTap,
  });

  final List<SharedMediaViewerItem> items;
  final int index;
  final double bottomInset;
  final ValueChanged<int> onTap;

  @override
  State<_ThumbnailStrip> createState() => _ThumbnailStripState();
}

class _ThumbnailStripState extends State<_ThumbnailStrip> {
  static const double _size = 46;
  static const double _gap = 6;
  static const double _stride = _size + _gap;

  /// Made once the strip's width is known, scrolled with what's shown in
  /// the middle from the start.
  ScrollController? _scroll;

  /// The scroll offset with [index] in the middle of a strip [width] wide,
  /// [sides] being its padding at both ends together.
  double _middleOf(int index, double width, double sides) {
    final double content = sides + widget.items.length * _stride;
    final double middle = sides / 2 + index * _stride + _size / 2 - width / 2;
    return middle.clamp(0, max(0, content - width));
  }

  @override
  void didUpdateWidget(covariant _ThumbnailStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    final ScrollController? scroll = _scroll;
    if (oldWidget.index != widget.index &&
        scroll != null &&
        scroll.hasClients) {
      final ScrollPosition position = scroll.position;
      scroll.animateTo(
        _middleOf(
          widget.index,
          position.viewportDimension,
          position.viewportDimension +
              position.maxScrollExtent -
              widget.items.length * _stride,
        ),
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  void dispose() {
    _scroll?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final EdgeInsets safe = MediaQuery.paddingOf(context);
    return Container(
      padding: EdgeInsets.only(top: 18, bottom: widget.bottomInset + 10),
      // Always one, clear over a video's controls: swapping it for none
      // would make the list anew, back where it started.
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [
            Colors.black.withValues(alpha: widget.bottomInset > 0 ? 0.6 : 0),
            Colors.transparent,
          ],
        ),
      ),
      child: SizedBox(
        height: _size,
        child: LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
            final double sides = safe.left + safe.right + 24;
            final ScrollController scroll = _scroll ??= ScrollController(
              initialScrollOffset: _middleOf(
                widget.index,
                constraints.maxWidth,
                sides,
              ),
            );
            return ListView.builder(
              controller: scroll,
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.only(
                left: safe.left + 12,
                right: safe.right + 12,
              ),
              itemExtent: _stride,
              itemCount: widget.items.length,
              itemBuilder: (BuildContext context, int index) {
                final SharedMediaViewerItem item = widget.items[index];
                final bool current = index == widget.index;
                return Padding(
                  padding: const EdgeInsets.only(right: _gap),
                  child: Semantics(
                    button: true,
                    selected: current,
                    label: '${index + 1} of ${widget.items.length}',
                    child: GestureDetector(
                      onTap: () => widget.onTap(index),
                      child: AnimatedOpacity(
                        opacity: current ? 1 : 0.6,
                        duration: const Duration(milliseconds: 150),
                        child: Container(
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: current
                                  ? Colors.white
                                  : Colors.transparent,
                              width: 2,
                            ),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: ValueListenableBuilder<Set<int>>(
                            valueListenable: revealedSpoilers,
                            builder: (context, _, _) =>
                                isSpoilerCovered(item.spoilerUpload)
                                ? const Icon(
                                    CupertinoIcons.eye_slash,
                                    size: 16,
                                    color: Colors.white70,
                                  )
                                : Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      Image(
                                        image: item.preview,
                                        fit: BoxFit.cover,
                                        gaplessPlayback: true,
                                        errorBuilder: (_, _, _) =>
                                            const SizedBox.shrink(),
                                      ),
                                      if (item.isVideo)
                                        const Align(
                                          alignment: Alignment.bottomRight,
                                          child: Padding(
                                            padding: EdgeInsets.all(3),
                                            child: Icon(
                                              CupertinoIcons.play_fill,
                                              size: 11,
                                              color: Colors.white,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }
}
