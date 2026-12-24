import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

extension DarkMode on BuildContext {
  bool get isDark => CupertinoTheme.brightnessOf(this) == Brightness.dark;
}

/// The colors of the theme chosen in Settings.
extension ThemeColors on BuildContext {
  ThemeColor get themeColor => DashTheme.of(this);

  /// See [ThemeColor.accent].
  Color get accent => themeColor.accent;

  /// See [ThemeColor.accent2].
  Color get accent2 => themeColor.accent2;

  /// See [DashTheme.flat].
  bool get isFlat => DashTheme.flatOf(this);

  /// The colors of a gradient that's only for looks: the first all the way,
  /// when the app is flat. Not for those that darken a picture for the text
  /// on it.
  List<Color> blend(List<Color> colors) =>
      isFlat ? List<Color>.filled(colors.length, colors.first) : colors;
}

/// A theme to choose in Settings: the colors the app highlights with, and the
/// [palette] of the pages, cards and text they're on.
///
/// Every [accent] is light enough for black text on it, like the selected
/// segment of a choice.
enum ThemeColor {
  /// The app's own, and the first: the look of NekoSurf's website, always
  /// dark, its near-black with Cyan's colors, a faint grid glowing at the top
  /// of a page (see GridGlow) and page titles fading from one color into the
  /// other.
  nekosurf('NekoSurf', Color(0xFF6DD4EC), Color(0xFFA78BFA), Color(0xFF0E7C9B)),
  cyan('Cyan', Color(0xFF6DD4EC), Color(0xFFA78BFA), Color(0xFF0E7C9B)),
  blue('Blue', Color(0xFF60A5FA), Color(0xFFC084FC), Color(0xFF1D4ED8)),
  indigo('Indigo', Color(0xFF818CF8), Color(0xFFE879F9), Color(0xFF4338CA)),
  violet('Violet', Color(0xFFA78BFA), Color(0xFFF472B6), Color(0xFF6D28D9)),
  purple('Purple', Color(0xFFC084FC), Color(0xFFFB7185), Color(0xFF7E22CE)),
  fuchsia('Fuchsia', Color(0xFFE879F9), Color(0xFF818CF8), Color(0xFFA21CAF)),
  pink('Pink', Color(0xFFF472B6), Color(0xFFA78BFA), Color(0xFFBE185D)),
  rose('Rose', Color(0xFFFB7185), Color(0xFFC084FC), Color(0xFFBE123C)),
  red('Red', Color(0xFFF87171), Color(0xFFFB923C), Color(0xFFB91C1C)),
  orange('Orange', Color(0xFFFB923C), Color(0xFFF472B6), Color(0xFFC2410C)),
  amber('Amber', Color(0xFFFBBF24), Color(0xFFFB7185), Color(0xFFB45309)),
  lime('Lime', Color(0xFFA3E635), Color(0xFF2DD4BF), Color(0xFF4D7C0F)),
  green('Green', Color(0xFF4ADE80), Color(0xFF60A5FA), Color(0xFF15803D)),
  emerald('Emerald', Color(0xFF34D399), Color(0xFF818CF8), Color(0xFF047857)),
  teal('Teal', Color(0xFF2DD4BF), Color(0xFFA78BFA), Color(0xFF0F766E)),

  /// Pure black, for OLED screens, which then light no pixels there: always
  /// dark, with Cyan's colors on it.
  oled('OLED', Color(0xFF6DD4EC), Color(0xFFA78BFA), Color(0xFF0E7C9B)),

  /// 4chan's own styles, the ones it offers in its Style menu, from its
  /// stylesheets (see ChanStyle): on its page with its posts' boxes, and
  /// names, subjects, greentext and quotes in its colors. Light but for
  /// Tomorrow. Yotsuba is the red, NSFW boards' style, in maroon on cream,
  /// and Yotsuba B the blue, worksafe boards'; Futaba and Burichan are the
  /// same in Times, without the fade at the top or edges to the boxes. Each
  /// accent is the color of 4chan's form labels, or its links.
  yotsuba('Yotsuba', Color(0xFFEEAA88), Color(0xFF117743), Color(0xFF800000)),
  yotsubaB(
    'Yotsuba B',
    Color(0xFF9988EE),
    Color(0xFF117743),
    Color(0xFF34345C),
  ),
  futaba('Futaba', Color(0xFFEEAA88), Color(0xFF117743), Color(0xFF800000)),
  burichan('Burichan', Color(0xFF9988EE), Color(0xFF117743), Color(0xFF34345C)),
  tomorrow('Tomorrow', Color(0xFF81A2BE), Color(0xFFB294BB), Color(0xFF4B6F8F)),
  photon('Photon', Color(0xFFFF6600), Color(0xFF004A99), Color(0xFFB34700)),

