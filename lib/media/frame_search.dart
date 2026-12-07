import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_chan/chan/http_client.dart';
import 'package:flutter_chan/ui/colors.dart';
import 'package:flutter_chan/ui/dash_scaffold.dart';
import 'package:flutter_chan/ui/open_url.dart';
import 'package:http/http.dart';
import 'package:share_plus/share_plus.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// A picture to search for by uploading it: a video's frame, or a saved
/// file, which only the phone has.
class SearchImage {
  const SearchImage(this.bytes, {this.mimeType = 'image/jpeg'});

  final Uint8List bytes;
  final String mimeType;

  /// What the sites are told it's called.
  String get fileName => mimeType == 'image/png' ? 'image.png' : 'image.jpg';
}

/// Above this, a picture is made smaller before it's uploaded: no search
/// needs more, and some sites refuse big files (IQDB takes 8 MB).
const int _largestUpload = 4 * 1024 * 1024;
const int _longestSide = 2000;

/// The saved picture [file], to upload to search for it: as it is, if it's
/// a JPEG or PNG that isn't too big, or else made smaller, as a PNG. Null
/// if it can't be read.
Future<SearchImage?> searchImageOf(File file) async {
  final Uint8List bytes;
  try {
    bytes = await file.readAsBytes();
  } on FileSystemException {
    return null;
  }
  final String? type = _imageType(bytes);
  if (type != null && bytes.length <= _largestUpload) {
    return SearchImage(bytes, mimeType: type);
  }
  try {
    final ui.ImmutableBuffer buffer = await ui.ImmutableBuffer.fromUint8List(
      bytes,
    );
    final ui.ImageDescriptor descriptor = await ui.ImageDescriptor.encoded(
      buffer,
    );
    final double scale =
        _longestSide / max(descriptor.width, descriptor.height);
    final ui.Codec codec = await descriptor.instantiateCodec(
      targetWidth: scale < 1 ? (descriptor.width * scale).round() : null,
      targetHeight: scale < 1 ? (descriptor.height * scale).round() : null,
    );
    final ui.Image image = (await codec.getNextFrame()).image;
    final ByteData? png = await image.toByteData(
      format: ui.ImageByteFormat.png,
    );
    image.dispose();
    codec.dispose();
    descriptor.dispose();
    buffer.dispose();
    return png == null
        ? null
        : SearchImage(png.buffer.asUint8List(), mimeType: 'image/png');
  } on Object {
    return null;
  }
}

/// "image/jpeg" or "image/png", by [bytes]' first ones; null for others.
String? _imageType(Uint8List bytes) {
  if (bytes.length > 3 && bytes[0] == 0xFF && bytes[1] == 0xD8) {
    return 'image/jpeg';
  }
  if (bytes.length > 8 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47) {
    return 'image/png';
  }
  return null;
}

/// A site that takes an uploaded picture. A video's frame is only on the
/// phone, so it's uploaded, not given by its address: through the site's
/// web form, or by the app ([upload]) when the site gives back a page for
/// its results.
class FrameSearchSite {
  const FrameSearchSite(this.name, this._action, this.field, {this.upload});

  final String name;
  final Uri Function() _action;

  /// The form's file field.
  final String field;

  /// Uploads the picture and gives the results page, instead of the form.
  final Future<Uri> Function(SearchImage image, Client client)? upload;

  /// Where the form is sent.
  Uri get action => _action();
}

class FrameSearchFailed implements Exception {
  const FrameSearchFailed(this.reason);

  final String reason;

  @override
  String toString() => reason;
}

/// Yandex's form sends the picture on through a redirect, which a browser
/// view loses; asked for JSON, it gives an id for the results page instead.
@visibleForTesting
Future<Uri> uploadToYandex(SearchImage image, Client client) async {
  final MultipartRequest request =
      MultipartRequest(
          'POST',
          Uri.https('yandex.com', '/images/search', <String, String>{
            'rpt': 'imageview',
            'format': 'json',
            'request':
                '{"blocks":[{"block":"b-page_type_search-by-image__link"}]}',
          }),
        )
        ..files.add(
          MultipartFile.fromBytes(
            'upfile',
            image.bytes,
            filename: image.fileName,
          ),
        );
  final Response response = await Response.fromStream(
    await client.send(request),
  );
  final Object? json;
  try {
    json = jsonDecode(utf8.decode(response.bodyBytes));
  } on FormatException {
    throw FrameSearchFailed('Yandex answered ${response.statusCode}');
  }
  if (json case {'blocks': [{'params': {'cbirId': final String id}}, ...]}) {
    return Uri.https('yandex.com', '/images/search', <String, String>{
      'rpt': 'imageview',
      'cbir_id': id,
    });
  }
  throw FrameSearchFailed('Yandex answered ${response.statusCode}');
}

