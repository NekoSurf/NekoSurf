import 'package:flutter/widgets.dart';

/// Keeps a zoom on the picture, centred in the [InteractiveViewer] and often
/// of another shape than it: the viewer alone lets the empty space around the
/// picture be moved into view.
class ZoomBoundsController extends TransformationController {
  ZoomBoundsController({required this.viewport, required this.picture});

  /// The size of the viewer, and of the picture in it before zooming; null
  /// while they aren't laid out, when nothing is held back.
  final ValueGetter<Size?> viewport;
  final ValueGetter<Size?> picture;

  @override
  set value(Matrix4 newValue) => super.value = bounded(newValue);

  /// [transform], moved as little as it takes to stay on the picture.
  Matrix4 bounded(Matrix4 transform) {
    final Size? viewport = this.viewport();
    final Size? picture = this.picture();
    return viewport == null || picture == null
        ? transform
        : boundedZoom(transform, viewport: viewport, picture: picture);
  }
}

/// [transform] of a [viewport] with a [picture] centred in it, moved so that
/// no side of the picture comes further in than the viewport's edge; along a
/// side on which it's still smaller than the viewport, it stays centred.
Matrix4 boundedZoom(
  Matrix4 transform, {
  required Size viewport,
  required Size picture,
}) {
  final double scale = transform.getMaxScaleOnAxis();

  double bound(double offset, double viewport, double picture) {
    final double centred = viewport * (1 - scale) / 2;
    final double room = (picture * scale - viewport) / 2;
    return room <= 0 ? centred : offset.clamp(centred - room, centred + room);
  }

  return transform.clone()..setTranslationRaw(
    bound(transform.storage[12], viewport.width, picture.width),
    bound(transform.storage[13], viewport.height, picture.height),
    0,
  );
}
