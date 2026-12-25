import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_chan/chan/post.dart';
import 'package:flutter_chan/media/post_thumbnail.dart';
import 'package:flutter_chan/media/shared_media_viewer.dart';
import 'package:flutter_chan/media/video_scrub_gesture.dart';
import 'package:flutter_chan/thread/thread_media_viewer_page.dart';
import 'package:flutter_chan/ui/back_swipe_route.dart';

/// The media in a post the viewer was opened from: it zooms out of this box
/// and, if the same post is still shown when it closes, back into it.
class MediaZoomOrigin {
  const MediaZoomOrigin({
    required this.boxKey,
    required this.postId,
    required this.clipTop,
    required this.aspectRatio,
    this.imageSize,
  });

  /// On the media's box in the post; measured every frame, as it may move.
  final GlobalKey boxKey;
  final int? postId;

  /// Bottom of the thread's title bar: the zoom starts below it, so the
  /// bar stays on top.
  final double clipTop;

  /// The media's own shape, as it's laid out fullscreen.
  final double aspectRatio;

  /// For an image: its size, as the viewer doesn't enlarge small ones.
  final Size? imageSize;

  Rect? get rect {
    final RenderObject? box = boxKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) {
      return null;
    }
    return box.localToGlobal(Offset.zero) & box.size;
  }
}

