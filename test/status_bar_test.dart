import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_chan/ui/status_bar.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // What the phone was told, in order: hidden or not.
  final List<bool> told = <bool>[];

  setUp(() {
    told.clear();
    final TestDefaultBinaryMessenger messenger =
        TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('nekosurf/status_bar'),
      (MethodCall call) async {
        told.add(call.arguments as bool);
        return null;
      },
    );
    messenger.setMockMethodCallHandler(SystemChannels.platform, (
      MethodCall call,
    ) async {
      if (call.method == 'SystemChrome.setEnabledSystemUIOverlays') {
        told.add(
          !(call.arguments as List<Object?>).contains('SystemUiOverlay.top'),
        );
      }
      return null;
    });
  });

  const TargetPlatformVariant phones = TargetPlatformVariant(<TargetPlatform>{
    TargetPlatform.iOS,
    TargetPlatform.android,
  });

  testWidgets('goes with the controls, and is back as the page closes', (
    tester,
  ) async {
    final ValueNotifier<bool> hidden = ValueNotifier<bool>(false);
    addTearDown(hidden.dispose);
    final GlobalKey<NavigatorState> navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(navigatorKey: navigator, home: const SizedBox()),
    );
    navigator.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => ValueListenableBuilder<bool>(
          valueListenable: hidden,
          builder: (_, bool hidden, _) =>
              HidesStatusBar(hidden: hidden, child: const SizedBox()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(told, isEmpty);

    hidden.value = true;
    await tester.pump();
    expect(told, [true]);

    // A menu over it leaves it hidden; another page doesn't.
    showDialog<void>(
      context: navigator.currentContext!,
      builder: (_) => const Text('Menu'),
    );
    await tester.pumpAndSettle();
    expect(told, [true]);
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    navigator.currentState!.push(
      MaterialPageRoute<void>(builder: (_) => const Text('Page')),
    );
    await tester.pumpAndSettle();
    expect(told, [true, false]);
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(told, [true, false, true]);

    // Back as it starts to close, not once it's gone.
    navigator.currentState!.pop();
    await tester.pump();
    expect(told, [true, false, true, false]);
    await tester.pumpAndSettle();
    expect(told, [true, false, true, false]);
  }, variant: phones);
}
