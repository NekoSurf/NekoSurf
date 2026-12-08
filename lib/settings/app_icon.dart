import 'dart:math';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_chan/settings/settings_widgets.dart';
import 'package:flutter_chan/ui/colors.dart';
import 'package:flutter_chan/ui/toast.dart';

/// The icons the app can wear on the home screen. Each is drawn by
/// tool/app_icons/generate.js; on iPhone it's an Icon Composer file in
/// ios/Runner (AppIcon.icon for the first, `AppIcon-<id>.icon` for the rest),
/// on Android an activity-alias, `Icon<id>`, in AndroidManifest.xml.
enum AppIcon {
  midnight('Midnight', 'Midnight'),
  sky('Sky', 'Sky'),
  lagoon('Lagoon', 'Lagoon'),
  ocean('Ocean', 'Ocean'),
  daylight('Daylight', 'Daylight'),
  sunset('Sunset', 'Sunset'),
  sakura('Sakura', 'Sakura'),
  tangerine('Tangerine', 'Tangerine'),
  greentext('Greentext', 'Greentext'),
  yotsuba('Yotsuba', 'Yotsuba'),
  yotsubaB('YotsubaB', 'Yotsuba B'),
  graphite('Graphite', 'Graphite'),
  glass('Glass', 'Glass'),
  deep('Deep', 'Deep'),
  frost('Frost', 'Frost'),
  neon('Neon', 'Neon'),
  minimal('Minimal', 'Minimal'),
  ink('Ink', 'Ink'),
  nya('Nya', ':3'),
  nyaNeon('NyaNeon', ':3 Neon'),
  sleepy('Sleepy', 'Sleepy'),
  peek('Peek', 'Peek'),
  peekNight('PeekNight', 'Peek Night'),
  surf('Surf', 'Surf'),
  og('OG', 'OG');

  const AppIcon(this.id, this.title);

  /// How the platforms know it.
  final String id;
  final String title;

  /// The icon the app comes with.
  static const AppIcon standard = midnight;

  /// Its picture, as the picker shows it.
  String get picture => 'assets/app_icons/${id.toLowerCase()}.png';

  static AppIcon byId(String? id) =>
      values.firstWhere((icon) => icon.id == id, orElse: () => standard);

  static const MethodChannel _channel = MethodChannel('nekosurf/app_icon');

  /// The icon on the home screen, for the logo in the app ([AppLogo]): null
  /// till it's known, or where it can't be changed.
  static final ValueNotifier<AppIcon?> worn = ValueNotifier<AppIcon?>(null);
  static bool _askedWorn = false;

  /// Fills in [worn], once.
  static void _askWorn() {
    if (_askedWorn) {
      return;
    }
    _askedWorn = true;
    current().then((icon) => worn.value = icon, onError: (Object _) {});
  }

  /// The icon on the home screen now; null where it can't be changed.
  static Future<AppIcon?> current() async {
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.iOS &&
            defaultTargetPlatform != TargetPlatform.android)) {
      return null;
    }
    try {
      final String? id = await _channel.invokeMethod<String>('get');
      return id == null ? null : byId(id);
    } on MissingPluginException {
      return null;
    }
  }

  /// Puts this icon on the home screen. On iPhone, iOS says so in an alert;
  /// on Android, it changes once the app is left.
  Future<void> wear() async {
    await _channel.invokeMethod<void>('set', <String, String>{'id': id});
    worn.value = this;
  }
}

/// NekoSurf's logo in the app, as on the home screen: the icon chosen in
/// Settings, or the original where it can't be changed.
class AppLogo extends StatefulWidget {
  const AppLogo({super.key, required this.size, required this.radius});

  final double size;

  /// The corners' radius, for the original (the others' pictures have
  /// their own).
  final double radius;

  @override
  State<AppLogo> createState() => _AppLogoState();
}

class _AppLogoState extends State<AppLogo> {
  @override
  void initState() {
    super.initState();
    AppIcon._askWorn();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<AppIcon?>(
    valueListenable: AppIcon.worn,
    builder: (context, icon, _) => icon == null
        ? ClipRRect(
            borderRadius: BorderRadius.circular(widget.radius),
            child: Image.asset(
              'assets/icons/icon-round.png',
              width: widget.size,
              height: widget.size,
            ),
          )
        : Image.asset(
            icon.picture,
            width: widget.size,
            height: widget.size,
            filterQuality: FilterQuality.medium,
            gaplessPlayback: true,
          ),
  );
}

/// Settings' choice of app icon, shown only where it can be changed.
class AppIconSettings extends StatefulWidget {
  const AppIconSettings({super.key});

  @override
  State<AppIconSettings> createState() => _AppIconSettingsState();
}

class _AppIconSettingsState extends State<AppIconSettings> {
  AppIcon? _icon;

  /// The least room between icons.
  static const double _minGap = 10;

  @override
  void initState() {
    super.initState();
    AppIcon.current().then((icon) {
      if (mounted) {
        setState(() => _icon = icon);
      }
    });
  }

  Future<void> _choose(AppIcon icon) async {
    final AppIcon? before = _icon;
    if (icon == before) {
      return;
    }
    setState(() => _icon = icon);
    try {
      await icon.wear();
    } on PlatformException {
      if (mounted) {
        setState(() => _icon = before);
        showToast(context, "Couldn't change the app icon");
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppIcon? chosen = _icon;
    if (chosen == null) {
      return const SizedBox.shrink();
    }
    return SettingsGroup(
      title: 'App icon',
      footer: defaultTargetPlatform == TargetPlatform.android
          ? 'The new icon shows once you leave the app. Some home screens '
                'take it off the home screen then, to add again from the '
                'app drawer.'
          : null,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SettingsRow(
              icon: CupertinoIcons.app_fill,
              color: const Color(0xFF38BDF8),
              title: 'App icon',
              value: chosen.title,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 2, 14, 14),
              // As many to a row as fit, spread across it, so the rows line up.
              child: LayoutBuilder(
                builder: (context, constraints) {
                  const double size = AppIconTile.width;
                  final int perRow = max(
                    1,
                    (constraints.maxWidth + _minGap) ~/ (size + _minGap),
                  );
                  return Wrap(
                    spacing: perRow > 1
                        ? (constraints.maxWidth - perRow * size) / (perRow - 1)
                        : 0,
                    runSpacing: 12,
                    children: [
                      for (final AppIcon icon in AppIcon.values)
                        AppIconTile(
                          icon: icon,
                          selected: icon == chosen,
                          onTap: () => _choose(icon),
                        ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// An icon to choose: its picture, ringed when it's the one worn, and its name.
class AppIconTile extends StatelessWidget {
  const AppIconTile({
    super.key,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final AppIcon icon;
  final bool selected;
  final VoidCallback onTap;

  static const double width = 64;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: '${icon.title} app icon',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: width,
          child: Column(
            children: [
              Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(17),
                  border: Border.all(
                    color: selected ? context.accent : const Color(0x00000000),
                    width: 2,
                  ),
                ),
                child: Image.asset(
                  icon.picture,
                  width: 54,
                  height: 54,
                  filterQuality: FilterQuality.medium,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                icon.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  color: selected ? context.accent : DashColors.muted(context),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
