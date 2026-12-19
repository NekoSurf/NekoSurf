import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';

const _androidAbiVersionCodeMultiplier = 1000;

/// Hidden comment the TestFlight Status workflow appends to a release's
/// notes once Apple has approved its build for testers on the public link.
const _testFlightMarker = '<!-- testflight: live -->';

/// Offer the update anyway if a release was never marked (e.g. the workflow
/// broke), so iOS users aren't stuck.
const _testFlightFallback = Duration(days: 7);

/// The APK of an update for this phone, on its GitHub release.
class UpdateApk {
  const UpdateApk({
    required this.url,
    required this.size,
    required this.sha256,
  });

  final Uri url;

  /// In bytes.
  final int size;

  /// The file's checksum, in hex, as GitHub gives it.
  final String sha256;
}

/// A newer version of the app than the one installed.
class AppUpdate {
  const AppUpdate({
    required this.tag,
    required this.page,
    required this.notes,
    this.headline,
    this.apk,
  });

  /// Its release's tag, like v0.13.1+342, or beta-v0.13.1+344.
  final String tag;

  /// As its release is titled, like 0.13.1 (342) or 0.13.1 (344) beta: a new
  /// build can have the version that's installed.
  String get version {
    final String numbers = tag
        .replaceFirst(RegExp('^(beta-)?v'), '')
        .replaceFirstMapped(RegExp(r'\+(\d+)$'), (match) => ' (${match[1]})');
    return tag.startsWith('beta-') ? '$numbers beta' : numbers;
  }

  /// Its main changes in a line; null if its release isn't titled with them.
  final String? headline;

  /// Its release on GitHub, with all that's new.
  final Uri notes;

  /// Where to get it by hand: TestFlight on iPhone, its release on Android.
  final Uri page;

  /// On Android, what the app can download itself; null if the release has
  /// none for this phone.
  final UpdateApk? apk;
}

/// What `flutter build apk --split-per-abi` puts before the build number, by
/// what the APK is built for (2342 is build 342 for arm64-v8a): an update is
/// the same kind as the app installed.
const Map<int, String> _abis = <int, String>{
  1: 'armeabi-v7a',
  2: 'arm64-v8a',
  4: 'x86_64',
};

/// The APK in [release] (as GitHub's API gives it) of the kind installed as
/// [buildNumber]. Null without one, or without its checksum to check the
/// download against.
@visibleForTesting
UpdateApk? updateApkOf(Map<String, dynamic> release, String buildNumber) {
  final String? abi =
      _abis[(int.tryParse(buildNumber) ?? 0) ~/
          _androidAbiVersionCodeMultiplier];
  if (abi == null) {
    return null;
  }
  for (final Object? asset
      in release['assets'] as List<dynamic>? ?? const <Object?>[]) {
    if (asset case {
      'name': final String name,
      'browser_download_url': final String url,
      'size': final int size,
      'digest': final String digest,
    } when name == 'app-$abi-release.apk' && digest.startsWith('sha256:')) {
      return UpdateApk(
        url: Uri.parse(url),
        size: size,
        sha256: digest.substring('sha256:'.length).toLowerCase(),
      );
    }
  }
  return null;
}

/// What comes after the version in a release's title, like
/// "NekoSurf 0.13.1 (342) - Answer in your own words"; a beta's has "beta"
/// before the dash.
@visibleForTesting
String? releaseHeadline(String? title) => RegExp(
  r'^NekoSurf \S+ \(\d+\)(?: beta)? - (.*\S)',
).firstMatch(title ?? '')?[1];

/// The newest of [releases] (as GitHub's API gives them, in no order to rely
/// on), betas included. A beta counts once it has the APK for the kind
/// installed as [buildNumber]: its release is there before its files are.
@visibleForTesting
Map<String, dynamic>? newestRelease(
  List<dynamic> releases,
  String buildNumber,
) {
  Map<String, dynamic>? newest;
  List<int>? newestVersion;
  for (final Map<String, dynamic> release
      in releases.whereType<Map<String, dynamic>>()) {
    final List<int>? version = _versionParts(release['tag_name'] as String?);
    if (version == null ||
        release['draft'] == true ||
        (release['prerelease'] == true &&
            updateApkOf(release, buildNumber) == null)) {
      continue;
    }
    if (newestVersion == null || _isNewer(version, newestVersion)) {
      newest = release;
      newestVersion = version;
    }
  }
  return newest;
}