  // A holiday's, worn while it lasts (see Holiday) and not offered in
  // Settings. Their pages are tinted by a hue of their own, so the second
  // color shows too: Christmas's red on green, Halloween's orange on purple.
  newYear(
    'New Year',
    Color(0xFFFCD34D),
    Color(0xFFF0ABFC),
    Color(0xFF92400E),
    paletteHue: 228,
    isHoliday: true,
  ),
  valentines(
    "Valentine's Day",
    Color(0xFFF9A8D4),
    Color(0xFFFB7185),
    Color(0xFFBE185D),
    paletteHue: 345,
    isHoliday: true,
  ),
  stPatricks(
    "St. Patrick's Day",
    Color(0xFF86EFAC),
    Color(0xFFFDE047),
    Color(0xFF15803D),
    paletteHue: 125,
    isHoliday: true,
  ),
  easter(
    'Easter',
    Color(0xFFC4B5FD),
    Color(0xFFFDE68A),
    Color(0xFF6D28D9),
    paletteHue: 265,
    isHoliday: true,
  ),
  halloween(
    'Halloween',
    Color(0xFFFF9F43),
    Color(0xFFC084FC),
    Color(0xFFC2410C),
    paletteHue: 275,
    isHoliday: true,
  ),
  christmas(
    'Christmas',
    Color(0xFFFF6B6B),
    Color(0xFF4ADE80),
    Color(0xFFB91C1C),
    paletteHue: 150,
    isHoliday: true,
  );

  const ThemeColor(
    this.title,
    this.accent,
    this.accent2,
    this.ink, {
    this.paletteHue,
    this.isHoliday = false,
  });

  final String title;

  /// What's chosen, active or new.
  final Color accent;

  /// Set beside [accent], to tell two kinds of things apart (like images and
  /// videos) or blend into it.
  final Color accent2;

  /// [accent] dark enough to read as text on a light background.
  final Color ink;

  /// The hue [palette] is tinted with, when it isn't [accent]'s.
  final double? paletteHue;

  /// A holiday's colors, which the app wears by itself, not one to choose.
  final bool isHoliday;

  /// Whether the app is light or dark in this theme, whatever the appearance
  /// is, or null when it goes by the appearance.
  Brightness? get fixedBrightness => switch (this) {
    ThemeColor.oled ||
    ThemeColor.nekosurf ||
    ThemeColor.tomorrow => Brightness.dark,
    ThemeColor(chanStyle: _?) => Brightness.light,
    _ => null,
  };

  /// 4chan's colors, in one of its styles.
  ChanStyle? get chanStyle => switch (this) {
    ThemeColor.yotsuba => ChanStyle.yotsuba,
    ThemeColor.yotsubaB => ChanStyle.yotsubaB,
    ThemeColor.futaba => ChanStyle.futaba,
    ThemeColor.burichan => ChanStyle.burichan,
    ThemeColor.tomorrow => ChanStyle.tomorrow,
    ThemeColor.photon => ChanStyle.photon,
    _ => null,
  };

  /// Whether pages look like NekoSurf's website: a grid glowing at their top,
  /// and titles fading from [accent] into [accent2].
  bool get isNekoSurf => this == ThemeColor.nekosurf;

