import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_chan/chan/urls.dart' as urls;
import 'package:flutter_chan/ui/colors.dart';
import 'package:flutter_chan/ui/dash_header.dart';
import 'package:flutter_chan/ui/open_url.dart';
import 'package:flutter_chan/ui/reload.dart';
import 'package:flutter_chan/ui/toast.dart';
import 'package:modal_bottom_sheet/modal_bottom_sheet.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

/// Told up the tree from the post replied to, once 4chan took the reply, for
/// the thread's page to fetch it.
class ReplyPosted extends Notification {
  const ReplyPosted();
}

/// Replies to [post] on 4chan's own page of the thread, in a sheet over
/// [anchor]: 4chan does the captcha, the upload and the posting, and the app
/// only has the page start its reply form with the post quoted.
///
/// Completes once the sheet has gone.
Future<void> showReplySheet(
  BuildContext anchor, {
  required String board,
  required int thread,
  required int post,
}) async {
  bool posted = false;
  await showCupertinoModalBottomSheet<void>(
    context: anchor,
    expand: true,
    // Dragging scrolls 4chan's page and moves its captcha's slider.
    enableDrag: false,
    builder: (_) => ReplySheet(
      board: board,
      thread: thread,
      post: post,
      onPosted: () => posted = true,
    ),
  );
  if (posted && anchor.mounted) {
    const ReplyPosted().dispatch(anchor);
  }
}

/// What the page calls when 4chan took the reply.
const String _postedChannel = 'NekoSurfPosted';

/// Has 4chan's page start its reply form with [post] quoted, as tapping the
/// post's number does, and say when a reply was posted. Only once a page
/// load, and only when its scripts are ready, so it's run as the page loads.
/// If 4chan changes its scripts, the page stays as it is, without the form.
@visibleForTesting
String quoteScript(int thread, int post) =>
    '''
(function () {
  if (window.nekoSurfQuoted || !window.QR || !QR.enabled || !QR.quotePost ||
      !location.pathname.includes('/thread/$thread')) return;
  window.nekoSurfQuoted = true;
  document.addEventListener('4chanQRPostSuccess', function () {
    $_postedChannel.postMessage('');
  });
  QR.quotePost($thread, $post);
})();''';

/// Whether [page] belongs in the reply sheet: 4chan's own pages. Anything
/// else, like an ad or a link in a post, opens in the phone's browser.
@visibleForTesting
bool staysInReplySheet(Uri page) {
  if (!page.isScheme('http') && !page.isScheme('https')) {
    return true;
  }
  return page.host == '4chan.org' || page.host.endsWith('.4chan.org');
}

class ReplySheet extends StatefulWidget {
  const ReplySheet({
    super.key,
    required this.board,
    required this.thread,
    required this.post,
    required this.onPosted,
  });

  final String board;
  final int thread;
  final int post;
  final VoidCallback onPosted;

  @override
  State<ReplySheet> createState() => _ReplySheetState();
}

class _ReplySheetState extends State<ReplySheet> {
  late final WebViewController _controller = WebViewController()
    ..setJavaScriptMode(JavaScriptMode.unrestricted)
    ..addJavaScriptChannel(
      _postedChannel,
      onMessageReceived: (_) => widget.onPosted(),
    )
    ..setOnJavaScriptAlertDialog((request) async {
      if (mounted) {
        showToast(context, request.message);
      }
    })
    ..setNavigationDelegate(
      NavigationDelegate(
        // Not only once it has finished: that waits for its ads.
        onProgress: (_) => _quote(),
        onPageFinished: (_) {
          _quote();
          _show();
        },
        onNavigationRequest: _navigate,
        onWebResourceError: (WebResourceError error) {
          if ((error.isForMainFrame ?? false) && mounted) {
            setState(() {
              _loading = false;
              _failed = true;
            });
          }
        },
      ),
    );
  bool _loading = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    if (_controller.platform case final AndroidWebViewController android) {
      // iOS has its own for a page's file button.
      unawaited(android.setOnShowFileSelector(_pickFile));
    }
    _load();
  }

  void _load() {
    unawaited(
      _controller.loadRequest(
        Uri.parse(urls.postPage(widget.board, widget.thread, widget.post)),
      ),
    );
  }

  void _retry() {
    setState(() {
      _loading = true;
      _failed = false;
    });
    _load();
  }

  void _show() {
    if (_loading && mounted) {
      setState(() => _loading = false);
    }
  }

  void _quote() {
    unawaited(
      _controller
          .runJavaScript(quoteScript(widget.thread, widget.post))
          .catchError((Object _) {}),
    );
  }

  NavigationDecision _navigate(NavigationRequest request) {
    final Uri? to = Uri.tryParse(request.url);
    if (!request.isMainFrame || to == null || staysInReplySheet(to)) {
      return NavigationDecision.navigate;
    }
    unawaited(openUrl(request.url));
    return NavigationDecision.prevent;
  }

  Future<List<String>> _pickFile(FileSelectorParams _) async {
    final PlatformFile? picked = await FilePicker.pickFile();
    return <String>[
      if (picked?.path case final String path) Uri.file(path).toString(),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: DashColors.page(context),
      child: Padding(
        // Over the keyboard, for the form to be scrolled into sight.
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 10, 8, 10),
              child: Row(
                children: [
                  DashIconButton(
                    label: 'Close',
                    icon: const Icon(CupertinoIcons.xmark),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                  Expanded(
                    child: Text(
                      'Reply to ${widget.post}',
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        color: DashColors.text(context),
                      ),
                    ),
                  ),
                  DashIconButton(
                    label: 'Open in browser',
                    icon: const Icon(CupertinoIcons.compass),
                    onPressed: () => openUrl(
                      urls.postPage(widget.board, widget.thread, widget.post),
                      inBrowserApp: true,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Stack(
                children: [
                  WebViewWidget(controller: _controller),
                  if (_failed)
                    ColoredBox(
                      color: DashColors.page(context),
                      child: Center(child: ReloadWidget(onReload: _retry)),
                    )
                  else if (_loading)
                    ColoredBox(
                      color: DashColors.page(context),
                      child: const Center(child: CupertinoActivityIndicator()),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