/// The sites a frame can be searched on in the app's browser, in the order
/// the menu lists them; trace.moe answers through its API instead
/// ([TraceMoePage]).
final List<FrameSearchSite> frameSearchSites = <FrameSearchSite>[
  FrameSearchSite(
    'Google Lens',
    () => Uri.https('lens.google.com', '/v3/upload', <String, String>{
      'ep': 'ccm',
      's': '',
      'st': '${DateTime.now().millisecondsSinceEpoch}',
    }),
    'encoded_image',
  ),
  FrameSearchSite(
    'Yandex',
    () => Uri.https('yandex.com', '/images/search'),
    'upfile',
    upload: uploadToYandex,
  ),
  FrameSearchSite(
    'SauceNAO',
    () => Uri.https('saucenao.com', '/search.php'),
    'file',
  ),
  FrameSearchSite('IQDB', () => Uri.https('iqdb.org', '/'), 'file'),
];

/// A page that sends [image] to [site] as soon as it's shown, as if picked
/// in its form, saying it sends [what] ("this frame"). It's sent from the
/// browser that shows the results, since Google Lens only shows them to the
/// browser that uploaded the picture. Gone back to, it isn't sent again: it
/// tells [uploadChannel] instead, and the search is left.
@visibleForTesting
String frameUploadPage(
  FrameSearchSite site,
  SearchImage image, {
  String what = 'this frame',
}) {
  const HtmlEscape escape = HtmlEscape(HtmlEscapeMode.attribute);
  return '''
<!DOCTYPE html>
<html><head><meta name="viewport" content="width=device-width">
<style>
:root { color-scheme: light dark; }
body { font: -apple-system-body, sans-serif; color: gray; text-align: center; margin-top: 40vh; }
form { display: none; }
</style></head>
<body>
<p>Sending ${escape.convert(what)} to ${escape.convert(site.name)}…</p>
<form id="f" method="POST" enctype="multipart/form-data" action="${escape.convert(site.action.toString())}">
<input id="i" type="file" name="${escape.convert(site.field)}">
</form>
<script>
const back = () => $uploadChannel.postMessage("back");
window.addEventListener("pageshow", (e) => { if (e.persisted) back(); });
if (sessionStorage.getItem("nekosurf-sent")) {
  back();
} else {
  sessionStorage.setItem("nekosurf-sent", "1");
  const bytes = Uint8Array.from(atob("${base64Encode(image.bytes)}"), (c) => c.charCodeAt(0));
  const files = new DataTransfer();
  files.items.add(new File([bytes], "${image.fileName}", { type: "${image.mimeType}" }));
  document.getElementById("i").files = files.files;
  document.getElementById("f").submit();
}
</script>
</body></html>''';
}

/// What the upload page ([frameUploadPage]) calls when it's gone back to.
@visibleForTesting
const String uploadChannel = 'NekoSurfUpload';

/// Searches [site] for [image] and shows the results in the app's browser,
/// with a bar to go back and forward, share the page or open it in the
/// phone's browser. A link to another site opens in the phone's browser.
class FrameSearchPage extends StatefulWidget {
  const FrameSearchPage({
    super.key,
    required this.site,
    required this.image,
    this.what = 'This frame',
  });

  final FrameSearchSite site;
  final SearchImage image;

  /// What's searched for, as the header says it: "This frame".
  final String what;

  @override
  State<FrameSearchPage> createState() => _FrameSearchPageState();
}

class _FrameSearchPageState extends State<FrameSearchPage> {
  late final WebViewController _controller = WebViewController()
    ..setJavaScriptMode(JavaScriptMode.unrestricted)
    ..addJavaScriptChannel(uploadChannel, onMessageReceived: (_) => _leave())
    ..setNavigationDelegate(
      NavigationDelegate(
        // The upload page says the frame is on its way, and a site under
        // load (IQDB) shows its queue in a page that keeps loading for
        // minutes, so the first page shows at once.
        onPageFinished: (_) {
          _showPage();
          _keepLinksHere();
          _update();
        },
        onUrlChange: (_) => _update(),
        onNavigationRequest: _navigate,
        onWebResourceError: (WebResourceError error) {
          if ((error.isForMainFrame ?? true) && mounted) {
            setState(() => _loading = false);
          }
        },
      ),
    );
  bool _loading = true;
  String? _failed;
  bool _canGoForward = false;
  Uri? _page;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _showPage() {
    if (_loading && mounted) {
      setState(() => _loading = false);
    }
  }