  /// The pages, cards and text, light or dark: tinted with [accent]'s hue,
  /// except Cyan's, which are the app's colors from before there were themes,
  /// OLED's and NekoSurf's, which are dark either way, and 4chan's, which
  /// are its own either way.
  DashPalette palette(Brightness brightness) => _palettes.putIfAbsent(
    (this, brightness),
    () => switch (this) {
      ThemeColor.cyan => DashPalette.classic(brightness),
      ThemeColor.oled => DashPalette.black(),
      ThemeColor.nekosurf => DashPalette.nekosurf(),
      ThemeColor(chanStyle: final ChanStyle style?) => style.palette,
      _ => DashPalette.tinted(
        paletteHue ?? HSLColor.fromColor(accent).hue,
        brightness,
      ),
    },
  );
}

final Map<(ThemeColor, Brightness), DashPalette> _palettes =
    <(ThemeColor, Brightness), DashPalette>{};

/// What everything in a theme sits on: the page, cards on it, lines between
/// things, and text.
@immutable
class DashPalette {
  const DashPalette({
    required this.page,
    required this.card,
    required this.border,
    required this.muted,
    required this.text,
  });

  /// The app's colors from before there were themes.
  factory DashPalette.classic(Brightness brightness) =>
      brightness == Brightness.dark
      ? DashPalette(
          page: const Color(0xFF0B0D11),
          card: const Color(0xFF141520),
          border: Colors.white.withValues(alpha: 0.07),
          muted: const Color(0xFF8A8FA8),
          text: const Color(0xFFE8EAF0),
        )
      : DashPalette(
          page: const Color(0xFFF4F5F7),
          card: Colors.white,
          border: Colors.black.withValues(alpha: 0.06),
          muted: const Color(0xFF6B7085),
          text: const Color(0xFF14161F),
        );

  /// Pure black pages, with cards just off it so they still stand out.
  factory DashPalette.black() => DashPalette(
    page: const Color(0xFF000000),
    card: const Color(0xFF0E0E10),
    border: Colors.white.withValues(alpha: 0.08),
    muted: const Color(0xFF8C8C93),
    text: const Color(0xFFECECEF),
  );

  /// NekoSurf's website's: its page, cards like its frosted ones lying on
  /// it, with edges catching the accent, and its text.
  factory DashPalette.nekosurf() => DashPalette(
    page: const Color(0xFF08090D),
    card: const Color(0xFF10111A),
    border: const Color(0xFF6DD4EC).withValues(alpha: 0.16),
    muted: const Color(0xFF8A8FA8),
    text: const Color(0xFFE8EAF0),
  );

  /// Colors of [hue]: dark ones deep and tinted, light ones pale. Text is
  /// near black or white, and [muted] still reads on the page and cards.
  factory DashPalette.tinted(double hue, Brightness brightness) {
    Color hsl(double saturation, double lightness, [double alpha = 1]) =>
        HSLColor.fromAHSL(alpha, hue, saturation, lightness).toColor();
    return brightness == Brightness.dark
        ? DashPalette(
            page: hsl(0.32, 0.06),
            card: hsl(0.28, 0.115),
            border: hsl(0.5, 0.85, 0.08),
            muted: hsl(0.16, 0.64),
            text: hsl(0.30, 0.93),
          )
        : DashPalette(
            page: hsl(0.45, 0.95),
            card: hsl(0.70, 0.995),
            border: hsl(0.4, 0.25, 0.08),
            muted: hsl(0.16, 0.38),
            text: hsl(0.35, 0.10),
          );
  }

  final Color page;
  final Color card;
  final Color border;

  /// Text that matters less, like when something was posted.
  final Color muted;
  final Color text;
}

/// One of 4chan's styles, with the colors of its stylesheet: its page, its
/// posts' boxes for cards, the fade at the top of a page, a board's title,
/// and a post's name, subject, greentext and links. 4chan's own, so its
/// greentext is as pale as it is there, and Photon's links as bright.
@immutable
class ChanStyle {
  const ChanStyle({
    required this.palette,
    required this.title,
    required this.name,
    required this.subject,
    required this.greentext,
    required this.link,
    required this.quoteLink,
    this.trip,
    this.fade,
    this.serif = false,
  });

  static const ChanStyle yotsuba = ChanStyle(
    palette: _yotsubaPalette,
    fade: Color(0xFFFED6AF),
    title: Color(0xFF800000),
    name: Color(0xFF117743),
    subject: Color(0xFFCC1105),
    greentext: Color(0xFF789922),
    link: Color(0xFF0000EE),
    quoteLink: Color(0xFF000080),
  );