class ThreadMediaViewerRoute extends MaterialPageRoute<int>
    implements MediaZoomTransition {
  ThreadMediaViewerRoute({
    required List<Post> mediaPosts,
    required int initialIndex,
    MediaZoomOrigin? origin,
    String Function(Post post)? threadFolder,
    ValueChanged<Post>? onShowInThread,
  }) : this._(
         mediaPosts: mediaPosts,
         initialIndex: initialIndex,
         origin: origin,
         threadFolder: threadFolder,
         onShowInThread: onShowInThread,
         currentPost: ValueNotifier<int?>(mediaPosts[initialIndex].no),
       );

  ThreadMediaViewerRoute._({
    required List<Post> mediaPosts,
    required int initialIndex,
    required this.origin,
    required String Function(Post post)? threadFolder,
    required ValueNotifier<int?> currentPost,
    ValueChanged<Post>? onShowInThread,
  }) : _currentPost = currentPost,
       super(
         // Keeps the thread from sliding aside (iOS parallax) while the
         // video zooms out of it, which pulled the zoom left and back.
         fullscreenDialog: true,
         builder: (BuildContext context) => ThreadMediaViewerPage(
           mediaPosts: mediaPosts,
           initialIndex: initialIndex,
           currentPost: currentPost,
           threadFolder: threadFolder,
           onShowInThread: onShowInThread,
         ),
       ) {
    viewedPosts.add(mediaPosts[initialIndex].no);
    currentPost.addListener(() {
      if (currentPost.value case final int post) {
        viewedPosts.add(post);
      }
    });
  }

  final ValueNotifier<int?> _currentPost;

  /// The posts whose media has been on screen, the first one included.
  final Set<int> viewedPosts = <int>{};
  final MediaZoomOrigin? origin;

  @override
  int? get currentResult => _currentPost.value;

  // Like a photo viewer: opened from a post, the media zooms out of its box
  // there, and back into it when closed, while the viewer's background fades
  // in place. It's part of this route (not a Hero, which flies above every
  // route), so the viewer's bars stay above the media and, clipped below it,
  // the thread's title bar too. Otherwise it fades.
  @override
  Duration get transitionDuration => const Duration(milliseconds: 250);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 220);

  // The edge swipe drives the route's animation the way Flutter's
  // Cupertino back gesture does, so the thread shows underneath. Opened
  // from a post, only the media follows the finger (the background fades)
  // and, let go, it flies back into its post, like Photos. Otherwise the
  // whole viewer slides, like iOS's back swipe.

  /// The navigator told of the swipe; told again when it's settled. Kept,
  /// as the route forgets its navigator once it's gone.
  NavigatorState? _gesture;

  /// Whether this swipe moves just the media (decided when it starts).
  bool _swipeZooms = false;

  /// The animation's value when the swipe let go to close, zooming the
  /// media back from where the finger left it.
  double? _flyFrom;

  bool get _swiping => _gesture != null;

  void _swipeStart() {
    if (_gesture != null) {
      return;
    }
    final NavigatorState? navigator = this.navigator;
    if (navigator == null) {
      return;
    }
    _gesture = navigator..didStartUserGesture();
    _swipeZooms = _zoomable;
    _flyFrom = null;
  }

  /// [delta] is the finger's movement as a fraction of the screen width.
  void _swipeUpdate(double delta) {
    if (_gesture == null) {
      return;
    }
    controller!.value -= delta;
  }

  /// [velocity] is in screen widths per second. [takenAway], the viewer stays
  /// (see [BackDragRecognizer]).
  void _swipeEnd(double velocity, {bool takenAway = false}) {
    final NavigatorState? navigator = _gesture;
    if (navigator == null) {
      return;
    }
    final AnimationController controller = this.controller!;
    final bool stay =
        takenAway ||
        (velocity.abs() >= 1 ? velocity <= 0 : controller.value > 0.5);

    if (stay) {
      controller.animateTo(
        1,
        duration: _swipeSettleDuration(1 - controller.value),
        curve: Curves.fastLinearToSlowEaseIn,
      );
    } else {
      if (_swipeZooms) {
        _flyFrom = max(controller.value, 0.01);
      }
      navigator.pop(currentResult);
      if (controller.isAnimating) {
        controller.animateBack(
          0,
          duration: _flyFrom != null
              ? reverseTransitionDuration
              : _swipeSettleDuration(controller.value),
          curve: _flyFrom != null
              ? Curves.easeOutCubic
              : Curves.fastLinearToSlowEaseIn,
        );
      }
    }

    if (controller.isAnimating) {
      late final AnimationStatusListener listener;
      listener = (AnimationStatus status) {
        if (!status.isAnimating) {
          controller.removeStatusListener(listener);
          _swipeDone(navigator);
        }
      };
      controller.addStatusListener(listener);
    } else {
      _swipeDone(navigator);
    }
  }

  // The transition builders read the swipe state every frame; nothing to
  // rebuild.
  void _swipeDone(NavigatorState navigator) {
    if (_gesture != navigator) {
      return;
    }
    navigator.didStopUserGesture();
    _gesture = null;
    _flyFrom = null;
  }

  static Duration _swipeSettleDuration(double distance) =>
      Duration(milliseconds: (300 * distance).round().clamp(80, 300));

  bool get _zoomable {
    final MediaZoomOrigin? origin = this.origin;
    return origin != null &&
        _currentPost.value == origin.postId &&
        origin.rect != null;
  }

  /// Zooming or moving just the media (not fading or sliding the viewer).
  bool get _zooms => _swiping ? _swipeZooms : _zoomable;

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    // The same widgets in every mode; only their values change, so the
    // viewer keeps its state when the mode does (e.g. a swipe starting).
    return AnimatedBuilder(
      animation: animation,
      child: _EdgeSwipeToClose(route: this, child: child),
      builder: (context, page) {
        final double value = animation.value;
        double opacity = 1;
        double slide = 0;
        if (!_zooms) {
          if (_swiping) {
            slide = (1 - value) * MediaQuery.sizeOf(context).width;
          } else {
            opacity = Curves.easeOut.transform(value);
          }
        }
        return Transform.translate(
          offset: Offset(slide, 0),
          child: Opacity(opacity: opacity, child: page),
        );
      },
    );
  }

  @override
  Widget buildBackgroundFade(BuildContext context, Widget background) {
    final Animation<double> animation = this.animation!;
    return AnimatedBuilder(
      animation: animation,
      child: background,
      builder: (context, background) {
        double opacity = 1;
        if (_zooms) {
          opacity = _swiping
              ? animation.value
              : Curves.easeOut.transform(animation.value);
        }
        return Opacity(opacity: opacity.clamp(0.0, 1.0), child: background);
      },
    );
  }

  @override
  Widget buildMediaZoom(BuildContext context, Widget media) {
    final Animation<double> animation = this.animation!;
    return AnimatedBuilder(
      animation: animation,
      child: media,
      builder: (context, media) {
        final Size screen = MediaQuery.sizeOf(context);
        final double value = animation.value;
        final MediaZoomOrigin? origin = this.origin;
        final Rect? from = origin?.rect;
        final Rect full = Offset.zero & screen;

        Widget place(Matrix4 transform, RRect? clip) => ClipRRect(
          clipBehavior: clip == null ? Clip.none : Clip.antiAlias,
          clipper: _RectClipper(clip ?? RRect.fromRectXY(full, 0, 0)),
          child: Transform(transform: transform, child: media),
        );

        if (!_zooms) {
          return place(Matrix4.identity(), null);
        }

        double t = Curves.easeOutCubic.transform(value);
        double shift = 0;
        if (_swiping) {
          final double? flyFrom = _flyFrom;
          if (flyFrom == null || origin == null || from == null) {
            final double dx = (1 - value) * screen.width;
            return place(Matrix4.translationValues(dx, 0, 0), null);
          }
          t = (value / flyFrom).clamp(0.0, 1.0);
          shift = (1 - flyFrom) * screen.width * t;
        }

        if (origin == null || from == null || t >= 1) {
          return place(Matrix4.identity(), null);
        }

        final Rect video = _fullscreenRect(origin, screen);
        // Scaled so the media covers its box in the post, which crops it.
        final double startScale = max(
          from.width / video.width,
          from.height / video.height,
        );
        final double scale = startScale + (1 - startScale) * t;
        final Offset center =
            Offset.lerp(from.center, video.center, t)! + Offset(shift, 0);
        final Matrix4 transform = Matrix4.diagonal3Values(scale, scale, 1)
          ..setTranslationRaw(
            center.dx - scale * video.center.dx,
            center.dy - scale * video.center.dy,
            0,
          );

        final Rect start = Rect.fromLTRB(
          from.left,
          max(from.top, origin.clipTop),
          from.right,
          max(from.bottom, origin.clipTop),
        );
        final Rect clip = Rect.lerp(start, full.shift(Offset(shift, 0)), t)!;
        final double radius = mediaInlineRadius * (1 - t);

        return place(
          transform,
          RRect.fromRectAndRadius(clip, Radius.circular(radius)),
        );
      },
    );
  }

  /// Where the media sits fullscreen: centred, as large as fits, or an image
  /// at most its own size ([SharedMediaViewer] lays them out like that).
  static Rect _fullscreenRect(MediaZoomOrigin origin, Size screen) {
    final Size? imageSize = origin.imageSize;
    if (imageSize != null) {
      final Size fitted = fittedImageSize(imageSize, screen);
      return Rect.fromCenter(
        center: screen.center(Offset.zero),
        width: fitted.width,
        height: fitted.height,
      );
    }
    final double aspectRatio = origin.aspectRatio;
    double width = screen.width;
    double height = width / aspectRatio;
    if (height > screen.height) {
      height = screen.height;
      width = height * aspectRatio;
    }
    return Rect.fromCenter(
      center: screen.center(Offset.zero),
      width: width,
      height: height,
    );
  }

  @override
  void dispose() {
    final NavigatorState? gesture = _gesture;
    if (gesture != null) {
      _swipeDone(gesture);
    }
    _currentPost.dispose();
    super.dispose();
  }
}

