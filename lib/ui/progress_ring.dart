import 'package:flutter/material.dart';

/// How far along something is, as a white ring over media, easing between
/// updates over [duration], as they come in jumps.
class ProgressRing extends StatelessWidget {
  const ProgressRing({
    super.key,
    required this.value,
    required this.size,
    required this.duration,
    this.semanticsLabel,
  });

  /// From 0 to 1.
  final double value;
  final double size;
  final Duration duration;

  /// Read out with the percent, if given.
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(end: value),
      duration: duration,
      curve: Curves.easeOut,
      builder: (BuildContext context, double value, _) => SizedBox.square(
        dimension: size,
        child: CircularProgressIndicator(
          value: value,
          strokeWidth: 2.2,
          strokeCap: StrokeCap.round,
          color: Colors.white,
          backgroundColor: Colors.white.withValues(alpha: 0.25),
          semanticsLabel: semanticsLabel,
          semanticsValue: semanticsLabel == null
              ? null
              : '${(value * 100).round()}%',
        ),
      ),
    );
  }
}