  static const ChanStyle yotsubaB = ChanStyle(
    palette: _yotsubaBPalette,
    fade: Color(0xFFD1D5EE),
    title: Color(0xFFAF0A0F),
    name: Color(0xFF117743),
    subject: Color(0xFF0F0C5D),
    greentext: Color(0xFF789922),
    link: Color(0xFF34345C),
    quoteLink: Color(0xFFDD0000),
  );

  /// Yotsuba in Times, without its fade, its boxes without edges.
  static const ChanStyle futaba = ChanStyle(
    palette: DashPalette(
      page: Color(0xFFFFFFEE),
      card: Color(0xFFF0E0D6),
      // An edge the color of the box, to keep lines between rows.
      border: Color(0xFFE6CFC4),
      muted: Color(0xFF8F5547),
      text: Color(0xFF800000),
    ),
    title: Color(0xFF800000),
    name: Color(0xFF117743),
    subject: Color(0xFFCC1105),
    greentext: Color(0xFF789922),
    link: Color(0xFF0000EE),
    quoteLink: Color(0xFF000080),
    serif: true,
  );

  /// Yotsuba B in Times, without its fade, its boxes without edges.
  static const ChanStyle burichan = ChanStyle(
    palette: DashPalette(
      page: Color(0xFFEEF2FF),
      card: Color(0xFFD6DAF0),
      border: Color(0xFFC4CAE6),
      muted: Color(0xFF595D7C),
      text: Color(0xFF000000),
    ),
    title: Color(0xFFAF0A0F),
    name: Color(0xFF117743),
    subject: Color(0xFF0F0C5D),
    greentext: Color(0xFF789922),
    link: Color(0xFF34345C),
    quoteLink: Color(0xFFDD0000),
    serif: true,
  );

  /// 4chan's dark style.
  static const ChanStyle tomorrow = ChanStyle(
    palette: DashPalette(
      page: Color(0xFF1D1F21),
      card: Color(0xFF282A2E),
      // 4chan's boxes are edged in their own color: this is the line color
      // of the Tomorrow colors they're from, to keep lines between rows.
      border: Color(0xFF373B41),
      muted: Color(0xFF969896),
      text: Color(0xFFC5C8C6),
    ),
    title: Color(0xFFC5C8C6),
    name: Color(0xFFC5C8C6),
    subject: Color(0xFFB294BB),
    greentext: Color(0xFFB5BD68),
    link: Color(0xFF81A2BE),
    quoteLink: Color(0xFF5F89AC),
  );

  static const ChanStyle photon = ChanStyle(
    palette: DashPalette(
      page: Color(0xFFEEEEEE),
      card: Color(0xFFDDDDDD),
      border: Color(0xFFCCCCCC),
      muted: Color(0xFF5C5C5C),
      text: Color(0xFF333333),
    ),
    title: Color(0xFF004A99),
    name: Color(0xFF004A99),
    trip: Color(0xFFFF3300),
    subject: Color(0xFF111111),
    greentext: Color(0xFF789922),
    link: Color(0xFFFF6600),
    quoteLink: Color(0xFFFF6600),
  );

  /// The page, the posts' boxes, their edges and the text. [DashPalette.muted]
  /// is the app's own: 4chan has none.
  final DashPalette palette;

  /// The top of a page, fading into it, in the styles that have one.
  final Color? fade;

  /// A page's title, as a board's is on 4chan.
  final Color title;

  /// A poster's name, and tripcode unless [trip] says otherwise.
  final Color name;
  final Color? trip;
  final Color subject;
  final Color greentext;

  /// A web address in a post.
  final Color link;

  /// A post's quote of another, like >>123.
  final Color quoteLink;

  /// Whether posts and titles are in Times, as Futaba and Burichan are.
  final bool serif;

  /// The font of posts and titles: Times where there is one (as on iPhone),
  /// and the phone's serif where there isn't; the app's own unless [serif].
  String? get fontFamily => serif ? 'Times New Roman' : null;
  List<String>? get fontFamilyFallback => serif ? const ['serif'] : null;
}

