import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_chan/chan/file_server_limit.dart';
import 'package:flutter_chan/media/load_again.dart';
import 'package:flutter_test/flutter_test.dart';

/// A picture that fails with [error] while there is one.
class _Picture extends ImageProvider<_Picture> {
  _Picture(this.picture, [this.error]);

  final ui.Image picture;
  Object? error;
  int asked = 0;

  @override
  Future<_Picture> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<_Picture>(this);

  @override
  ImageStreamCompleter loadImage(_Picture key, ImageDecoderCallback decode) =>
      OneFrameImageStreamCompleter(_load());

  Future<ImageInfo> _load() async {
    asked++;
    if (error case final Object error) {
      // As the app's own pictures do, to be asked for again.
      scheduleMicrotask(evict);
      throw error;
    }
    return ImageInfo(image: picture.clone());
  }
}

void main() {
  late LoadAgain again;

  setUp(() => again = LoadAgain.instance = LoadAgain());

  Future<_Picture> show(WidgetTester tester, Object? error) async {
    final ui.Image pixel = (await tester.runAsync(
      () => createTestImage(width: 4, height: 4),
    ))!;
    final _Picture picture = _Picture(pixel, error);
    await tester.pumpWidget(
      LoadAgainImage(
        image: picture,
        errorBuilder: (_, _, _) =>
            const Text('failed', textDirection: TextDirection.ltr),
      ),
    );
    await tester.pump();
    return picture;
  }

  bool shown(WidgetTester tester) =>
      tester.widgetList<RawImage>(find.byType(RawImage)).firstOrNull?.image !=
      null;

  testWidgets('a picture comes by itself, tried ever less often', (
    tester,
  ) async {
    final _Picture picture = await show(
      tester,
      const SocketException('No connection'),
    );
    expect(find.text('failed'), findsOneWidget);
    expect(picture.asked, 1);

    final List<int> at = <int>[];
    for (int second = 1; second <= 60; second++) {
      final int before = picture.asked;
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('failed'), findsOneWidget);
      if (picture.asked > before) {
        at.add(second);
      }
    }
    expect(at, <int>[3, 9, 21, 36, 51]);

    picture.error = null;
    again.now();
    await tester.pump();
    await tester.pump();
    expect(find.text('failed'), findsNothing);
    expect(shown(tester), isTrue);

    final int asked = picture.asked;
    await tester.pump(const Duration(minutes: 5));
    expect(picture.asked, asked);
  });

  testWidgets('it comes as soon as the phone has a connection', (tester) async {
    final StreamController<void> connected = StreamController<void>.broadcast();
    LoadAgain.connected = connected.stream;
    addTearDown(() => LoadAgain.connected = null);
    final _Picture picture = await show(tester, TimeoutException('Quiet'));
    picture.error = null;
    connected.add(null);
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(shown(tester), isTrue);
    expect(connected.hasListener, isFalse);
    await connected.close();
  });

  testWidgets('it waits while the app is away', (tester) async {
    final _Picture picture = await show(
      tester,
      const SocketException('No connection'),
    );
    tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump(const Duration(minutes: 5));
    expect(picture.asked, 1);

    picture.error = null;
    tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump();
    expect(shown(tester), isTrue);
  });

  testWidgets("one that isn't there isn't asked for again", (tester) async {
    final _Picture picture = await show(
      tester,
      const HttpExceptionWithStatus(404, 'Invalid statusCode: 404'),
    );
    again.now();
    await tester.pump(const Duration(minutes: 5));
    expect(find.text('failed'), findsOneWidget);
    expect(picture.asked, 1);
  });

  test('knows what may be gone the next time', () {
    final Uri url = Uri.parse('https://i.4cdn.org/g/1.jpg');
    for (final Object error in <Object>[
      const SocketException('No connection'),
      const HandshakeException(),
      FileServerLimitedException(url),
      FileServerStatus(503, url),
      const HttpExceptionWithStatus(500, ''),
    ]) {
      expect(LoadAgain.helps(error), isTrue, reason: '$error');
    }
    for (final Object error in <Object>[
      FileServerStatus(404, url),
      const HttpExceptionWithStatus(403, ''),
      const FileSystemException('Disk full'),
      Exception('Invalid image data'),
    ]) {
      expect(LoadAgain.helps(error), isFalse, reason: '$error');
    }
  });
}
