import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_chan/media/shared_media_viewer.dart';
import 'package:flutter_chan/settings/settings_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late Uint8List png;
  late SettingsProvider settings;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    settings = SettingsProvider(await SharedPreferences.getInstance());
  });

  SharedMediaViewerItem item(
    ImageProvider<Object> picture, {
    String source = 'a.png',
    int width = 3000,
    int height = 2000,
  }) => SharedMediaViewerItem(
    id: source,
    name: source,
    source: source,
    isVideo: false,
    imageProvider: picture,
    width: width,
    height: height,
  );

  Future<void> open(WidgetTester tester, SharedMediaViewerItem item) async {
    await tester.pumpWidget(
      ChangeNotifierProvider<SettingsProvider>.value(
        value: settings,
        child: MaterialApp(
          home: SharedMediaViewer(
            items: <SharedMediaViewerItem>[item],
            index: 0,
            onClose: () {},
            actions: const <SharedMediaViewerAction>[],
            onIndexChanged: (_) {},
          ),
        ),
      ),
    );
  }

  /// Lets pictures decode, off the test's clock.
  Future<void> decode(WidgetTester tester) async {
    for (int i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  /// The picture on the page, as decoded.
  RawImage picture(WidgetTester tester) => tester.widget<RawImage>(
    find.descendant(
      of: find.byType(InteractiveViewer),
      matching: find.byType(RawImage),
    ),
  );

  testWidgets('a picture is as big as the screen till it is zoomed into', (
    tester,
  ) async {
    png = (await tester.runAsync(() async {
      final ui.Image big = await createTestImage(width: 3000, height: 2000);
      return (await big.toByteData(
        format: ui.ImageByteFormat.png,
      ))!.buffer.asUint8List();
    }))!;
    tester.view
      ..physicalSize = const Size(1200, 2400)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final MemoryImage full = MemoryImage(png);
    await open(tester, item(full));
    await decode(tester);
    expect(picture(tester).image!.width, 1200);
    final Rect shown = tester.getRect(find.byWidget(picture(tester)));
    expect(shown.width, 400);

    // A double tap, seen all the while.
    final Offset middle = tester.getCenter(find.byType(InteractiveViewer));
    await tester.tapAt(middle);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(middle);
    for (int i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 30));
      expect(picture(tester).image, isNotNull);
    }
    await decode(tester);
    expect(picture(tester).image!.width, 3000);
    // Laid out as before; only the zoom makes it bigger.
    final Size size = tester
        .renderObject<RenderBox>(find.byWidget(picture(tester)))
        .size;
    expect(size.width, closeTo(shown.width, 0.1));
    expect(size.height, closeTo(shown.height, 0.1));

    // The full one doesn't stay in memory.
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(imageCache.containsKey(full), isFalse);
  });

  testWidgets('one that fits the screen, and a GIF, stay as they are', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(1200, 2400)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (BuildContext built) {
            context = built;
            return const SizedBox();
          },
        ),
      ),
    );
    final MemoryImage picture = MemoryImage(Uint8List(0));
    expect(item(picture).imageFor(context), isA<ResizeImage>());
    expect(
      item(picture, width: 1200, height: 900).imageFor(context),
      same(picture),
    );
    expect(item(picture, source: 'a.gif').imageFor(context), same(picture));
  });
}
