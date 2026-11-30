import 'dart:convert';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_chan/chan/http_client.dart';
import 'package:flutter_chan/ui/colors.dart';
import 'package:flutter_chan/ui/dash_scaffold.dart';
import 'package:flutter_chan/ui/open_url.dart';
import 'package:http/http.dart';
import 'package:webview_flutter/webview_flutter.dart';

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
  final Future<Uri> Function(Uint8List jpeg, Client client)? upload;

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
Future<Uri> uploadToYandex(Uint8List jpeg, Client client) async {
  final MultipartRequest request = MultipartRequest(
    'POST',
    Uri.https('yandex.com', '/images/search', <String, String>{
      'rpt': 'imageview',
      'format': 'json',
      'request': '{"blocks":[{"block":"b-page_type_search-by-image__link"}]}',
    }),
  )..files.add(MultipartFile.fromBytes('upfile', jpeg, filename: 'frame.jpg'));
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

/// A page that sends [jpeg] to [site] as soon as it's shown, as if picked
/// in its form. It's sent from the browser that shows the results, since
/// Google Lens only shows them to the browser that uploaded the picture.
@visibleForTesting
String frameUploadPage(FrameSearchSite site, Uint8List jpeg) {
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
<p>Sending this frame to ${escape.convert(site.name)}…</p>
<form id="f" method="POST" enctype="multipart/form-data" action="${escape.convert(site.action.toString())}">
<input id="i" type="file" name="${escape.convert(site.field)}">
</form>
<script>
const bytes = Uint8Array.from(atob("${base64Encode(jpeg)}"), (c) => c.charCodeAt(0));
const files = new DataTransfer();
files.items.add(new File([bytes], "frame.jpg", { type: "image/jpeg" }));
document.getElementById("i").files = files.files;
document.getElementById("f").submit();
</script>
</body></html>''';
}

/// Searches [site] for [jpeg] and shows the results in the app's browser.
class FrameSearchPage extends StatefulWidget {
  const FrameSearchPage({super.key, required this.site, required this.jpeg});

  final FrameSearchSite site;
  final Uint8List jpeg;

  @override
  State<FrameSearchPage> createState() => _FrameSearchPageState();
}

class _FrameSearchPageState extends State<FrameSearchPage> {
  late final WebViewController _controller = WebViewController()
    ..setJavaScriptMode(JavaScriptMode.unrestricted)
    ..setNavigationDelegate(
      NavigationDelegate(
        // The upload page says the frame is on its way, and a site under
        // load (IQDB) shows its queue in a page that keeps loading for
        // minutes, so the first page shows at once.
        onPageFinished: (_) => _showPage(),

        onWebResourceError: (WebResourceError error) {
          if ((error.isForMainFrame ?? true) && mounted) {
            setState(() => _loading = false);
          }
        },
      ),
    );
  bool _loading = true;
  String? _failed;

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

  Future<void> _load() async {
    final Uri action = widget.site.action;
    if (action.host.endsWith('google.com')) {
      // Google sends a browser without its consent cookie to the consent
      // page first, which drops the upload; this one says "Reject all".
      await WebViewCookieManager().setCookie(
        const WebViewCookie(name: 'SOCS', value: 'CAI', domain: '.google.com'),
      );
    }
    final Future<Uri> Function(Uint8List, Client)? upload = widget.site.upload;
    if (upload != null) {
      try {
        await _controller.loadRequest(await upload(widget.jpeg, httpClient));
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
      frameUploadPage(widget.site, widget.jpeg),
      baseUrl: action.replace(path: '/', query: '').toString(),
    );
  }

  @override
  Widget build(BuildContext context) {
    return DashBarScaffold(
      title: widget.site.name,
      subtitle: 'This frame',
      body: Builder(
        builder: (BuildContext context) => Padding(
          padding: EdgeInsets.only(top: MediaQuery.paddingOf(context).top),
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
                  child: const Center(child: CupertinoActivityIndicator()),
                ),
            ],
          ),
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

/// Asks trace.moe which anime scene [jpeg] is from.
Future<List<TraceMoeMatch>> searchTraceMoe(
  Uint8List jpeg, {
  Client? client,
}) async {
  final Response response = await (client ?? httpClient).post(
    Uri.https('api.trace.moe', '/search', <String, String>{
      'anilistInfo': '',
      'cutBorders': '',
    }),
    headers: <String, String>{'Content-Type': 'image/jpeg'},
    body: jpeg,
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

/// The anime scenes trace.moe finds for a frame; tapping one opens the
/// anime's page.
class TraceMoePage extends StatefulWidget {
  const TraceMoePage({super.key, required this.jpeg});

  final Uint8List jpeg;

  @override
  State<TraceMoePage> createState() => _TraceMoePageState();
}

class _TraceMoePageState extends State<TraceMoePage> {
  late final Future<List<TraceMoeMatch>> _matches = searchTraceMoe(widget.jpeg);

  @override
  Widget build(BuildContext context) {
    return DashBarScaffold(
      title: 'trace.moe',
      subtitle: 'This frame',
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
