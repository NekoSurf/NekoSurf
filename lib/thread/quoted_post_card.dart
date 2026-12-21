import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_chan/chan/api.dart';
import 'package:flutter_chan/chan/post.dart';
import 'package:flutter_chan/thread/thread_page_post.dart';
import 'package:flutter_chan/thread/thread_posts.dart';
import 'package:flutter_chan/ui/colors.dart';
import 'package:flutter_chan/ui/frosted.dart';
import 'package:flutter_chan/ui/reload.dart';

/// Where a card's "Show in thread" goes: whether a post is in the list behind
/// it, and going to it there once the cards are closed.
class QuoteJump {
  const QuoteJump({required this.canGo, required this.go});

  final bool Function(int post) canGo;
  final void Function(int post) go;
}

const String _cardRoute = 'quoted-post-card';

/// Shows the quoted [post] in a card over what's on screen, which stays where
/// it was. A quote in the card opens another on top; back, a tap outside or a
/// swipe to the right closes one. With [jump], the card can go to the post in
/// the list behind.
Future<void> showQuotedPost(
  BuildContext context, {
  required int post,
  required ThreadPosts thread,
  QuoteJump? jump,
}) {
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close',
    barrierColor: Colors.black.withValues(alpha: 0.45),
    routeSettings: const RouteSettings(name: _cardRoute),
    transitionDuration: const Duration(milliseconds: 180),
    pageBuilder: (context, _, _) =>
        QuotedPostCard(post: post, thread: thread, jump: jump),
    transitionBuilder: (context, animation, _, child) {
      final CurvedAnimation curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
      );
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.96, end: 1).animate(curved),
          child: child,
        ),
      );
    },
  );
}

class QuotedPostCard extends StatefulWidget {
  const QuotedPostCard({
    super.key,
    required this.post,
    required this.thread,
    this.jump,
  });

  final int post;
  final ThreadPosts thread;
  final QuoteJump? jump;

  @override
  State<QuotedPostCard> createState() => _QuotedPostCardState();
}

class _QuotedPostCardState extends State<QuotedPostCard> {
  late Future<Post?> _post = _loadPost();

  // The quoted post is almost always in the thread that's already loaded; only
  // fall back to downloading the thread again when it isn't.
  Future<Post?> _loadPost() {
    final Post? loaded = widget.thread.post(widget.post);
    return loaded != null
        ? SynchronousFuture<Post?>(loaded)
        : fetchPost(widget.thread.board, widget.thread.number, widget.post);
  }

  void _reload() => setState(() => _post = _loadPost());

  bool _openQuote(int post) {
    showQuotedPost(
      context,
      post: post,
      thread: widget.thread,
      jump: widget.jump,
    );
    return true;
  }

  void _showInThread() {
    final QuoteJump jump = widget.jump!;
    Navigator.of(
      context,
    ).popUntil((Route<dynamic> route) => route.settings.name != _cardRoute);
    jump.go(widget.post);
  }

  Widget _message(Widget child) => SizedBox(height: 260, child: child);

  @override
  Widget build(BuildContext context) {
    final bool canJump = widget.jump?.canGo(widget.post) ?? false;
    return SafeArea(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: GestureDetector(
              // A swipe to the right closes it, as going back does.
              onHorizontalDragEnd: (DragEndDetails details) {
                if ((details.primaryVelocity ?? 0) > 300) {
                  Navigator.of(context).maybePop();
                }
              },
              child: Material(
                color: Colors.transparent,
                child: Frosted(
                  fadesWithRoute: true,
                  radius: 20,
                  // Stays over the thread's videos: not blurred, see Frosted.
                  blur: 0,
                  shadow: true,
                  color: DashColors.card(context),
                  borderColor: DashColors.border(context),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Flexible(
                        child: FutureBuilder<Post?>(
                          future: _post,
                          builder: (context, snapshot) {
                            if (snapshot.connectionState ==
                                ConnectionState.waiting) {
                              return _message(
                                const Center(
                                  child: CupertinoActivityIndicator(),
                                ),
                              );
                            }
                            if (snapshot.hasError) {
                              return _message(
                                ReloadWidget.forError(
                                  snapshot.error,
                                  onReload: _reload,
                                ),
                              );
                            }
                            final Post? post = snapshot.data;
                            if (post == null) {
                              return _message(
                                ReloadWidget(
                                  onReload: _reload,
                                  icon: CupertinoIcons.question_circle,
                                  title: 'Post not found',
                                  message:
                                      'It was deleted, or is no longer in '
                                      'this thread.',
                                ),
                              );
                            }
                            // Scrolls for a long post, or a tall video under
                            // its text.
                            return SingleChildScrollView(
                              padding: const EdgeInsets.symmetric(vertical: 6),
                              child: ThreadPagePost(
                                thread: widget.thread,
                                post: post,
                                onTapQuote: _openQuote,
                              ),
                            );
                          },
                        ),
                      ),
                      if (canJump) ...[
                        Container(height: 1, color: DashColors.border(context)),
                        CupertinoButton(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          onPressed: _showInThread,
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                CupertinoIcons.text_justifyleft,
                                size: 16,
                                color: context.accent,
                              ),
                              const SizedBox(width: 8),
                              Text(
                                'Show in thread',
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                  color: context.accent,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
