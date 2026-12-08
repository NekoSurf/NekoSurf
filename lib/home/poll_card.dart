import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter_chan/home/polls.dart';
import 'package:flutter_chan/settings/app_icon.dart';
import 'package:flutter_chan/ui/colors.dart';
import 'package:flutter_chan/ui/dash_widgets.dart';
import 'package:flutter_chan/ui/toast.dart';

/// A poll from the developer, at the top of the Boards tab while one runs
/// (and for a few days after, with its results). Tapping an answer votes;
/// tapping another changes the vote, until the poll ends. The cross hides
/// it for good.
class PollCard extends StatefulWidget {
  const PollCard({super.key, required this.polls, this.reloadKey});

  final Polls polls;

  /// When it changes (the Boards tab is pulled to refresh), the poll is
  /// asked for again.
  final Object? reloadKey;

  @override
  State<PollCard> createState() => _PollCardState();
}

class _PollCardState extends State<PollCard> {
  Poll? _poll;

  /// The option being voted for, till the server answers.
  String? _voting;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(PollCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.reloadKey != widget.reloadKey) {
      _load();
    }
  }

  Future<void> _load() async {
    final Poll? poll = await widget.polls.current();
    if (mounted) {
      setState(() => _poll = poll);
    }
  }

  Future<void> _vote(Poll poll, PollOption option) async {
    if (poll.ended || _voting != null || poll.mine == option.id) {
      return;
    }
    HapticFeedback.selectionClick();
    setState(() => _voting = option.id);
    try {
      final Poll updated = await widget.polls.vote(poll, option.id);
      if (mounted) {
        setState(() => _poll = updated);
      }
    } on Exception {
      if (mounted) {
        showToast(context, "Couldn't send your vote");
      }
    } finally {
      if (mounted) {
        setState(() => _voting = null);
      }
    }
  }

  Future<void> _dismiss(Poll poll) async {
    setState(() => _poll = null);
    await Polls.dismiss(poll);
  }

  @override
  Widget build(BuildContext context) {
    final Poll? poll = _poll;
    if (poll == null) {
      return const SizedBox.shrink();
    }
    final bool pictures = poll.options.every((o) => o.hasPicture);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: DashCard(
        padding: const EdgeInsets.fromLTRB(16, 12, 6, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          poll.ended ? 'POLL · ENDED' : 'POLL',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.8,
                            color: context.accent,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          poll.question,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: DashColors.text(context),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                CupertinoButton(
                  padding: const EdgeInsets.all(8),
                  minimumSize: const Size(36, 36),
                  onPressed: () => _dismiss(poll),
                  child: Semantics(
                    label: 'Hide this poll',
                    child: Icon(
                      CupertinoIcons.xmark,
                      size: 16,
                      color: DashColors.muted(context),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.only(right: 10),
              child: pictures
                  ? _pictureOptions(poll)
                  : Column(
                      children: [
                        for (final PollOption o in poll.options)
                          _PollRow(
                            poll: poll,
                            option: o,
                            voting: _voting == o.id,
                            onTap: () => _vote(poll, o),
                          ),
                      ],
                    ),
            ),
            const SizedBox(height: 10),
            Text(
              _footer(poll),
              style: TextStyle(fontSize: 12, color: DashColors.muted(context)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _pictureOptions(Poll poll) => LayoutBuilder(
    builder: (context, constraints) {
      const double width = _PollIcon.width;
      final int perRow = ((constraints.maxWidth + 8) ~/ (width + 8)).clamp(
        1,
        poll.options.length,
      );
      final double spacing = perRow > 1
          ? (constraints.maxWidth - perRow * width) / (perRow - 1)
          : 0;
      return Wrap(
        spacing: spacing.clamp(0, 24),
        runSpacing: 12,
        children: [
          for (final PollOption o in poll.options)
            _PollIcon(
              poll: poll,
              option: o,
              server: widget.polls.server,
              voting: _voting == o.id,
              onTap: () => _vote(poll, o),
            ),
        ],
      );
    },
  );

  String _footer(Poll poll) {
    final int voters = poll.voters;
    final String votes = '$voters ${voters == 1 ? 'vote' : 'votes'}';
    if (poll.ended) {
      return votes;
    }
    final Duration left = poll.ends.difference(DateTime.now());
    final String ends = left.inDays >= 1
        ? 'Ends in ${left.inDays} ${left.inDays == 1 ? 'day' : 'days'}'
        : left.inHours >= 1
        ? 'Ends in ${left.inHours} ${left.inHours == 1 ? 'hour' : 'hours'}'
        : 'Ends soon';
    if (poll.mine == null) {
      return '$ends · Tap one to vote, then see the results';
    }
    return '$votes · $ends · Tap another to change it';
  }
}

String _percent(Poll poll, PollOption option) =>
    '${(poll.share(option.id) * 100).round()}%';

/// An answer with a picture, ringed when it's this install's vote, its
/// name, and its share once the results show.
class _PollIcon extends StatelessWidget {
  const _PollIcon({
    required this.poll,
    required this.option,
    required this.server,
    required this.voting,
    required this.onTap,
  });

  final Poll poll;
  final PollOption option;
  final String server;
  final bool voting;
  final VoidCallback onTap;

  static const double width = 64;

  Widget _picture(BuildContext context) {
    const double size = 54;
    final String? image = option.image;
    if (image == null) {
      return Image.asset(
        AppIcon.byId(option.icon).picture,
        width: size,
        height: size,
        filterQuality: FilterQuality.medium,
      );
    }
    return Image.network(
      '$server$image',
      width: size,
      height: size,
      filterQuality: FilterQuality.medium,
      // Till it loads, or if it can't: a blank tile.
      frameBuilder: (context, child, frame, _) =>
          frame == null ? _blank(context, size) : child,
      errorBuilder: (context, _, _) => _blank(context, size),
    );
  }

  static Widget _blank(BuildContext context, double size) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: DashColors.border(context),
      borderRadius: BorderRadius.circular(13),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final bool mine = poll.mine == option.id;
    final bool results = poll.results != null;
    final Color accent = context.accent;
    return Semantics(
      button: !poll.ended,
      selected: mine,
      label: results
          ? '${option.title}, ${_percent(poll, option)}'
          : option.title,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: width,
          child: Column(
            children: [
              Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(17),
                  border: Border.all(
                    color: mine || voting ? accent : const Color(0x00000000),
                    width: 2,
                  ),
                ),
                child: _picture(context),
              ),
              const SizedBox(height: 4),
              Text(
                option.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: mine ? FontWeight.w700 : FontWeight.w500,
                  color: mine ? accent : DashColors.text(context),
                ),
              ),
              if (results) ...[
                const SizedBox(height: 4),
                _Bar(share: poll.share(option.id), mine: mine, height: 4),
                const SizedBox(height: 2),
                Text(
                  _percent(poll, option),
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: DashColors.muted(context),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// An answer in words: a row, filled as far as its share once the results
/// show.
class _PollRow extends StatelessWidget {
  const _PollRow({
    required this.poll,
    required this.option,
    required this.voting,
    required this.onTap,
  });

  final Poll poll;
  final PollOption option;
  final bool voting;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final bool mine = poll.mine == option.id;
    final bool results = poll.results != null;
    final Color accent = context.accent;
    return Semantics(
      button: !poll.ended,
      selected: mine,
      label: results
          ? '${option.title}, ${_percent(poll, option)}'
          : option.title,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: mine || voting ? accent : DashColors.border(context),
                width: mine || voting ? 2 : 1,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              children: [
                if (results)
                  Positioned.fill(
                    child: FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: poll.share(option.id),
                      child: ColoredBox(
                        color: accent.withValues(alpha: mine ? 0.22 : 0.1),
                      ),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          option.title,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: mine
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: DashColors.text(context),
                          ),
                        ),
                      ),
                      if (results)
                        Text(
                          _percent(poll, option),
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: DashColors.muted(context),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Bar extends StatelessWidget {
  const _Bar({required this.share, required this.mine, required this.height});

  final double share;
  final bool mine;
  final double height;

  @override
  Widget build(BuildContext context) {
    final Color accent = context.accent;
    return ClipRRect(
      borderRadius: BorderRadius.circular(height),
      child: SizedBox(
        height: height,
        child: Stack(
          children: [
            Positioned.fill(
              child: ColoredBox(color: DashColors.border(context)),
            ),
            FractionallySizedBox(
              widthFactor: share.clamp(0, 1),
              child: ColoredBox(
                color: mine ? accent : accent.withValues(alpha: 0.5),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
