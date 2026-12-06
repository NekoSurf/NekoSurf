import 'package:flutter/material.dart';

/// Fills the box an image or video will be in, until it has something to
/// show, so the space is never blank while it loads.
class MediaPlaceholder extends StatelessWidget {
  const MediaPlaceholder({super.key});

  @override
  Widget build(BuildContext context) =>
      ColoredBox(color: Colors.grey.withValues(alpha: 0.18));
}
