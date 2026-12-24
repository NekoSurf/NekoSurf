import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_chan/main.dart';
import 'package:flutter_chan/settings/settings_model.dart';
import 'package:flutter_chan/ui/colors.dart';
import 'package:flutter_chan/ui/dash_header.dart';
import 'package:flutter_chan/ui/dash_scaffold.dart';
import 'package:flutter_chan/ui/holiday_fall.dart';
import 'package:flutter_chan/ui/holidays.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

double _contrast(Color a, Color b) {
  final double la = a.computeLuminance();
  final double lb = b.computeLuminance();
  return (la > lb ? la + 0.05 : lb + 0.05) / (la > lb ? lb + 0.05 : la + 0.05);
}

/// What a page sees of the theme.
class _Probe extends StatelessWidget {
  const _Probe();

  static bool? isDark;
  static Color? accent;
  static Color? primary;
  static Color? page;

  @override
  Widget build(BuildContext context) {
    isDark = context.isDark;
    accent = context.accent;
    primary = CupertinoTheme.of(context).primaryColor;
    page = DashColors.page(context);
    return const SizedBox.expand();
  }
}

void main() {
  // A day that's no holiday, unless a test says otherwise.
  setUp(() => Holiday.clock = () => DateTime(2026, 11, 20));
  tearDown(() => Holiday.clock = DateTime.now);

  group('every theme', () {
    test('takes black text on its accent', () {
      for (final ThemeColor theme in ThemeColor.values) {
        expect(
          _contrast(theme.accent, const Color(0xFF000000)),
          greaterThan(4.5),
          reason: theme.name,
        );
      }
    });

    test('has an ink that reads on white', () {
      for (final ThemeColor theme in ThemeColor.values) {
        expect(
          _contrast(theme.ink, const Color(0xFFFFFFFF)),
          greaterThan(4.5),
          reason: theme.name,
        );
      }
    });

    test('has text that reads on its pages and cards, light and dark', () {
      for (final ThemeColor theme in ThemeColor.values) {
        for (final Brightness brightness in Brightness.values) {
          final DashPalette palette = theme.palette(brightness);
          final String which = '${theme.name} ${brightness.name}';
          for (final Color under in [palette.page, palette.card]) {
            expect(
              _contrast(palette.text, under),
              greaterThan(7),
              reason: which,
            );
            // The usual bar is 4.5: Cyan's light grey, kept from before
            // there were themes, is a hair under it on the page.
            expect(
              _contrast(palette.muted, under),
              greaterThan(4.45),
              reason: which,
            );
          }
        }
      }
    });

    test('has pages of its own', () {
      // On 4chan, Futaba and Burichan are on Yotsuba's and Yotsuba B's.
      final List<ThemeColor> themes = [
        for (final ThemeColor theme in ThemeColor.values)
          if (theme != ThemeColor.futaba && theme != ThemeColor.burichan) theme,
      ];
      for (final Brightness brightness in Brightness.values) {
        final Set<Color> pages = <Color>{
          for (final ThemeColor theme in themes) theme.palette(brightness).page,
        };
        expect(pages, hasLength(themes.length));
      }
    });

    test('has two colors, and an accent of its own', () {
      final Set<Color> accents = <Color>{};
      for (final ThemeColor theme in ThemeColor.values) {
        expect(theme.accent2, isNot(theme.accent), reason: theme.name);
        // OLED is Cyan's colors on black, and NekoSurf's are Cyan's too;
        // Futaba's and Burichan's are Yotsuba's and Yotsuba B's, as on 4chan.
        if (![
          ThemeColor.oled,
          ThemeColor.nekosurf,
          ThemeColor.futaba,
          ThemeColor.burichan,
        ].contains(theme)) {
          expect(accents.add(theme.accent), isTrue, reason: theme.name);
        }
      }
    });
  });

  test('OLED is pure black, light or dark', () {
    for (final Brightness brightness in Brightness.values) {
      expect(ThemeColor.oled.palette(brightness).page, const Color(0xFF000000));
    }
    expect(ThemeColor.oled.fixedBrightness, Brightness.dark);
  });

  test('only OLED, NekoSurf and 4chan keep to light or dark', () {
    expect(
      {
        for (final ThemeColor theme in ThemeColor.values)
          if (theme.fixedBrightness case final Brightness fixed) theme: fixed,
      },
      {
        ThemeColor.oled: Brightness.dark,
        ThemeColor.nekosurf: Brightness.dark,
        ThemeColor.yotsuba: Brightness.light,
        ThemeColor.yotsubaB: Brightness.light,
        ThemeColor.futaba: Brightness.light,
        ThemeColor.burichan: Brightness.light,
        ThemeColor.tomorrow: Brightness.dark,
        ThemeColor.photon: Brightness.light,
      },
    );
  });

  test("4chan's styles are in its stylesheets' colors", () {
    expect(
      [
        for (final ThemeColor theme in ThemeColor.values)
          if (theme.chanStyle != null) theme,
      ],
      [
        ThemeColor.yotsuba,
        ThemeColor.yotsubaB,
        ThemeColor.futaba,
        ThemeColor.burichan,
        ThemeColor.tomorrow,
        ThemeColor.photon,
      ],
    );
    // Its page, its posts' boxes and its text; then a post's name, subject
    // and quotes, and whether it's in Times.
    final Map<ThemeColor, List<Object?>> colors = {
      ThemeColor.yotsuba: [0xFFFFFFEE, 0xFFF0E0D6, 0xFF800000],
      ThemeColor.yotsubaB: [0xFFEEF2FF, 0xFFD6DAF0, 0xFF000000],
      ThemeColor.futaba: [0xFFFFFFEE, 0xFFF0E0D6, 0xFF800000],
      ThemeColor.burichan: [0xFFEEF2FF, 0xFFD6DAF0, 0xFF000000],
      ThemeColor.tomorrow: [0xFF1D1F21, 0xFF282A2E, 0xFFC5C8C6],
      ThemeColor.photon: [0xFFEEEEEE, 0xFFDDDDDD, 0xFF333333],
    };
    final Map<ThemeColor, List<Object?>> posts = {
      ThemeColor.yotsuba: [0xFF117743, 0xFFCC1105, 0xFF000080, false],
      ThemeColor.yotsubaB: [0xFF117743, 0xFF0F0C5D, 0xFFDD0000, false],
      ThemeColor.futaba: [0xFF117743, 0xFFCC1105, 0xFF000080, true],
      ThemeColor.burichan: [0xFF117743, 0xFF0F0C5D, 0xFFDD0000, true],
      ThemeColor.tomorrow: [0xFFC5C8C6, 0xFFB294BB, 0xFF5F89AC, false],
      ThemeColor.photon: [0xFF004A99, 0xFF111111, 0xFFFF6600, false],
    };
    for (final ThemeColor theme in colors.keys) {
      for (final Brightness brightness in Brightness.values) {
        final DashPalette palette = theme.palette(brightness);
        expect(
          [
            palette.page.toARGB32(),
            palette.card.toARGB32(),
            palette.text.toARGB32(),
          ],
          colors[theme],
          reason: theme.name,
        );
      }
      final ChanStyle style = theme.chanStyle!;
      expect(
        [
          style.name.toARGB32(),
          style.subject.toARGB32(),
          style.quoteLink.toARGB32(),
          style.serif,
        ],
        posts[theme],
        reason: theme.name,
      );
    }
    // Only Yotsuba and Yotsuba B fade in at the top.
    expect(ChanStyle.yotsuba.fade, isNotNull);
    expect(ChanStyle.yotsubaB.fade, isNotNull);
    expect(ChanStyle.futaba.fade, isNull);
    expect(ChanStyle.burichan.fade, isNull);
  });

  test("NekoSurf is its website's colors, dark either way", () {
    expect(ThemeColor.nekosurf.accent, const Color(0xFF6DD4EC));
    expect(ThemeColor.nekosurf.accent2, const Color(0xFFA78BFA));
    for (final Brightness brightness in Brightness.values) {
      final DashPalette palette = ThemeColor.nekosurf.palette(brightness);
      expect(palette.page, const Color(0xFF08090D));
      expect(palette.text, const Color(0xFFE8EAF0));
      expect(palette.muted, const Color(0xFF8A8FA8));
    }
    expect(
      [
        for (final ThemeColor theme in ThemeColor.values)
          if (theme.isNekoSurf) theme,
      ],
      [ThemeColor.nekosurf],
    );
  });

  testWidgets("a page in NekoSurf's colors has its grid and glow and a "
      'gradient title', (tester) async {
    Future<void> pumpPage(ThemeColor theme) => tester.pumpWidget(
      DashTheme(
        color: theme,
        child: const MaterialApp(
          home: DashScaffold(title: 'Boards', slivers: []),
        ),
      ),
    );
    Finder titleGradient() => find.descendant(
      of: find.byType(DashHeader),
      matching: find.byType(ShaderMask),
    );

    await pumpPage(ThemeColor.nekosurf);
    expect(find.byType(GridGlow), findsOneWidget);
    expect(titleGradient(), findsOneWidget);
    expect(find.text('Boards'), findsOneWidget);

    await pumpPage(ThemeColor.cyan);
    expect(find.byType(GridGlow), findsNothing);
    expect(titleGradient(), findsNothing);
  });

  testWidgets('flat, a page has no glow, fade or gradient title', (
    tester,
  ) async {
    late List<Color> blended;
    Future<void> pumpPage(ThemeColor theme, {required bool flat}) =>
        tester.pumpWidget(
          DashTheme(
            color: theme,
            flat: flat,
            child: MaterialApp(
              home: DashScaffold(
                title: 'Boards',
                slivers: [
                  SliverToBoxAdapter(
                    child: Builder(
                      builder: (context) {
                        blended = context.blend([
                          context.accent,
                          context.accent2,
                        ]);
                        return const SizedBox();
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
    int gradients() => tester
        .widgetList<DecoratedBox>(find.byType(DecoratedBox))
        .where(
          (DecoratedBox box) => switch (box.decoration) {
            BoxDecoration(gradient: _?) => true,
            _ => false,
          },
        )
        .length;

    for (final ThemeColor theme in [ThemeColor.cyan, ThemeColor.yotsuba]) {
      await pumpPage(theme, flat: false);
      expect(gradients(), 1, reason: theme.name);
      await pumpPage(theme, flat: true);
      expect(gradients(), 0, reason: theme.name);
    }

    await pumpPage(ThemeColor.nekosurf, flat: false);
    expect(blended, [ThemeColor.nekosurf.accent, ThemeColor.nekosurf.accent2]);
    await pumpPage(ThemeColor.nekosurf, flat: true);
    expect(blended, [ThemeColor.nekosurf.accent, ThemeColor.nekosurf.accent]);
    expect(find.byType(GridGlow), findsNothing);
    expect(
      find.descendant(
        of: find.byType(DashHeader),
        matching: find.byType(ShaderMask),
      ),
      findsNothing,
    );
    expect(find.text('Boards'), findsOneWidget);
  });

  testWidgets("a page in 4chan's colors has its board title's color", (
    tester,
  ) async {
    Future<void> pumpPage(ThemeColor theme) => tester.pumpWidget(
      DashTheme(
        color: theme,
        child: const MaterialApp(
          home: DashScaffold(title: 'Boards', slivers: []),
        ),
      ),
    );
    Color? titleColor() =>
        tester.widget<Text>(find.text('Boards')).style?.color;

    await pumpPage(ThemeColor.yotsubaB);
    expect(titleColor(), const Color(0xFFAF0A0F));
    expect(find.byType(GridGlow), findsNothing);

    await pumpPage(ThemeColor.yotsuba);
    expect(titleColor(), const Color(0xFF800000));
  });

  test('Cyan keeps the colors from before there were themes', () {
    final DashPalette dark = ThemeColor.cyan.palette(Brightness.dark);
    final DashPalette light = ThemeColor.cyan.palette(Brightness.light);
    expect(dark.page, const Color(0xFF0B0D11));
    expect(dark.card, const Color(0xFF141520));
    expect(dark.text, const Color(0xFFE8EAF0));
    expect(dark.muted, const Color(0xFF8A8FA8));
    expect(light.page, const Color(0xFFF4F5F7));
    expect(light.card, const Color(0xFFFFFFFF));
    expect(light.text, const Color(0xFF14161F));
    expect(light.muted, const Color(0xFF6B7085));
  });

  test('Auto follows the phone, the others stay put', () {
    for (final Brightness phone in Brightness.values) {
      expect(Appearance.system.brightness(phone), phone);
      expect(Appearance.light.brightness(phone), Brightness.light);
      expect(Appearance.dark.brightness(phone), Brightness.dark);
    }
  });

  testWidgets('what is built without a theme gets the first one', (
    tester,
  ) async {
    await tester.pumpWidget(const _Probe());
    expect(_Probe.accent, ThemeColor.cyan.accent);
  });

  testWidgets('the app takes the appearance and color as they change', (
    tester,
  ) async {
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    SharedPreferences.setMockInitialValues({});
    final SettingsProvider settings = SettingsProvider(
      await SharedPreferences.getInstance(),
    );
    await tester.pumpWidget(
      ChangeNotifierProvider<SettingsProvider>.value(
        value: settings,
        child: const AppWithTheme(home: _Probe()),
      ),
    );
    // NekoSurf's own to begin with, dark on a light phone.
    expect(settings.themeColor.value, ThemeColor.nekosurf);
    expect(_Probe.isDark, isTrue);
    expect(_Probe.page, const Color(0xFF08090D));

    await settings.themeColor.set(ThemeColor.cyan);
    await tester.pump();
    expect(_Probe.isDark, isFalse);
    expect(_Probe.accent, ThemeColor.cyan.accent);
    // Light, buttons and text cursors take the darker shade.
    expect(_Probe.primary, ThemeColor.cyan.ink);

    await settings.appearance.set(Appearance.dark);
    await settings.themeColor.set(ThemeColor.red);
    await tester.pump();
    expect(_Probe.isDark, isTrue);
    expect(_Probe.accent, ThemeColor.red.accent);
    expect(_Probe.primary, ThemeColor.red.accent);
    // The whole page takes the theme, not just what's highlighted.
    expect(_Probe.page, ThemeColor.red.palette(Brightness.dark).page);

    // Back to the phone's.
    await settings.appearance.set(Appearance.system);
    await tester.pump();
    expect(_Probe.isDark, isFalse);

    // OLED stays dark on a light phone, whatever the appearance.
    await settings.themeColor.set(ThemeColor.oled);
    await tester.pump();
    expect(_Probe.isDark, isTrue);
    expect(_Probe.page, const Color(0xFF000000));
    await settings.appearance.set(Appearance.light);
    await tester.pump();
    expect(_Probe.isDark, isTrue);

    // So does NekoSurf.
    await settings.themeColor.set(ThemeColor.nekosurf);
    await tester.pump();
    expect(_Probe.isDark, isTrue);
    expect(_Probe.page, const Color(0xFF08090D));

    // And 4chan's stay light, even when dark is chosen.
    await settings.appearance.set(Appearance.dark);
    await settings.themeColor.set(ThemeColor.yotsuba);
    await tester.pump();
    expect(_Probe.isDark, isFalse);
    expect(_Probe.page, const Color(0xFFFFFFEE));
    // Light, buttons and text cursors take its maroon.
    expect(_Probe.primary, const Color(0xFF800000));

    // But for Tomorrow, which stays dark.
    await settings.appearance.set(Appearance.light);
    await settings.themeColor.set(ThemeColor.tomorrow);
    await tester.pump();
    expect(_Probe.isDark, isTrue);
    expect(_Probe.page, const Color(0xFF1D1F21));
  });

  testWidgets('on a holiday the app wears its colors, unless turned off', (
    tester,
  ) async {
    Holiday.clock = () => DateTime(2026, 12, 24, 20);
    SharedPreferences.setMockInitialValues({});
    final SettingsProvider settings = SettingsProvider(
      await SharedPreferences.getInstance(),
    );
    await settings.themeColor.set(ThemeColor.blue);
    await tester.pumpWidget(
      ChangeNotifierProvider<SettingsProvider>.value(
        value: settings,
        child: const AppWithTheme(home: _Probe()),
      ),
    );
    expect(_Probe.accent, ThemeColor.christmas.accent);
    // Chosen is still chosen, for after.
    expect(settings.themeColor.value, ThemeColor.blue);

    await settings.holidayColors.set(false);
    await tester.pump();
    expect(_Probe.accent, ThemeColor.blue.accent);

    // NekoSurf, the first, wears them too.
    await settings.holidayColors.set(true);
    await settings.themeColor.set(ThemeColor.nekosurf);
    await tester.pump();
    expect(_Probe.accent, ThemeColor.christmas.accent);

    // And so does OLED, black again after.
    await settings.themeColor.set(ThemeColor.oled);
    await tester.pump();
    expect(_Probe.accent, ThemeColor.christmas.accent);
    expect(_Probe.page, isNot(const Color(0xFF000000)));
    await settings.holidayColors.set(false);
    await tester.pump();
    expect(_Probe.page, const Color(0xFF000000));
    await settings.holidayColors.set(true);

    // And 4chan's styles, theirs again after.
    await settings.themeColor.set(ThemeColor.yotsubaB);
    await tester.pump();
    expect(_Probe.accent, ThemeColor.christmas.accent);
    expect(_Probe.page, isNot(const Color(0xFFEEF2FF)));
    await settings.holidayColors.set(false);
    await tester.pump();
    expect(_Probe.page, const Color(0xFFEEF2FF));
    expect(_Probe.accent, ThemeColor.yotsubaB.accent);
  });

  testWidgets("a holiday's snow falls over the app, on its own switch", (
    tester,
  ) async {
    Holiday.clock = () => DateTime(2026, 12, 24, 20);
    SharedPreferences.setMockInitialValues({});
    final SettingsProvider settings = SettingsProvider(
      await SharedPreferences.getInstance(),
    );
    await tester.pumpWidget(
      ChangeNotifierProvider<SettingsProvider>.value(
        value: settings,
        child: const AppWithTheme(home: _Probe()),
      ),
    );
    expect(find.byType(HolidayFall), findsOneWidget);

    // Without the colors, it still snows.
    await settings.holidayColors.set(false);
    await tester.pump();
    expect(_Probe.accent, ThemeColor.cyan.accent);
    expect(find.byType(HolidayFall), findsOneWidget);

    await settings.holidayFall.set(false);
    await tester.pump();
    expect(find.byType(HolidayFall), findsNothing);
  });

  testWidgets("no snow when it isn't a holiday", (tester) async {
    SharedPreferences.setMockInitialValues({});
    final SettingsProvider settings = SettingsProvider(
      await SharedPreferences.getInstance(),
    );
    await tester.pumpWidget(
      ChangeNotifierProvider<SettingsProvider>.value(
        value: settings,
        child: const AppWithTheme(home: _Probe()),
      ),
    );
    expect(find.byType(HolidayFall), findsNothing);
  });

  testWidgets('a chosen holiday stays all year', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final SettingsProvider settings = SettingsProvider(
      await SharedPreferences.getInstance(),
    );
    await tester.pumpWidget(
      ChangeNotifierProvider<SettingsProvider>.value(
        value: settings,
        child: const AppWithTheme(home: _Probe()),
      ),
    );
    expect(_Probe.accent, ThemeColor.cyan.accent);

    await settings.holiday.set(HolidayChoice.christmas);
    await tester.pump();
    expect(_Probe.accent, ThemeColor.christmas.accent);
    expect(find.byType(HolidayFall), findsOneWidget);

    await settings.holiday.set(HolidayChoice.byDate);
    await tester.pump();
    expect(_Probe.accent, ThemeColor.cyan.accent);
    expect(find.byType(HolidayFall), findsNothing);
  });
}