bool _isNewer(List<int> version, List<int> than) {
  for (int i = 0; i < version.length; i++) {
    if (version[i] != than[i]) {
      return version[i] > than[i];
    }
  }
  return false;
}

/// The newest release, if it's newer than the app installed; [betas] too, on
/// Android (on iPhone TestFlight has them anyway).
Future<AppUpdate?> checkForAppUpdate({bool betas = false}) async {
  final bool withBetas = betas && Platform.isAndroid;
  try {
    final packageInfo = await PackageInfo.fromPlatform();
    final response = await http
        .get(
          Uri.parse(
            'https://api.github.com/repos/NekoSurf/NekoSurf/releases'
            '${withBetas ? '' : '/latest'}',
          ),
          headers: const {'Accept': 'application/vnd.github+json'},
        )
        .timeout(const Duration(seconds: 8));

    if (response.statusCode != 200) {
      return null;
    }

    final Object? answer = jsonDecode(response.body);
    final Map<String, dynamic>? release = withBetas
        ? newestRelease(answer! as List<dynamic>, packageInfo.buildNumber)
        : answer! as Map<String, dynamic>;
    if (release == null ||
        release['draft'] == true ||
        (release['prerelease'] == true && !withBetas)) {
      return null;
    }
    if (Platform.isIOS && !_isOnTestFlight(release)) {
      return null;
    }

    final latestVersion = _versionParts(release['tag_name'] as String?);
    final installedVersion = _versionParts(
      '${packageInfo.version}+${packageInfo.buildNumber}',
      normalizeAndroidBuildNumber: Platform.isAndroid,
    );
    final releaseUrl = Uri.tryParse(release['html_url'] as String? ?? '');

    if (latestVersion == null ||
        installedVersion == null ||
        releaseUrl == null) {
      return null;
    }

    debugPrint(
      'Latest version: $latestVersion, Installed version: $installedVersion',
    );

    if (!_isNewer(latestVersion, installedVersion)) {
      return null;
    }
    return AppUpdate(
      tag: release['tag_name'] as String,
      page: Platform.isIOS
          ? Uri.parse('https://testflight.apple.com/join/ky5bRwMY')
          : releaseUrl,
      notes: releaseUrl,
      headline: releaseHeadline(release['name'] as String?),
      apk: Platform.isAndroid
          ? updateApkOf(release, packageInfo.buildNumber)
          : null,
    );
  } on Exception {
    return null;
  }
}

/// New builds wait for Apple's beta review, often a day or two after the
/// GitHub release; until then TestFlight still offers the old one.
bool _isOnTestFlight(Map<String, dynamic> release) {
  final body = release['body'] as String? ?? '';
  if (body.contains(_testFlightMarker)) {
    return true;
  }

  final publishedAt = DateTime.tryParse(
    release['published_at'] as String? ?? '',
  );
  return publishedAt != null &&
      DateTime.now().difference(publishedAt) > _testFlightFallback;
}

List<int>? _versionParts(
  String? version, {
  bool normalizeAndroidBuildNumber = false,
}) {
  if (version == null) {
    return null;
  }
  // Tags look like v0.11.5+290, a beta's beta-v0.11.5+291; legacy tags (v0.11.5-6) have no build number.
  final match = RegExp(
    r'^(?:beta-)?v?(\d+)\.(\d+)\.(\d+)(?:\+(\d+))?(?:-.*)?$',
  ).firstMatch(version.trim());
  if (match == null) {
    return null;
  }

  var buildNumber = int.parse(match.group(4) ?? '0');
  if (normalizeAndroidBuildNumber &&
      buildNumber >= _androidAbiVersionCodeMultiplier) {
    buildNumber %= _androidAbiVersionCodeMultiplier;
  }

  return [
    int.parse(match.group(1)!),
    int.parse(match.group(2)!),
    int.parse(match.group(3)!),
    buildNumber,
  ];
}
