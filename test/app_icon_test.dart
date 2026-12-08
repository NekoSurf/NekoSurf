import 'dart:convert';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_chan/settings/app_icon.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('every app icon', () {
    final List<dynamic> palettes =
        jsonDecode(File('tool/app_icons/palettes.json').readAsStringSync())
            as List<dynamic>;

    test('is drawn from a palette, but the original', () {
      expect(
        [for (final p in palettes) (p as Map<String, dynamic>)['id']],
        [
          for (final AppIcon icon in AppIcon.values)
            if (icon != AppIcon.og) icon.id,
        ],
      );
      expect(AppIcon.values.first, AppIcon.standard);
    });

    test('has a picture for the picker', () {
      for (final AppIcon icon in AppIcon.values) {
        expect(File(icon.picture).existsSync(), isTrue, reason: icon.picture);
      }
    });

    test("is an icon on iPhone, the standard one the app's own", () {
      final String project = File(
        'ios/Runner.xcodeproj/project.pbxproj',
      ).readAsStringSync();
      final List<String> alternates = [
        for (final AppIcon icon in AppIcon.values)
          if (icon != AppIcon.standard) 'AppIcon-${icon.id}',
      ];
      expect(File('ios/Runner/AppIcon.icon/icon.json').existsSync(), isTrue);
      for (final String name in alternates) {
        expect(
          File('ios/Runner/$name.icon/icon.json').existsSync(),
          isTrue,
          reason: name,
        );
        expect(project, contains('path = $name.icon;'));
      }
      final Iterable<String> listed = RegExp(
        r'ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES = "([^"]*)"',
      ).allMatches(project).map((m) => m[1]!);
      expect(listed, isNotEmpty);
      for (final String names in listed) {
        expect(names.split(' '), alternates);
      }
    });

    test('is a launcher entry on Android, only the standard one on', () {
      final String manifest = File(
        'android/app/src/main/AndroidManifest.xml',
      ).readAsStringSync();
      for (final AppIcon icon in AppIcon.values) {
        final RegExpMatch? alias = RegExp(
          '<activity-alias android:name="\\.Icon${icon.id}"[^>]*'
          'android:enabled="(true|false)" android:icon="@mipmap/([a-z_]+)"',
        ).firstMatch(manifest);
        expect(alias, isNotNull, reason: icon.id);
        expect(alias![1], icon == AppIcon.standard ? 'true' : 'false');
        if (icon != AppIcon.og) {
          final String xml =
              'android/app/src/main/res/mipmap-anydpi-v26/${alias[2]}.xml';
          expect(File(xml).existsSync(), isTrue, reason: xml);
        }
      }
      expect(
        RegExp('android.intent.category.LAUNCHER').allMatches(manifest).length,
        AppIcon.values.length,
      );
    });
  });

  group('the app icon picker', () {
    const MethodChannel channel = MethodChannel('nekosurf/app_icon');
    late String worn;
    late List<String> asked;
    late bool fails;

    setUp(() {
      worn = 'Midnight';
      asked = [];
      fails = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'get') {
              return worn;
            }
            final String id =
                (call.arguments as Map<Object?, Object?>)['id']! as String;
            asked.add(id);
            if (fails) {
              throw PlatformException(code: 'failed');
            }
            worn = id;
            return null;
          });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    // On [platform], put back before the test ends, as Flutter checks.
    void testOn(
      String description,
      Future<void> Function(WidgetTester) body, {
      TargetPlatform platform = TargetPlatform.iOS,
    }) {
      testWidgets(description, (tester) async {
        debugDefaultTargetPlatformOverride = platform;
        try {
          await body(tester);
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      });
    }

    Future<void> pump(WidgetTester tester) async {
      await tester.pumpWidget(
        const CupertinoApp(
          home: CupertinoPageScaffold(
            child: SingleChildScrollView(child: AppIconSettings()),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    bool selected(WidgetTester tester, AppIcon icon) => tester
        .widget<AppIconTile>(
          find.byWidgetPredicate((w) => w is AppIconTile && w.icon == icon),
        )
        .selected;

    testOn('offers every icon, with the worn one chosen', (tester) async {
      worn = 'OG';
      await pump(tester);
      expect(find.byType(AppIconTile), findsNWidgets(AppIcon.values.length));
      expect(selected(tester, AppIcon.og), isTrue);
      expect(selected(tester, AppIcon.midnight), isFalse);
    });

    testOn('wears the one tapped', (tester) async {
      await pump(tester);
      await tester.tap(find.bySemanticsLabel('Yotsuba B app icon'));
      await tester.pumpAndSettle();
      expect(asked, ['YotsubaB']);
      expect(selected(tester, AppIcon.yotsubaB), isTrue);
    });

    testOn("goes back to the worn one if it can't change", (tester) async {
      fails = true;
      await pump(tester);
      await tester.tap(find.bySemanticsLabel('Sakura app icon'));
      await tester.pumpAndSettle();
      expect(asked, ['Sakura']);
      expect(selected(tester, AppIcon.midnight), isTrue);
      expect(find.text("Couldn't change the app icon"), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    });

    testOn('the logo in the app wears the chosen icon too', (tester) async {
      worn = 'Sakura';
      await tester.pumpWidget(
        const CupertinoApp(
          home: CupertinoPageScaffold(
            child: SingleChildScrollView(
              child: Column(
                children: [AppLogo(size: 38, radius: 12), AppIconSettings()],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      bool logoShows(AppIcon icon) => find
          .descendant(
            of: find.byType(AppLogo),
            matching: find.byWidgetPredicate(
              (w) =>
                  w is Image &&
                  w.image is AssetImage &&
                  (w.image as AssetImage).assetName == icon.picture,
            ),
          )
          .evaluate()
          .isNotEmpty;
      expect(logoShows(AppIcon.sakura), isTrue);

      await tester.tap(find.bySemanticsLabel('Graphite app icon'));
      await tester.pumpAndSettle();
      expect(logoShows(AppIcon.graphite), isTrue);
    });

    testOn("isn't shown where the icon can't change", (tester) async {
      await pump(tester);
      expect(find.byType(AppIconTile), findsNothing);
    }, platform: TargetPlatform.macOS);
  });
}