  Future<void> _update() async {
    final String? url = await _controller.currentUrl();
    final bool forward = await _controller.canGoForward();
    if (mounted) {
      setState(() {
        _page = url == null ? null : Uri.tryParse(url);
        _canGoForward = forward;
      });
    }
  }

  /// A link that opens a new window would do nothing here: it opens in
  /// this one, so [_navigate] sees it.
  void _keepLinksHere() {
    unawaited(
      _controller
          .runJavaScript(
            'document.addEventListener("click", (e) => {'
            ' const a = e.target.closest && e.target.closest("a[target]");'
            ' if (a) a.target = "_self"; }, true);',
          )
          .catchError((Object _) {}),
    );
  }

  /// Once the results are showing, a page on another site (a result's)
  /// opens in the phone's browser, which can go back, and the results stay.
  NavigationDecision _navigate(NavigationRequest request) {
    final Uri? to = Uri.tryParse(request.url);
    if (_loading ||
        !request.isMainFrame ||
        to == null ||
        !to.isScheme('http') && !to.isScheme('https') ||
        sameSite(to, widget.site.action)) {
      return NavigationDecision.navigate;
    }
    unawaited(openUrl(request.url));
    return NavigationDecision.prevent;
  }

  /// Back a page, or out of the search from the first: before it is the
  /// page that uploaded the picture, which leaves when it's gone back to.
  Future<void> _back() async {
    if (await _controller.canGoBack()) {
      await _controller.goBack();
    } else {
      _leave();
    }
  }

