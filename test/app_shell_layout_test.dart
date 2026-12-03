import 'package:flutter/services.dart';
import 'package:flutter_chan/main.dart';
import 'package:flutter_chan/settings/settings_model.dart';
import 'package:flutter_chan/ui/dash_header.dart';
import 'package:flutter_chan/ui/master_detail.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  Future<void> pumpApp(WidgetTester tester, Size window) async {
    tester.view.physicalSize = window;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      AppRoot(prefs: prefs, settings: SettingsProvider(prefs)),
    );
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('on a phone, the tabs are along the bottom', (tester) async {
    await pumpApp(tester, const Size(390, 844));

    expect(find.byType(DashTabBar), findsOneWidget);
    expect(find.byType(DashSideBar), findsNothing);
  });

  testWidgets('in a wide window, the tabs are down the side, and pages '
      'beside them', (tester) async {
    await pumpApp(tester, const Size(1194, 834));

    expect(find.byType(DashSideBar), findsOneWidget);
    expect(find.byType(DashTabBar), findsNothing);
    expect(
      tester.getTopLeft(find.text('NekoSurf').first).dx,
      greaterThan(kDashSideBarWidth),
    );

    await tester.tap(find.text('Settings').first);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Appearance'), findsWidgets);
  });

  testWidgets('on an iPhone on its side, the tabs fold away while Bookmarks '
      'asks, and come back for the other tabs', (tester) async {
    tester.view.padding = const FakeViewPadding(
      left: 62,
      right: 62,
      bottom: 21,
    );
    await pumpApp(tester, const Size(874, 402));
    // The sidebar and the page's header reach the window's edges, across
    // what's kept clear of the camera and the corners.
    expect(
      tester.getRect(find.byType(DashSideBar)),
      const Rect.fromLTRB(0, 0, 174, 402),
    );
    expect(tester.getRect(find.byType(DashHeader)).right, 874);
    await tester.tap(find.text('Bookmarks').first);
    await tester.pump(const Duration(milliseconds: 500));

    // As for a thread beside its list.
    final Finder bookmarks = find.byType(MasterDetail);
    tester
        .widget<SideBarFold>(
          find.ancestor(of: bookmarks, matching: find.byType(SideBarFold)),
        )
        .fold!(true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(DashSideBar), findsNothing);
    // The page has the window, less what's kept clear of the camera and
    // the corners.
    expect(tester.getRect(bookmarks), const Rect.fromLTRB(62, 0, 812, 402));

    // Another tab, from the keyboard, has them back.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('NekoSurf'), findsWidgets);
    expect(find.byType(DashSideBar), findsOneWidget);

    // And Bookmarks has them away again.
    await tester.tap(find.text('Bookmarks').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(DashSideBar), findsNothing);
  });

  testWidgets('turning an iPhone keeps the tab shown', (tester) async {
    await pumpApp(tester, const Size(402, 874));
    await tester.tap(find.text('Settings').first);
    await tester.pump(const Duration(milliseconds: 500));

    // On its side, it keeps clear of the camera and the corners.
    tester.view.physicalSize = const Size(874, 402);
    tester.view.padding = const FakeViewPadding(
      left: 62,
      right: 62,
      bottom: 21,
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(DashSideBar), findsOneWidget);
    expect(find.text('Appearance'), findsWidgets);

    tester.view.physicalSize = const Size(402, 874);
    tester.view.resetPadding();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(DashTabBar), findsOneWidget);
    expect(find.text('Appearance'), findsWidgets);
  });

  testWidgets('a tab keeps its place when the window gets narrow', (
    tester,
  ) async {
    await pumpApp(tester, const Size(1194, 834));
    await tester.tap(find.text('Settings').first);
    await tester.pump(const Duration(milliseconds: 500));

    tester.view.physicalSize = const Size(390, 844);
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.byType(DashTabBar), findsOneWidget);
    expect(find.text('Appearance'), findsWidgets);
  });
}
