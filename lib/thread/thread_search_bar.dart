import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter_chan/thread/thread_digest.dart';
import 'package:flutter_chan/thread/thread_search.dart';
import 'package:flutter_chan/ui/colors.dart';
import 'package:flutter_chan/ui/frosted.dart';

/// A bar to find posts in a thread, at the bottom of the screen and above
/// the keyboard: what's typed is found at once; with Apple Intelligence,
/// posts with related words are found after, and a question can be asked.
///
/// [onResults] is told what's found; [onGoTo] the post to show, as the
/// arrows step through them; [onAsk] the question and the posts to answer
/// it from; [onClose] that it's done.
class ThreadSearchBar extends StatefulWidget {
  const ThreadSearchBar({
    super.key,
    required this.search,
    required this.canAsk,
    required this.onResults,
    required this.onGoTo,
    required this.onAsk,
    required this.onClose,
  });

  final ThreadSearch search;

  /// Whether Apple Intelligence can widen the search and answer questions.
  final bool canAsk;
  final void Function(SearchResults results) onResults;
  final void Function(int post) onGoTo;
  final void Function(String question, List<int> places) onAsk;
  final VoidCallback onClose;

  @override
  State<ThreadSearchBar> createState() => ThreadSearchBarState();
}

class ThreadSearchBarState extends State<ThreadSearchBar> {
  final TextEditingController _text = TextEditingController();
  final FocusNode _focus = FocusNode();

  SearchResults _results = (exact: const <int>[], related: const <int>[]);
  List<String> _keywords = const <String>[];

  /// Which of the results is shown, in [_all]; -1 before the first.
  int _current = -1;
  Timer? _widenSoon;
  bool _widening = false;

  /// Which search the keywords being worked out are for, so an older
  /// answer doesn't replace a newer one.
  int _searchCount = 0;

