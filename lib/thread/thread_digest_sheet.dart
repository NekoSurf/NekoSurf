import 'dart:async';

import 'package:app_settings/app_settings.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_chan/thread/thread_digest.dart';
import 'package:flutter_chan/thread/thread_posts.dart';
import 'package:flutter_chan/ui/colors.dart';
import 'package:flutter_chan/ui/dash_dialogs.dart';
import 'package:flutter_chan/ui/dash_widgets.dart';
import 'package:modal_bottom_sheet/modal_bottom_sheet.dart';

/// Sums up [thread] in a sheet over [context], as the model writes it.
/// Tapping a point closes the sheet and tells [onGoToPost] the post it's
/// from.
Future<void> showThreadDigest(
  BuildContext context, {
  required ThreadPosts thread,
  required DigestAvailability availability,
  required void Function(int post) onGoToPost,
}) {
  return showCupertinoModalBottomSheet<void>(
    expand: false,
    context: context,
    builder: (BuildContext sheet) => _DigestSheet(
      thread: thread,
      availability: availability,
      onGoToPost: (int post) {
        Navigator.of(sheet).pop();
        onGoToPost(post);
      },
    ),
  );
}

/// Answers [question] about [thread] in a sheet over [context], from the
/// posts at [places], as the model writes it; like [showThreadDigest].
Future<void> showThreadAnswer(
  BuildContext context, {
  required ThreadPosts thread,
  required String question,
  required List<int> places,
  required void Function(int post) onGoToPost,
}) {
  return showCupertinoModalBottomSheet<void>(
    expand: false,
    context: context,
    builder: (BuildContext sheet) => _DigestSheet(
      thread: thread,
      availability: DigestAvailability.available,
      question: question,
      places: places,
      onGoToPost: (int post) {
        Navigator.of(sheet).pop();
        onGoToPost(post);
      },
    ),
  );
}

class _DigestSheet extends StatefulWidget {
  const _DigestSheet({
    required this.thread,
    required this.availability,
    required this.onGoToPost,
    this.question,
    this.places = const <int>[],
  });

  final ThreadPosts thread;

  /// The question to answer, rather than summing the thread up, from the
  /// posts at [places].
  final String? question;
  final List<int> places;
  final DigestAvailability availability;
  final void Function(int post) onGoToPost;

  @override
  State<_DigestSheet> createState() => _DigestSheetState();
}

class _DigestSheetState extends State<_DigestSheet> {
  StreamSubscription<ThreadDigest>? _digesting;
  ThreadDigest? _digest;
  DigestFailure? _failure;
  bool _done = false;

  /// How many posts the thread had when the digest shown was made, if it
  /// was made before the sheet opened.
  int? _madeWith;

  @override
  void initState() {
    super.initState();
    if (widget.availability != DigestAvailability.available) {
      return;
    }
    final made = widget.question == null
        ? ThreadDigester.instance.made(widget.thread)
        : null;
    if (made != null) {
      _digest = made.digest;
      _madeWith = made.posts;
      _done = true;
    } else {
      _start();
    }
  }

  void _start() {
    _digesting?.cancel();
    setState(() {
      _digest = null;
      _failure = null;
      _done = false;
      _madeWith = null;
    });
    final String? question = widget.question;
    _digesting =
        (question == null
                ? ThreadDigester.instance.digest(widget.thread)
                : ThreadDigester.instance.ask(
                    widget.thread,
                    question,
                    widget.places,
                  ))
            .listen(
              (ThreadDigest digest) => setState(() => _digest = digest),
              onError: (Object error) => setState(() {
                _failure = error is DigestFailure
                    ? error
                    : DigestFailure('failed', '$error');
                _done = true;
              }),
              onDone: () => setState(() => _done = true),
            );
  }

