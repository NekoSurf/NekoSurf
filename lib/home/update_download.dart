import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_chan/home/update_checker.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

/// Downloading an update on Android and handing it to Android's installer
/// (AppUpdates.kt), which asks before it installs anything and only takes an
/// APK signed as the app is.
const MethodChannel _channel = MethodChannel('nekosurf/app_updates');

Future<Directory> _folder() async =>
    Directory('${(await getTemporaryDirectory()).path}/updates');

String _fileName(AppUpdate update) =>
    'NekoSurf-${update.tag.replaceAll(RegExp('[^A-Za-z0-9.+-]'), '_')}.apk';

/// Lets go of the updates downloaded before, but for [except], in case it's
/// still to be installed.
Future<void> clearUpdates({AppUpdate? except}) async {
  try {
    final Directory folder = await _folder();
    if (!await folder.exists()) {
      return;
    }
    final String? kept = except == null ? null : _fileName(except);
    await for (final FileSystemEntity file in folder.list()) {
      if (file.uri.pathSegments.last != kept) {
        await file.delete(recursive: true);
      }
    }
  } on FileSystemException {
    // Android clears the cache when it needs the room.
  }
}

/// What was downloaded isn't what the release has.
class UpdateDamaged implements Exception {
  const UpdateDamaged();
}

/// One download of an update's APK, which can be stopped.
class UpdateDownload {
  UpdateDownload(this.update, {http.Client? client, Directory? folder})
    : _client = client ?? http.Client(),
      _into = folder;

  final AppUpdate update;
  final http.Client _client;
  final Directory? _into;

  /// No answer, or nothing more of the file, for this long and it failed.
  static const Duration _timeout = Duration(seconds: 30);

  /// Stops it: [run] then throws.
  void cancel() => _client.close();

  /// Downloads the APK, or finds it whole from before, and checks it against
  /// the release's checksum. [onProgress] goes from 0 to 1.
  Future<File> run({void Function(double progress)? onProgress}) async {
    final UpdateApk apk = update.apk!;
    final Directory folder = _into ?? await _folder();
    final File file = File('${folder.path}/${_fileName(update)}');
    if (await file.exists()) {
      if (await _isWhole(file, apk)) {
        return file;
      }
      await file.delete();
    }
    await folder.create(recursive: true);
    final File partial = File('${file.path}.part');
    try {
      final http.StreamedResponse response = await _client
          .send(http.Request('GET', apk.url))
          .timeout(_timeout);
      if (response.statusCode != 200) {
        throw http.ClientException('${response.statusCode}', apk.url);
      }
      int received = 0;
      final IOSink sink = partial.openWrite();
      try {
        await sink.addStream(
          response.stream.timeout(_timeout).map((List<int> chunk) {
            received += chunk.length;
            onProgress?.call((received / apk.size).clamp(0, 1));
            return chunk;
          }),
        );
      } finally {
        await sink.close();
      }
      if (!await _isWhole(partial, apk)) {
        throw const UpdateDamaged();
      }
      return await partial.rename(file.path);
    } catch (_) {
      if (await partial.exists()) {
        await partial.delete();
      }
      rethrow;
    } finally {
      _client.close();
    }
  }

  static Future<bool> _isWhole(File file, UpdateApk apk) async =>
      '${await sha256.bind(file.openRead()).first}' == apk.sha256;
}

/// Opens Android's installer on [apk].
Future<void> installUpdate(File apk) =>
    _channel.invokeMethod<void>('install', <String, String>{'path': apk.path});
