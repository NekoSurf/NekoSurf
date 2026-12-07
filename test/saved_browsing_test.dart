import 'package:flutter/material.dart';
import 'package:flutter_chan/saved/saved_browsing.dart';
import 'package:flutter_chan/settings/settings_model.dart';
import 'package:flutter_chan/ui/pinch_to_resize.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('the sort order is kept for next time', () async {
    SharedPreferences.setMockInitialValues({});
    final SharedPreferences prefs = await SharedPreferences.getInstance();

    final SavedBrowsing first = SavedBrowsing(SettingsProvider(prefs));
    expect(first.newestFirst, isTrue);
    first.setNewestFirst(false);

    final SavedBrowsing next = SavedBrowsing(SettingsProvider(prefs));
    expect(next.newestFirst, isFalse);
  });

  test('as many columns fit as the size pinched to allows', () async {
    SharedPreferences.setMockInitialValues({});
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final SavedBrowsing browsing = SavedBrowsing(SettingsProvider(prefs));
    const double phone = 440, iPad = 1024;

    expect(browsing.columnsFor(phone), 2);
    expect(browsing.columnsFor(iPad), 4);
    browsing.resize(bigger: true);
    expect(browsing.columnsFor(phone), 1);
    expect(browsing.columnsFor(iPad), 2);
    browsing
      ..resize(bigger: false)
      ..resize(bigger: false);
    expect(browsing.columnsFor(phone), 3);
    expect(browsing.columnsFor(iPad), 7);
  });

  testWidgets('pinching makes the cards smaller or bigger, a size a pinch', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final SavedBrowsing browsing = SavedBrowsing(SettingsProvider(prefs));
    // As the Saved tab: rebuilt when the size changes, over a list that
    // scrolls.
    await tester.pumpWidget(
      MaterialApp(
        home: ListenableBuilder(
          listenable: browsing,
          builder: (context, _) => PinchToResize(
            onPinch: browsing.resize,
            child: CustomScrollView(
              slivers: [
                SliverList.builder(
                  itemCount: 100,
                  itemBuilder: (context, i) =>
                      SizedBox(height: 50, child: Text('$i')),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    final Finder list = find.byType(CustomScrollView);
    expect(browsing.tileSize, SavedTileSize.medium);

    // Fingers together: smaller, as in Photos.
    await _pinch(tester, list, from: 300, to: 60);
    expect(browsing.tileSize, SavedTileSize.small);

    await _pinch(tester, list, from: 60, to: 300);
    expect(browsing.tileSize, SavedTileSize.medium);
    await _pinch(tester, list, from: 60, to: 300);
    expect(browsing.tileSize, SavedTileSize.large);
    // Already the biggest.
    await _pinch(tester, list, from: 60, to: 300);
    expect(browsing.tileSize, SavedTileSize.large);

    await _pinch(tester, list, from: 300, to: 60);
    expect(browsing.tileSize, SavedTileSize.medium);
    // Kept for next time.
    expect(
      SavedBrowsing(SettingsProvider(prefs)).tileSize,
      SavedTileSize.medium,
    );
  });
}

/// Pinches [finder]'s middle: the fingers [from] apart, then [to] apart.
Future<void> _pinch(
  WidgetTester tester,
  Finder finder, {
  required double from,
  required double to,
}) async {
  final Offset middle = tester.getCenter(finder);
  final TestGesture left = await tester.startGesture(
    middle - Offset(from / 2, 0),
    pointer: 1,
  );
  final TestGesture right = await tester.startGesture(
    middle + Offset(from / 2, 0),
    pointer: 2,
  );
  for (int step = 1; step <= 10; step++) {
    final double apart = from + (to - from) * step / 10;
    await left.moveTo(middle - Offset(apart / 2, 0));
    await right.moveTo(middle + Offset(apart / 2, 0));
    await tester.pump(const Duration(milliseconds: 16));
  }
  await left.up();
  await right.up();
  await tester.pumpAndSettle();
}