  @override
  void dispose() {
    _digesting?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
          child: DashCard(
            radius: 28,
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(CupertinoIcons.sparkles, color: context.accent),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        widget.question == null ? 'Summary' : 'Answer',
                        style: TextStyle(
                          fontSize: 21,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.4,
                          color: DashColors.text(context),
                        ),
                      ),
                    ),
                    if (!_done && _failure == null && _digest != null)
                      const CupertinoActivityIndicator()
                    else if (_done && _failure == null && _digest != null)
                      CupertinoButton(
                        padding: EdgeInsets.zero,
                        minimumSize: const Size(32, 32),
                        onPressed: _start,
                        child: Icon(
                          CupertinoIcons.arrow_clockwise,
                          color: DashColors.muted(context),
                          size: 20,
                        ),
                      ),
                  ],
                ),
                if (widget.question case final String question) ...[
                  const SizedBox(height: 6),
                  Text(
                    question,
                    style: TextStyle(
                      fontSize: 14.5,
                      fontStyle: FontStyle.italic,
                      color: DashColors.muted(context),
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                Flexible(child: SingleChildScrollView(child: _body(context))),
                const SizedBox(height: 14),
                Text(
                  widget.question == null
                      ? 'Made on your iPhone by Apple Intelligence, from the '
                            'posts with the most replies. It can get things '
                            'wrong.'
                      : 'Made on your iPhone by Apple Intelligence, from the '
                            'posts the search found and those around them. It '
                            'can get things wrong.',
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.35,
                    color: DashColors.muted(context),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _body(BuildContext context) {
    final TextStyle text = TextStyle(
      fontSize: 15.5,
      height: 1.4,
      color: DashColors.text(context),
    );
    final TextStyle muted = text.copyWith(color: DashColors.muted(context));
    switch (widget.availability) {
      case DigestAvailability.notEnabled:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Turn on Apple Intelligence in Settings to sum up threads '
              'here, on your iPhone.',
              style: muted,
            ),
            const SizedBox(height: 16),
            DashDialogAction(
              isDefaultAction: true,
              onPressed: () =>
                  AppSettings.openAppSettings(type: AppSettingsType.settings),
              child: const Text('Open Settings'),
            ),
          ],
        );
      case DigestAvailability.notReady:
        return Text(
          'Apple Intelligence is still getting ready on your iPhone. Try '
          'again in a little while.',
          style: muted,
        );
      case DigestAvailability.unsupported:
        return Text("Summaries aren't available on this phone.", style: muted);
      case DigestAvailability.available:
        break;
    }
    final DigestFailure? failure = _failure;
    final ThreadDigest? digest = _digest;
    if (failure != null && (digest == null || digest.isEmpty)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(_failureMessage(failure), style: muted),
          if (failure.code == 'failed' || failure.code == 'unavailable') ...[
            const SizedBox(height: 16),
            DashDialogAction(
              isDefaultAction: true,
              onPressed: _start,
              child: const Text('Try again'),
            ),
          ],
        ],
      );
    }
    if (digest == null || digest.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Row(
          children: [
            const CupertinoActivityIndicator(),
            const SizedBox(width: 12),
            Text('Reading the thread…', style: muted),
          ],
        ),
      );
    }
    final int? madeWith = _madeWith;
    final int since = madeWith == null
        ? 0
        : widget.thread.posts.length - madeWith;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (since > 0)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
              since == 1
                  ? 'Made before the last post: tap ↻ to sum it up again.'
                  : 'Made before the last $since posts: tap ↻ to sum it up '
                        'again.',
              style: muted.copyWith(fontSize: 13.5),
            ),
          ),
        if (digest.overview.isNotEmpty)
          Text(
            digest.overview,
            style: text.copyWith(fontWeight: FontWeight.w600),
          ),
        for (final DigestPoint point in digest.points)
          _Point(
            point: point,
            label: point.post == null
                ? null
                : widget.thread.labelOf(point.post!),
            style: text,
            onTap: point.post == null
                ? null
                : () => widget.onGoToPost(point.post!),
          ),
      ],
    );
  }

  String _failureMessage(DigestFailure failure) => switch (failure.code) {
    'refused' when widget.question != null =>
      "Apple Intelligence wouldn't answer that.",
    'refused' => "Apple Intelligence wouldn't sum up this thread.",
    'language' => "Apple Intelligence doesn't know this thread's language yet.",
    'tooLong' when widget.question != null =>
      'Too much was found to answer from: try fewer words.',
    'tooLong' => 'This thread is too long to sum up.',
    'unavailable' => "Apple Intelligence isn't ready yet. Try again soon.",
    _ when widget.question != null => "Couldn't answer that.",
    _ => "Couldn't sum up this thread.",
  };
}

class _Point extends StatelessWidget {
  const _Point({
    required this.point,
    required this.label,
    required this.style,
    required this.onTap,
  });

  final DigestPoint point;
  final String? label;
  final TextStyle style;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final String? label = this.label;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 8, right: 10),
              child: Container(
                width: 5,
                height: 5,
                decoration: BoxDecoration(
                  color: context.accent,
                  shape: BoxShape.circle,
                ),
              ),
            ),
            Expanded(child: Text(point.text, style: style)),
            if (label != null)
              Padding(
                padding: const EdgeInsets.only(left: 8, top: 1),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: context.accent.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: context.accent,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
