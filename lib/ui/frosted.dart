import 'dart:ui';

import 'package:flutter/cupertino.dart';
import 'package:flutter_chan/ui/colors.dart';

/// A surface that floats over the page: see-through, with what's behind it
/// blurred, or just tinted when [blur] is 0.
class Frosted extends StatelessWidget {
  const Frosted({
    super.key,
    required this.radius,
    required this.color,
    required this.child,
    this.borderColor,
    this.shadow = false,
    this.blur = 24,
    this.padding,
    this.fadesWithRoute = false,
    this.fade,
  });

  /// The tint of a popup, solid enough to read over anything.
  static Color panel(BuildContext context) =>
      DashColors.card(context).withValues(alpha: context.isDark ? 0.72 : 0.85);

  final double radius;
  final Color color;
  final Color? borderColor;

  /// A soft shadow under it, so it floats without a blur; only with [blur]
  /// 0, as a blur clips to its shape.
  final bool shadow;
  final double blur;
  final EdgeInsetsGeometry? padding;
  final Widget child;

  /// Comes and goes with the popup it's in. A blur can't see through a fade
  /// around it, so the page would show sharp until the fade ended: this fades
  /// the blur and the tint instead.
  final bool fadesWithRoute;

  /// Like [fadesWithRoute], for something that isn't a route: fades the blur
  /// and the tint along with this animation.
  final Animation<double>? fade;

  Widget _surface(bool isDark, double shown) {
    final Color? border = borderColor;
    final Widget surface = Container(
      padding: padding,
      decoration: BoxDecoration(
        color: color.withValues(alpha: color.a * shown),
        borderRadius: BorderRadius.circular(radius),
        border: border == null
            ? null
            : Border.all(color: border.withValues(alpha: border.a * shown)),
        boxShadow: shadow && blur == 0
            ? [
                BoxShadow(
                  color: const Color(
                    0xFF000000,
                  ).withValues(alpha: (isDark ? 0.45 : 0.14) * shown),
                  blurRadius: 18,
                  offset: const Offset(0, 6),
                ),
              ]
            : null,
      ),
      child: Opacity(opacity: shown, child: child),
    );
    // Bars that stay on screen don't blur: a blur is drawn again with every
    // frame, and over playing videos that's every frame there is, which
    // kept the phone busy and warm in threads.
    if (blur == 0) {
      return surface;
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: blur * shown, sigmaY: blur * shown),
        child: surface,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final Animation<double>? route =
        fade ?? (fadesWithRoute ? ModalRoute.of(context)?.animation : null);
    if (route == null) {
      return _surface(context.isDark, 1);
    }

    return AnimatedBuilder(
      animation: route,
      builder: (BuildContext context, _) =>
          _surface(context.isDark, Curves.easeOutCubic.transform(route.value)),
    );
  }
}
