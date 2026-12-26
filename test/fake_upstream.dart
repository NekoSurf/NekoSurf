import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

/// Stands in for 4chan's image server: serves [bytes] in slow chunks,
/// honours ranges, and can drop the first connection halfway, or every one,
/// or stall, or answer with a [status] instead.
class FakeUpstream {
  FakeUpstream(
    this.bytes, {
    this.dropFirstAfter,
    this.dropEachAfter,
    this.stallAfter,
    this.chunkDelay = const Duration(milliseconds: 5),
  });

  final Uint8List bytes;
  final int? dropFirstAfter;
  // How much each connection sends before it's dropped; at 0, nothing.
  int? dropEachAfter;
  // Answered instead of the file, as 404 when it was deleted.
  int? status;
  // Sends no more than this until [resume]; at 0, not even its headers.
  final int? stallAfter;
  final Duration chunkDelay;
  late final HttpServer server;
  int requests = 0;
  final List<String?> ranges = <String?>[];
  // The files asked for, without their endings.
  final List<String> names = <String>[];
  bool _dropped = false;
  final Completer<void> _resumed = Completer<void>();

  void resume() => _resumed.complete();

  String get url => 'http://127.0.0.1:${server.port}/b/1700000000000.webm';

  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen(_handle);
  }

  Future<void> _handle(HttpRequest request) async {
    requests++;
    final String? range = request.headers.value(HttpHeaders.rangeHeader);
    ranges.add(range);
    names.add(request.uri.pathSegments.last.split('.').first);
    if (dropEachAfter == 0) {
      (await request.response.detachSocket(writeHeaders: false)).destroy();
      return;
    }
    if (status case final int status) {
      request.response.statusCode = status;
      await request.response.close();
      return;
    }
    int start = 0;
    int end = bytes.length - 1;
    final Match? match = RegExp(r'bytes=(\d+)-(\d+)?').firstMatch(range ?? '');
    if (match != null) {
      start = int.parse(match.group(1)!);
      end = int.tryParse(match.group(2) ?? '') ?? end;
      request.response.statusCode = HttpStatus.partialContent;
      request.response.headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes $start-$end/${bytes.length}',
      );
    }
    request.response.contentLength = end - start + 1;

    const int chunk = 64 * 1024;
    for (int at = start; at <= end; at += chunk) {
      final int? drop = dropEachAfter ?? (_dropped ? null : dropFirstAfter);
      if (drop != null && at - start >= drop) {
        _dropped = true;
        // Ends short of the promised length: the client sees a cut-off.
        try {
          await request.response.close();
        } catch (_) {}
        return;
      }
      final int? stall = stallAfter;
      if (stall != null && at - start >= stall) {
        await _resumed.future;
      }
      request.response.add(bytes.sublist(at, min(at + chunk, end + 1)));
      await request.response.flush();
      await Future<void>.delayed(chunkDelay);
    }
    await request.response.close();
  }
}

Uint8List fakeVideo(int length) {
  final Random random = Random(1);
  return Uint8List.fromList(
    List<int>.generate(length, (_) => random.nextInt(256)),
  );
}

/// Waits for [condition], or fails after a few seconds.
Future<void> until(bool Function() condition) async {
  final Stopwatch waited = Stopwatch()..start();
  while (!condition()) {
    if (waited.elapsed > const Duration(seconds: 5)) {
      fail('Timed out');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}
