import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_chan/chan/post.dart';
import 'package:flutter_chan/saved/saved_attachments_model.dart';
import 'package:flutter_chan/settings/settings_model.dart';
import 'package:flutter_chan/thread/media_viewer_route.dart';
import 'package:flutter_chan/ui/back_swipe_route.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Android's back gesture: the app gets the start of the swipe from the edge,
/// Android then takes it away, and goes back itself once it's let go.
Future<void> _androidBack(WidgetTester tester) async {
  final TestGesture gesture = await tester.startGesture(const Offset(4, 300));
  for (int i = 1; i <= 4; i++) {
    await gesture.moveBy(
      const Offset(20, 0),
      timeStamp: Duration(milliseconds: 8 * i),
    );
    await tester.pump(const Duration(milliseconds: 8));
  }
  await gesture.cancel();
  await tester.pump(const Duration(milliseconds: 50));
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
}

void main() {
  for (final bool anywhere in [true, false]) {
    group('with Swipe anywhere to go back ${anywhere ? 'on' : 'off'}', () {
      late GlobalKey<NavigatorState> navigator;

      /// A board with a thread open over it, as the app has them.
      Future<void> openThread(WidgetTester tester) async {
        SharedPreferences.setMockInitialValues({});
        final SharedPreferences prefs = await SharedPreferences.getInstance();
        navigator = GlobalKey<NavigatorState>();
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider(create: (_) => SettingsProvider(prefs)),
              ChangeNotifierProvider(
                create: (_) => SavedAttachmentsProvider(prefs),
              ),
            ],
            child: BackSwipeAnywhere(
              enabled: anywhere,
              child: MaterialApp(
                navigatorKey: navigator,
                theme: ThemeData(
                  // As in the app (main.dart).
                  pageTransitionsTheme: const PageTransitionsTheme(
                    builders: {
                      TargetPlatform.android: CupertinoPageTransitionsBuilder(),
                    },
                  ),
                ),
                home: const Scaffold(body: Text('home')),
              ),
            ),
          ),
        );
        for (final String page in ['board', 'thread']) {
          navigator.currentState!.push(
            BackSwipePageRoute<void>(
              builder: (_) =>
                  Scaffold(body: SizedBox.expand(child: Text(page))),
            ),
          );
          await tester.pumpAndSettle();
        }
      }

      testWidgets("Android's back closes only the viewer", (tester) async {
        await openThread(tester);
        navigator.currentState!.push(
          ThreadMediaViewerRoute(
            mediaPosts: [Post(board: 'g', no: 1, tim: 1, ext: '.jpg')],
            initialIndex: 0,
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(find.text('thread').hitTestable(), findsNothing);

        await _androidBack(tester);
        expect(find.text('thread').hitTestable(), findsOneWidget);
        expect(navigator.currentState!.userGestureInProgress, isFalse);
      });

      testWidgets('the viewer keeps which posts it has shown', (tester) async {
        await openThread(tester);
        final ThreadMediaViewerRoute viewer = ThreadMediaViewerRoute(
          mediaPosts: [
            for (int no = 1; no <= 4; no++)
              Post(board: 'g', no: no, tim: no, ext: '.jpg'),
          ],
          initialIndex: 1,
        );
        navigator.currentState!.push(viewer);
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(viewer.viewedPosts, {2});

        await tester.flingFrom(
          const Offset(400, 450),
          const Offset(0, -350),
          2000,
        );
        for (int i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(viewer.viewedPosts, {2, 3});
        await _androidBack(tester);
      });

      testWidgets('a page with sideways drags goes back from the edge only', (
        tester,
      ) async {
        await openThread(tester);
        Future<void> openPages() async {
          navigator.currentState!.push(
            BackSwipePageRoute<void>(
              edgeOnly: true,
              builder: (_) =>
                  PageView(children: const [Text('first'), Text('second')]),
            ),
          );
          await tester.pumpAndSettle();
        }

        await openPages();
        await tester.timedDragFrom(
          const Offset(300, 300),
          const Offset(450, 0),
          const Duration(milliseconds: 600),
        );
        await tester.pumpAndSettle();
        expect(find.text('first').hitTestable(), findsOneWidget);

        await tester.timedDragFrom(
          const Offset(4, 300),
          const Offset(600, 0),
          const Duration(milliseconds: 600),
        );
        await tester.pumpAndSettle();
        expect(find.text('first'), findsNothing);
        expect(find.text('thread').hitTestable(), findsOneWidget);

        await openPages();
        await _androidBack(tester);
        expect(find.text('first'), findsNothing);
        expect(find.text('thread').hitTestable(), findsOneWidget);
      });

      testWidgets("Android's back closes only the thread", (tester) async {
        await openThread(tester);
        await _androidBack(tester);
        expect(find.text('thread'), findsNothing);
        expect(find.text('board').hitTestable(), findsOneWidget);
        expect(navigator.currentState!.userGestureInProgress, isFalse);
      });

      testWidgets('a swipe from the edge still goes back', (tester) async {
        await openThread(tester);
        await tester.timedDragFrom(
          const Offset(4, 300),
          const Offset(600, 0),
          const Duration(milliseconds: 600),
        );
        await tester.pumpAndSettle();
        expect(find.text('thread'), findsNothing);
        expect(find.text('board').hitTestable(), findsOneWidget);
      });
    });
  }
}
