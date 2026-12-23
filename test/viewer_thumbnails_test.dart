import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_chan/media/shared_media_viewer.dart';
import 'package:flutter_chan/settings/settings_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('the thumbnails open with the one shown in the middle, and '
      'follow it', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final SettingsProvider settings = SettingsProvider(
      await SharedPreferences.getInstance(),
    );
    int shown = 40;
    await tester.pumpWidget(
      ChangeNotifierProvider<SettingsProvider>.value(
        value: settings,
        child: MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) => SharedMediaViewer(
              items: [
                for (int i = 1; i <= 100; i++)
                  SharedMediaViewerItem(
                    id: '$i',
                    name: '$i.jpg',
                    source: '$i.jpg',
                    isVideo: false,
                    imageProvider: MemoryImage(Uint8List(0)),
                  ),
              ],
              index: shown,
              onClose: () {},
              actions: const [],
              onIndexChanged: (int index) => setState(() => shown = index),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    double middleOf(String label) =>
        tester.getCenter(find.bySemanticsLabel(label)).dx;
    final double screenMiddle =
        tester.view.physicalSize.width / tester.view.devicePixelRatio / 2;
    expect(middleOf('41 of 100'), moreOrLessEquals(screenMiddle, epsilon: 5));

    await tester.tap(find.bySemanticsLabel('43 of 100'));
    await tester.pumpAndSettle();
    expect(shown, 42);
    expect(middleOf('43 of 100'), moreOrLessEquals(screenMiddle, epsilon: 5));
  });

  testWidgets(
    'the bars slide off by the same distance, whatever their height',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final SettingsProvider settings = SettingsProvider(
        await SharedPreferences.getInstance(),
      );
      await tester.pumpWidget(
        ChangeNotifierProvider<SettingsProvider>.value(
          value: settings,
          child: MaterialApp(
            home: SharedMediaViewer(
              items: [
                for (int i = 1; i <= 3; i++)
                  SharedMediaViewerItem(
                    id: '$i',
                    name: '$i.jpg',
                    source: '$i.jpg',
                    isVideo: false,
                    imageProvider: MemoryImage(Uint8List(0)),
                  ),
              ],
              index: 0,
              onClose: () {},
              actions: const [],
              onIndexChanged: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      double top() => tester.getTopLeft(find.text('1 of 3')).dy;
      double thumbnails() => tester
          .getTopLeft(
            find.descendant(
              of: find.byKey(const ValueKey<String>('thumbnail strip')),
              matching: find.byType(ListView),
            ),
          )
          .dy;
      final double topShown = top();
      final double thumbnailsShown = thumbnails();

      await tester.tapAt(tester.getCenter(find.byType(SharedMediaViewer)));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      expect(topShown - top(), greaterThan(0));
      expect(
        thumbnails() - thumbnailsShown,
        moreOrLessEquals(topShown - top(), epsilon: 0.01),
      );
    },
  );
}