  List<int> get _all => <int>[..._results.exact, ..._results.related];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _focus.requestFocus();
      }
    });
  }

  /// Takes the keyboard again, as ⌘F does with the bar already open.
  void focus() => _focus.requestFocus();

  @override
  void dispose() {
    _widenSoon?.cancel();
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onChanged(String query) {
    _widenSoon?.cancel();
    final int count = ++_searchCount;
    final List<int> exact = widget.search.exact(query);
    setState(() {
      _results = (exact: exact, related: const <int>[]);
      _keywords = const <String>[];
      _current = -1;
      _widening = false;
    });
    widget.onResults(_results);
    if (!widget.canAsk || query.trim().length < 3) {
      return;
    }
    // Once typing pauses: the model takes about a second.
    _widenSoon = Timer(const Duration(milliseconds: 700), () async {
      setState(() => _widening = true);
      final List<String> keywords = await ThreadDigester.instance.keywords(
        widget.search.thread,
        query,
      );
      if (!mounted || count != _searchCount) {
        return;
      }
      final List<int> related = widget.search.related(<String>[
        ...searchTerms(query),
        ...keywords,
      ], except: exact.toSet());
      setState(() {
        _widening = false;
        _keywords = keywords;
        _results = (exact: exact, related: related);
      });
      widget.onResults(_results);
    });
  }

  void _step(int by) {
    final List<int> all = _all;
    if (all.isEmpty) {
      return;
    }
    setState(() {
      _current = _current < 0
          ? (by > 0 ? 0 : all.length - 1)
          : (_current + by) % all.length;
    });
    HapticFeedback.selectionClick();
    widget.onGoTo(all[_current]);
  }

  void _ask() {
    final String question = _text.text.trim();
    if (question.isEmpty) {
      return;
    }
    _focus.unfocus();
    widget.onAsk(question, widget.search.placesToAsk(_results));
  }

  @override
  Widget build(BuildContext context) {
    final List<int> all = _all;
    final bool typed = _text.text.trim().isNotEmpty;
    final Color muted = DashColors.muted(context);
    final bool isRelated =
        _current >= _results.exact.length && _current < all.length;
    final String count = !typed
        ? ''
        : all.isEmpty
        ? (_widening ? '' : 'None')
        : _current < 0
        ? '${_results.exact.length}'
              '${_results.related.isEmpty ? '' : ' +${_results.related.length}'}'
        : '${_current + 1} of ${all.length}';
    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): widget.onClose,
        const SingleActivator(LogicalKeyboardKey.enter, shift: true): () =>
            _step(-1),
        const SingleActivator(LogicalKeyboardKey.arrowDown, meta: true): () =>
            _step(1),
        const SingleActivator(LogicalKeyboardKey.arrowUp, meta: true): () =>
            _step(-1),
      },
      child: Frosted(
        radius: 22,
        // Stays over the thread's videos: not blurred, see Frosted.
        blur: 0,
        shadow: true,
        color: DashColors.card(context).withValues(alpha: 0.96),
        borderColor: DashColors.border(context),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 6, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: CupertinoSearchTextField(
                      controller: _text,
                      focusNode: _focus,
                      placeholder: widget.canAsk
                          ? 'Find or ask'
                          : 'Find in thread',
                      backgroundColor: DashColors.card(context),
                      onChanged: _onChanged,
                      onSubmitted: (_) {
                        _step(1);
                        _focus.requestFocus();
                      },
                      suffixMode: OverlayVisibilityMode.never,
                    ),
                  ),
                  const SizedBox(width: 8),
                  ConstrainedBox(
                    constraints: const BoxConstraints(minWidth: 44),
                    child: _widening && all.isEmpty
                        ? const CupertinoActivityIndicator(radius: 8)
                        : Text(
                            count,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 13,
                              fontFeatures: const <FontFeature>[
                                FontFeature.tabularFigures(),
                              ],
                              color: muted,
                            ),
                          ),
                  ),
                  _BarButton(
                    icon: CupertinoIcons.chevron_up,
                    onPressed: all.isEmpty ? null : () => _step(-1),
                  ),
                  _BarButton(
                    icon: CupertinoIcons.chevron_down,
                    onPressed: all.isEmpty ? null : () => _step(1),
                  ),
                  if (widget.canAsk)
                    _BarButton(
                      icon: CupertinoIcons.sparkles,
                      color: context.accent,
                      onPressed: typed ? _ask : null,
                    ),
                  CupertinoButton(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(44, 36),
                    onPressed: widget.onClose,
                    child: Text(
                      'Done',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: context.accent,
                      ),
                    ),
                  ),
                ],
              ),
              // Always there while searching, so the bar doesn't grow under
              // a finger when related words come in.
              if (typed && widget.canAsk)
                Padding(
                  padding: const EdgeInsets.fromLTRB(6, 6, 6, 0),
                  child: Text(
                    !_widening && _keywords.isEmpty
                        ? ''
                        : _widening
                        ? 'Looking for related words…'
                        : isRelated
                        ? 'Related: has ${_keywordsIn(all[_current])}'
                        : _results.related.isEmpty
                        ? 'Nothing more with related words'
                        : _results.exact.isEmpty
                        ? '+${_results.related.length} with related words'
                        : '+${_results.related.length} with related words, '
                              'after the ${_results.exact.length} with yours',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12.5, color: muted),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// The keywords [post] has, to say why it was found.
  String _keywordsIn(int post) {
    final String text = searchableText(widget.search.thread.post(post)!);
    final List<String> found = <String>[
      for (final String keyword in <String>[
        ...searchTerms(_text.text),
        ..._keywords,
      ])
        if (keyword.split(' ').every(text.contains)) keyword,
    ];
    return found.toSet().take(4).join(', ');
  }
}

class _BarButton extends StatelessWidget {
  const _BarButton({required this.icon, this.onPressed, this.color});

  final IconData icon;
  final VoidCallback? onPressed;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return CupertinoButton(
      padding: EdgeInsets.zero,
      minimumSize: const Size(36, 36),
      onPressed: onPressed,
      child: Icon(
        icon,
        size: 20,
        color: onPressed == null
            ? DashColors.muted(context).withValues(alpha: 0.4)
            : color ?? DashColors.text(context),
      ),
    );
  }
}