  void _leave() {
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  /// The page shown, if it can be opened elsewhere: not the one the
  /// picture was sent to, which shows nothing without it.
  Uri? get _address {
    final Uri? page = _page;
    if (page == null ||
        !page.isScheme('http') && !page.isScheme('https') ||
        sameAddress(page, widget.site.action)) {
      return null;
    }
    return page;
  }

  Future<void> _share(BuildContext button) async {
    final Uri? address = _address;
    if (address == null) {
      return;
    }
    final RenderBox? box = button.findRenderObject() as RenderBox?;
    await SharePlus.instance.share(
      ShareParams(
        uri: address,
        sharePositionOrigin: box == null
            ? null
            : box.localToGlobal(Offset.zero) & box.size,
      ),
    );
  }

  Future<void> _load() async {
    final Uri action = widget.site.action;
    if (action.host.endsWith('google.com')) {
      // Google sends a browser without its consent cookie to the consent
      // page first, which drops the upload; this one says "Reject all".
      await WebViewCookieManager().setCookie(
        const WebViewCookie(name: 'SOCS', value: 'CAI', domain: '.google.com'),
      );
    }
    final Future<Uri> Function(SearchImage, Client)? upload =
        widget.site.upload;
    if (upload != null) {
      try {
        await _controller.loadRequest(await upload(widget.image, httpClient));
      } on Object catch (e) {
        if (mounted) {
          setState(() {
            _loading = false;
            _failed = e is FrameSearchFailed ? '$e' : "Couldn't upload it";
          });
        }
      }
      return;
    }
    await _controller.loadHtmlString(
      frameUploadPage(
        widget.site,
        widget.image,
        what: widget.what.toLowerCase(),
      ),
      baseUrl: action.replace(path: '/', query: '').toString(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final Uri? address = _address;
    return PopScope(
      // Android's back goes back a page first, as a browser's does.
      canPop: false,
      onPopInvokedWithResult: (bool didPop, _) {
        if (!didPop) {
          unawaited(_back());
        }
      },
      child: DashBarScaffold(
        title: widget.site.name,
        subtitle: widget.what,
        body: Builder(
          builder: (BuildContext context) => Padding(
            padding: EdgeInsets.only(top: MediaQuery.paddingOf(context).top),
            child: Column(
              children: [
                Expanded(
                  child: Stack(
                    children: [
                      WebViewWidget(controller: _controller),
                      if (_failed case final String failed)
                        ColoredBox(
                          color: DashColors.page(context),
                          child: _Message("Couldn't search: $failed"),
                        )
                      else if (_loading)
                        ColoredBox(
                          color: DashColors.page(context),
                          child: const Center(
                            child: CupertinoActivityIndicator(),
                          ),
                        ),
                    ],
                  ),
                ),
                _BrowserBar(
                  onBack: _back,
                  onForward: _canGoForward ? _controller.goForward : null,
                  onShare: address == null ? null : _share,
                  onOpen: address == null
                      ? null
                      : () => openUrl(address.toString()),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Whether [a] and [b] are of the same site: google.com for
/// lens.google.com and www.google.com.
@visibleForTesting
bool sameSite(Uri a, Uri b) {
  String site(Uri uri) {
    final List<String> labels = uri.host.split('.');
    return labels.length <= 2
        ? uri.host
        : labels.sublist(labels.length - 2).join('.');
  }

  return site(a) == site(b);
}

/// Whether [a] and [b] are the same address, an empty query or none alike.
@visibleForTesting
bool sameAddress(Uri a, Uri b) {
  String plain(Uri uri) =>
      '${uri.scheme}://${uri.host}${uri.path.isEmpty ? '/' : uri.path}'
      '?${uri.query}';
  return plain(a) == plain(b);
}

/// Back, forward, share and open in the phone's browser, under the page.
class _BrowserBar extends StatelessWidget {
  const _BrowserBar({
    required this.onBack,
    required this.onForward,
    required this.onShare,
    required this.onOpen,
  });

  final VoidCallback onBack;
  final VoidCallback? onForward;
  final void Function(BuildContext button)? onShare;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    Widget button(IconData icon, String label, VoidCallback? onPressed) =>
        Expanded(
          child: Semantics(
            label: label,
            button: true,
            child: CupertinoButton(
              padding: const EdgeInsets.symmetric(vertical: 10),
              onPressed: onPressed,
              child: Icon(icon, size: 22),
            ),
          ),
        );
    final void Function(BuildContext)? share = onShare;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: DashColors.page(context),
        border: Border(
          top: BorderSide(color: context.accent.withValues(alpha: 0.18)),
        ),
      ),
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
        child: Row(
          children: [
            button(CupertinoIcons.chevron_back, 'Back', onBack),
            button(CupertinoIcons.chevron_forward, 'Forward', onForward),
            Expanded(
              child: Builder(
                builder: (BuildContext button) => Semantics(
                  label: 'Share',
                  button: true,
                  child: CupertinoButton(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    onPressed: share == null ? null : () => share(button),
                    child: const Icon(CupertinoIcons.share, size: 22),
                  ),
                ),
              ),
            ),
            button(CupertinoIcons.compass, 'Open in browser', onOpen),
          ],
        ),
      ),
    );
  }
}

/// A scene trace.moe found for a frame.
class TraceMoeMatch {
  const TraceMoeMatch({
    required this.title,
    required this.episode,
    required this.at,
    required this.similarity,
    required this.preview,
    required this.page,
  });

  final String title;

  /// As trace.moe gives it: a number, a range like "1-2", or null.
  final String? episode;

  /// Where in the episode the scene is.
  final Duration at;

  /// From 0 to 1.
  final double similarity;

  /// A still of the matched scene.
  final String? preview;

  /// The anime's page on AniList.
  final String? page;
}

/// Below this, trace.moe says a match is usually wrong.
const double traceMoeTrusted = 0.87;

/// The matches in trace.moe's answer, best first; throws when it gives an
/// error instead.
@visibleForTesting
List<TraceMoeMatch> parseTraceMoe(Map<String, dynamic> json) {
  final Object? error = json['error'];
  if (error is String && error.isNotEmpty) {
    throw TraceMoeFailed(error);
  }
  final List<TraceMoeMatch> matches = <TraceMoeMatch>[];
  for (final Object? item in json['result'] as List<Object?>? ?? const []) {
    if (item is! Map<String, dynamic>) {
      continue;
    }
    final Object? anilist = item['anilist'];
    String? title;
    String? page;
    if (anilist is Map<String, dynamic>) {
      final Object? titles = anilist['title'];
      if (titles is Map<String, dynamic>) {
        title =
            titles['english'] as String? ??
            titles['romaji'] as String? ??
            titles['native'] as String?;
      }
      page = anilist['siteUrl'] as String?;
    }
    final Object? episode = item['episode'];
    final num seconds = item['from'] as num? ?? 0;
    matches.add(
      TraceMoeMatch(
        title: title ?? item['filename'] as String? ?? 'Unknown anime',
        // "166|386": either of two.
        episode: episode?.toString().replaceAll('|', ' or '),
        at: Duration(milliseconds: (seconds * 1000).round()),
        similarity: (item['similarity'] as num? ?? 0).toDouble(),
        preview: item['image'] as String?,
        page: page,
      ),
    );
  }
  return matches;
}

/// "1:02:03" or "12:04".
@visibleForTesting
String sceneTime(Duration at) {
  final int h = at.inHours;
  final String m = (at.inMinutes % 60).toString().padLeft(h > 0 ? 2 : 1, '0');
  final String s = (at.inSeconds % 60).toString().padLeft(2, '0');
  return h > 0 ? '$h:$m:$s' : '$m:$s';
}

class TraceMoeFailed implements Exception {
  const TraceMoeFailed(this.reason);

  final String reason;

  @override
  String toString() => reason;
}

/// Asks trace.moe which anime scene [image] is from.
Future<List<TraceMoeMatch>> searchTraceMoe(
  SearchImage image, {
  Client? client,
}) async {
  final Response response = await (client ?? httpClient).post(
    Uri.https('api.trace.moe', '/search', <String, String>{
      'anilistInfo': '',
      'cutBorders': '',
    }),
    headers: <String, String>{'Content-Type': image.mimeType},
    body: image.bytes,
  );
  final Object? json;
  try {
    json = jsonDecode(utf8.decode(response.bodyBytes));
  } on FormatException {
    throw TraceMoeFailed('trace.moe answered ${response.statusCode}');
  }
  if (json is! Map<String, dynamic>) {
    throw TraceMoeFailed('trace.moe answered ${response.statusCode}');
  }
  return parseTraceMoe(json);
}

/// The anime scenes trace.moe finds for a frame or picture; tapping one
/// opens the anime's page.
class TraceMoePage extends StatefulWidget {
  const TraceMoePage({
    super.key,
    required this.image,
    this.what = 'This frame',
  });

  final SearchImage image;

  /// What's searched for, as the header says it.
  final String what;

  @override
  State<TraceMoePage> createState() => _TraceMoePageState();
}

class _TraceMoePageState extends State<TraceMoePage> {
  late final Future<List<TraceMoeMatch>> _matches = searchTraceMoe(
    widget.image,
  );

  @override
  Widget build(BuildContext context) {
    return DashBarScaffold(
      title: 'trace.moe',
      subtitle: widget.what,
      body: FutureBuilder<List<TraceMoeMatch>>(
        future: _matches,
        builder: (BuildContext context, snapshot) {
          if (snapshot.hasError) {
            return _Message("Couldn't search: ${snapshot.error}");
          }
          final List<TraceMoeMatch>? matches = snapshot.data;
          if (matches == null) {
            return const Center(child: CupertinoActivityIndicator());
          }
          if (matches.isEmpty) {
            return const _Message('No anime scene matches this frame');
          }
          final EdgeInsets padding = MediaQuery.paddingOf(context);
          return ListView(
            padding: EdgeInsets.fromLTRB(
              16,
              padding.top + 12,
              16,
              padding.bottom + 24,
            ),
            children: [
              if (matches.first.similarity < traceMoeTrusted)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    'No close match: below 87%, a match is usually wrong.',
                    style: TextStyle(
                      fontSize: 13,
                      color: DashColors.muted(context),
                    ),
                  ),
                ),
              for (final TraceMoeMatch match in matches) _MatchRow(match),
            ],
          );
        },
      ),
    );
  }
}

class _MatchRow extends StatelessWidget {
  const _MatchRow(this.match);

  final TraceMoeMatch match;

  @override
  Widget build(BuildContext context) {
    final String? page = match.page;
    final String? preview = match.preview;
    final List<String> details = <String>[
      if (match.episode case final String episode) 'Episode $episode',
      sceneTime(match.at),
      '${(match.similarity * 100).toStringAsFixed(1)}%',
    ];
    return CupertinoButton(
      padding: const EdgeInsets.symmetric(vertical: 6),
      onPressed: page == null ? null : () => openUrl(page),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: SizedBox(
              width: 112,
              height: 63,
              child: preview == null
                  ? ColoredBox(color: DashColors.card(context))
                  : Image.network(
                      preview,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) =>
                          ColoredBox(color: DashColors.card(context)),
                    ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  match.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: DashColors.text(context),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  details.join(' · '),
                  style: TextStyle(
                    fontSize: 13,
                    color: DashColors.muted(context),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: TextStyle(color: DashColors.muted(context)),
        ),
      ),
    );
  }
}
