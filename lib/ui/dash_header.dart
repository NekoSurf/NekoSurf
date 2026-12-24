import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_chan/ui/colors.dart';
import 'package:flutter_chan/ui/frosted.dart';
import 'package:flutter_chan/ui/hover.dart';
import 'package:flutter_chan/ui/window_size.dart';

const double kDashHeaderHeight = 62;
const double kDashTabBarHeight = 64;

class DashIconButton extends StatefulWidget {
  const DashIconButton({
    super.key,
    required this.label,
    required this.icon,
    required this.onPressed,
  });

  /// What it does, for VoiceOver.
  final String label;
  final Widget icon;
  final VoidCallback? onPressed;

  @override
  State<DashIconButton> createState() => _DashIconButtonState();
}

class _DashIconButtonState extends State<DashIconButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final bool isDark = context.isDark;

    return Semantics(
      label: widget.label,
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapCancel: () => setState(() => _pressed = false),
        onTapUp: (_) => setState(() => _pressed = false),
        onTap: widget.onPressed,
        child: AnimatedScale(
          scale: _pressed ? 0.9 : 1,
          duration: const Duration(milliseconds: 100),
          child: Padding(
            padding: const EdgeInsets.only(left: 8),
            child: SizedBox.square(
              dimension: 40,
              child: HoverHighlight(
                child: Frosted(
                  radius: 14,
                  blur: 0,
                  color: Colors.white.withValues(alpha: isDark ? 0.08 : 0.55),
                  borderColor: isDark
                      ? Colors.white.withValues(alpha: 0.12)
                      : Colors.black.withValues(alpha: 0.08),
                  child: Center(
                    child: IconTheme(
                      data: IconThemeData(
                        color: DashColors.text(context),
                        size: 19,
                      ),
                      child: widget.icon,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class DashHeader extends StatelessWidget {
  const DashHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.showBack = false,
    this.actions = const [],
    this.elevated = false,
    this.bleed = EdgeInsets.zero,
  });

  final String title;
  final String? subtitle;
  final Widget? leading;
  final bool showBack;
  final List<Widget> actions;
  final bool elevated;

  /// How far it reaches past the page's sides, placed that far out (see
  /// [SideBleed]): its background goes there, its title and buttons don't.
  final EdgeInsets bleed;

  @override
  Widget build(BuildContext context) {
    final double top = MediaQuery.paddingOf(context).top;

    // Like the tab bar, its text is sized to fit: it doesn't grow.
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1,
      // See-through at the top of the page, so a tinted top (see
      // DashScaffold.wash) runs on under it; once scrolled, the page's
      // colour with a line under it. Not blurred: see Frosted.
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: EdgeInsets.fromLTRB(
          16 + bleed.left,
          top + 8,
          12 + bleed.right,
          10,
        ),
        decoration: BoxDecoration(
          color: DashColors.page(context).withValues(alpha: elevated ? 1 : 0),
          border: Border(
            bottom: BorderSide(
              color: elevated
                  ? context.accent.withValues(alpha: 0.18)
                  : Colors.transparent,
            ),
          ),
        ),
        child: SizedBox(
          height: kDashHeaderHeight - 18,
          child: Row(
            children: [
              if (showBack)
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  // Leaves this page, even when back from elsewhere
                  // would go back in something on it first: a board's
                  // back goes to the boards with a thread open beside
                  // it (see MasterDetail).
                  onTap: () => Navigator.of(context).pop(),
                  child: Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: SizedBox.square(
                      dimension: 40,
                      child: Frosted(
                        radius: 14,
                        blur: 0,
                        color: context.accent.withValues(alpha: 0.14),
                        child: Center(
                          child: Icon(
                            semanticLabel: 'Back',
                            CupertinoIcons.chevron_left,
                            size: 18,
                            color: context.accent,
                          ),
                        ),
                      ),
                    ),
                  ),
                )
              else if (leading != null)
                Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: leading,
                ),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _DashTitle(
                      gradient:
                          context.themeColor.isNekoSurf && !context.isFlat,
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 21,
                          height: 1.1,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.6,
                          // In 4chan's styles, as a board's title is there.
                          color:
                              context.themeColor.chanStyle?.title ??
                              DashColors.text(context),
                          fontFamily: context.themeColor.chanStyle?.fontFamily,
                          fontFamilyFallback:
                              context.themeColor.chanStyle?.fontFamilyFallback,
                        ),
                      ),
                    ),
                    if (subtitle != null)
                      Text(
                        subtitle!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: DashColors.muted(context),
                        ),
                      ),
                  ],
                ),
              ),
              ...actions,
            ],
          ),
        ),
      ),
    );
  }
}

