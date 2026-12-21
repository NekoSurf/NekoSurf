import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';

/// Opens [url] outside the app: in the phone's browser app if [inBrowserApp],
/// where the reader is signed in, rather than a browser over the app.
Future<void> openUrl(String url, {bool inBrowserApp = false}) async {
  final bool launched = await launchUrl(
    Uri.parse(url),
    mode: inBrowserApp
        ? LaunchMode.externalApplication
        : LaunchMode.platformDefault,
  ).catchError((_) => false);
  if (!launched) {
    debugPrint('Could not launch $url');
  }
}