/// The back swipe from the left edge: the viewer follows the finger and
/// closes or snaps back on release, like iOS's own.
class _EdgeSwipeToClose extends StatelessWidget {
  const _EdgeSwipeToClose({required this.route, required this.child});

  final ThreadMediaViewerRoute route;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    double width() => MediaQuery.sizeOf(context).width;

    return Stack(
      children: [
        child,
        Positioned(
          left: 0,
          top: 0,
          bottom: 0,
          width: VideoScrubGesture.edgeInset,
          child: RawGestureDetector(
            behavior: HitTestBehavior.translucent,
            gestures: <Type, GestureRecognizerFactory>{
              BackDragRecognizer:
                  GestureRecognizerFactoryWithHandlers<BackDragRecognizer>(
                    BackDragRecognizer.new,
                    (BackDragRecognizer drag) => drag
                      ..gestureSettings = MediaQuery.maybeGestureSettingsOf(
                        context,
                      )
                      ..onStart = ((_) => route._swipeStart())
                      ..onUpdate = ((DragUpdateDetails details) {
                        route._swipeUpdate(details.primaryDelta! / width());
                      })
                      ..onEnd = ((DragEndDetails details) {
                        route._swipeEnd(
                          (details.primaryVelocity ?? 0) / width(),
                          takenAway: drag.takenAway,
                        );
                      })
                      // Only a drag that started has a swipe to settle.
                      ..onCancel = (() => route._swipeEnd(0)),
                  ),
            },
          ),
        ),
      ],
    );
  }
}

class _RectClipper extends CustomClipper<RRect> {
  const _RectClipper(this.rect);

  final RRect rect;

  @override
  RRect getClip(Size size) => rect;

  @override
  bool shouldReclip(_RectClipper oldClipper) => oldClipper.rect != rect;
}