const DashPalette _yotsubaPalette = DashPalette(
  page: Color(0xFFFFFFEE),
  card: Color(0xFFF0E0D6),
  border: Color(0xFFD9BFB7),
  muted: Color(0xFF8F5547),
  text: Color(0xFF800000),
);

const DashPalette _yotsubaBPalette = DashPalette(
  page: Color(0xFFEEF2FF),
  card: Color(0xFFD6DAF0),
  border: Color(0xFFB7C5D9),
  muted: Color(0xFF595D7C),
  text: Color(0xFF000000),
);

/// Hands the chosen [ThemeColor] down to everything below it.
class DashTheme extends InheritedWidget {
  const DashTheme({
    super.key,
    required this.color,
    this.flat = false,
    required super.child,
  });

  final ThemeColor color;

  /// Plain colors, as chosen in Settings: no glow at the top of a page, and
  /// no color fading into another.
  final bool flat;

  static bool flatOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DashTheme>()?.flat ?? false;

  /// Cyan, which goes by the brightness, for what's built without one, like
  /// in tests; the app's own is NekoSurf, which is dark either way.
  static ThemeColor of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DashTheme>()?.color ??
      ThemeColor.cyan;

  @override
  bool updateShouldNotify(DashTheme oldWidget) =>
      color != oldWidget.color || flat != oldWidget.flat;
}

/// The theme's colors where [context] is, light or dark as it is there.
mixin DashColors {
  static const danger = Color(0xFFFF5D6C);
  static const feed = Color(0xFFF472B6);

  static DashPalette palette(BuildContext context) =>
      DashTheme.of(context).palette(CupertinoTheme.brightnessOf(context));

  static Color page(BuildContext context) => palette(context).page;

  static Color card(BuildContext context) => palette(context).card;

  static Color border(BuildContext context) => palette(context).border;

  /// See [DashPalette.muted].
  static Color muted(BuildContext context) => palette(context).muted;

  static Color text(BuildContext context) => palette(context).text;

  /// How round the corners of a card are, in a grid or a list: a board's
  /// threads, the Saved tab's files, Settings' groups. Menus and sheets,
  /// floating above, are rounder; chips and buttons on a card, less.
  static const double cardRadius = 16;

  /// The space between a grid's cards.
  static const double cardGap = 6;

  /// What lifts a card off a light page.
  static List<BoxShadow> cardShadow(bool isDark) => isDark
      ? const <BoxShadow>[]
      : const <BoxShadow>[
          BoxShadow(
            color: Color(0x12000000),
            blurRadius: 12,
            offset: Offset(0, 4),
          ),
        ];
}

const _boardPalette = [
  Color(0xFF6DD4EC),
  Color(0xFFA78BFA),
  Color(0xFF34D399),
  Color(0xFFFBBF24),
  Color(0xFFF472B6),
  Color(0xFF60A5FA),
  Color(0xFFFB923C),
];

Color boardColor(String board) {
  final hash = board.codeUnits.fold<int>(0, (a, b) => a + b);
  return _boardPalette[hash % _boardPalette.length];
}

/// [boardColor] for text, like a board's code: the same in the dark, where
/// the palette's soft colours read, and in the light darkened just enough
/// to read on white too (4.5:1), so a yellow /fa/ doesn't fade into it.
Color boardTextColor(BuildContext context, String board) =>
    readableText(context, boardColor(board));

/// [color] for text: as it is in the dark, and in the light darkened just
/// enough to read on white (4.5:1).
Color readableText(BuildContext context, Color color) =>
    context.isDark ? color : _readableOnWhite(color);

final Map<Color, Color> _onWhite = <Color, Color>{};

Color _readableOnWhite(Color color) => _onWhite.putIfAbsent(color, () {
  const double white = 1;
  double contrast(Color c) => (white + 0.05) / (c.computeLuminance() + 0.05);
  HSLColor hsl = HSLColor.fromColor(color);
  while (contrast(hsl.toColor()) < 4.5 && hsl.lightness > 0.02) {
    hsl = hsl.withLightness(hsl.lightness - 0.02);
  }
  return hsl.toColor();
});