/// A page's title, in NekoSurf's theme fading from its one color into the
/// other, as the headings of its website do.
class _DashTitle extends StatelessWidget {
  const _DashTitle({required this.gradient, required this.child});

  final bool gradient;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!gradient) {
      return child;
    }
    final Color accent = context.accent;
    final Color accent2 = context.accent2;
    // Across the title, however long it is.
    return ShaderMask(
      blendMode: BlendMode.srcIn,
      shaderCallback: (bounds) => LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [accent, accent2],
      ).createShader(bounds),
      child: child,
    );
  }
}

class DashTab {
  const DashTab(this.icon, this.label, {this.badge = false, this.count = 0});

  final IconData icon;
  final String label;

  /// A dot on it: something there needs a look.
  final bool badge;

  /// A number on it, when above zero: how many things there are new.
  final int count;
}

/// The width of each tab, so the bar is as wide as its tabs, not the page.
const double _tabWidth = 76;

class DashTabBar extends StatelessWidget {
  const DashTabBar({
    super.key,
    required this.tabs,
    required this.selectedIndex,
    required this.onSelected,
  });

  final List<DashTab> tabs;
  final int selectedIndex;

  /// Called with the tab tapped, also when it's the one already shown.
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final double bottom = MediaQuery.paddingOf(context).bottom;

    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1,
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, bottom > 0 ? bottom : 12),
        child: Center(
          child: SizedBox(
            width: tabs.length * _tabWidth + 12,
            height: kDashTabBarHeight,
            child: Frosted(
              radius: 28,
              blur: 0,
              shadow: true,
              padding: const EdgeInsets.all(6),
              color: DashColors.card(context).withValues(alpha: 0.96),
              borderColor: DashColors.border(context),
              child: Row(
                children: [
                  for (int i = 0; i < tabs.length; i++)
                    Expanded(
                      child: _TabButton(
                        tab: tabs[i],
                        selected: i == selectedIndex,
                        onTap: () {
                          HapticFeedback.selectionClick();
                          onSelected(i);
                        },
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Whether the app's tabs are down the side, not along the bottom: in a
/// window wide enough to spare a column for them, as on an iPad on its
/// side, or a big one upright.
bool dashTabsAtSide(BuildContext context) =>
    WindowSize.of(context).isAtLeast(WindowSize.expanded);

/// Says to the pages below whether the tab bar is along the bottom, over
/// them, so they leave room for it; down the side, it isn't over them.
class DashTabBarScope extends InheritedWidget {
  const DashTabBarScope({
    super.key,
    required this.atBottom,
    required super.child,
  });

  final bool atBottom;

  /// Along the bottom, unless a scope says otherwise.
  static bool atBottomOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DashTabBarScope>()?.atBottom ??
      true;

  @override
  bool updateShouldNotify(DashTabBarScope oldWidget) =>
      atBottom != oldWidget.atBottom;
}

/// Tells the headers below to show their bottom line before their page is
/// scrolled: beside a pane whose header has one, so the two read as one
/// bar.
class DashHeaderLine extends InheritedWidget {
  const DashHeaderLine({super.key, required this.always, required super.child});

  final bool always;

  static bool alwaysOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DashHeaderLine>()?.always ??
      false;

  @override
  bool updateShouldNotify(DashHeaderLine oldWidget) =>
      always != oldWidget.always;
}

/// How wide the tabs down the side are, with their margins.
const double kDashSideBarWidth = _tabWidth + 12 + 2 * 12;

/// The tab bar, upright down the side of a wide window: the same tabs, in
/// the same card, from the top.
class DashSideBar extends StatelessWidget {
  const DashSideBar({
    super.key,
    required this.tabs,
    required this.selectedIndex,
    required this.onSelected,
  });

  final List<DashTab> tabs;
  final int selectedIndex;

  /// Called with the tab tapped, also when it's the one already shown.
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final EdgeInsets safe = MediaQuery.paddingOf(context);

    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1,
      child: Container(
        width: kDashSideBarWidth + safe.left,
        padding: EdgeInsets.fromLTRB(12 + safe.left, safe.top + 8, 12, 12),
        alignment: Alignment.topCenter,
        decoration: BoxDecoration(
          color: DashColors.page(context),
          // A hairline, a pixel wide, like the one under the header.
          border: Border(
            right: BorderSide(
              color: context.accent.withValues(alpha: 0.18),
              width: 0,
            ),
          ),
        ),
        child: Frosted(
          radius: 28,
          blur: 0,
          padding: const EdgeInsets.all(6),
          color: DashColors.card(context).withValues(alpha: 0.82),
          borderColor: DashColors.border(context),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (int i = 0; i < tabs.length; i++)
                SizedBox(
                  width: _tabWidth,
                  height: kDashTabBarHeight - 4,
                  child: _TabButton(
                    tab: tabs[i],
                    selected: i == selectedIndex,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      onSelected(i);
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One tab, whose icon gives under a finger and springs back.
class _TabButton extends StatefulWidget {
  const _TabButton({
    required this.tab,
    required this.selected,
    required this.onTap,
  });

  final DashTab tab;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_TabButton> createState() => _TabButtonState();
}

class _TabButtonState extends State<_TabButton> {
  bool _pressed = false;

  void _press(bool pressed) {
    if (pressed != _pressed) {
      setState(() => _pressed = pressed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final DashTab tab = widget.tab;
    final bool selected = widget.selected;

    return Semantics(
      button: true,
      selected: selected,
      label: tab.count > 0 ? '${tab.label}, ${tab.count} unread' : tab.label,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => _press(true),
        onTapUp: (_) => _press(false),
        onTapCancel: () => _press(false),
        onTap: widget.onTap,
        child: HoverHighlight(
          radius: 22,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(22),
              gradient: selected
                  ? LinearGradient(
                      colors: context.blend([
                        context.accent.withValues(alpha: 0.24),
                        context.accent2.withValues(alpha: 0.2),
                      ]),
                    )
                  : null,
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                AnimatedScale(
                  scale: _pressed ? 0.82 : 1,
                  duration: Duration(milliseconds: _pressed ? 90 : 260),
                  curve: _pressed ? Curves.easeOut : Curves.easeOutBack,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Icon(
                        tab.icon,
                        size: 21,
                        color: selected
                            ? context.accent
                            : DashColors.muted(context),
                      ),
                      if (tab.count > 0)
                        Positioned(
                          top: -5,
                          left: 14,
                          child: Container(
                            constraints: const BoxConstraints(minWidth: 17),
                            padding: const EdgeInsets.symmetric(horizontal: 5),
                            decoration: BoxDecoration(
                              color: context.accent,
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: DashColors.card(context),
                                width: 1.5,
                              ),
                            ),
                            child: Text(
                              tab.count > 99 ? '99+' : '${tab.count}',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 10.5,
                                height: 1.35,
                                fontWeight: FontWeight.w800,
                                color: Colors.black,
                              ),
                            ),
                          ),
                        )
                      else if (tab.badge)
                        Positioned(
                          top: -1,
                          right: -3,
                          child: Container(
                            width: 8,
                            height: 8,
                            decoration: const BoxDecoration(
                              color: CupertinoColors.systemRed,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  tab.label,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: selected
                        ? DashColors.text(context)
                        : DashColors.muted(context),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
