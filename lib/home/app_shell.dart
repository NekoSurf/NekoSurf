import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter_chan/bookmarks/bookmarks_model.dart';
import 'package:flutter_chan/home/bookmarks.dart';
import 'package:flutter_chan/home/dashboard.dart';
import 'package:flutter_chan/home/update_prompt.dart';
import 'package:flutter_chan/saved/saved_tab.dart';
import 'package:flutter_chan/settings/settings.dart';
import 'package:flutter_chan/settings/settings_model.dart';
import 'package:flutter_chan/settings/sync_settings.dart';
import 'package:flutter_chan/sync/cloud_sync.dart';
import 'package:flutter_chan/ui/dash_dialogs.dart';
import 'package:flutter_chan/ui/dash_header.dart';
import 'package:flutter_chan/ui/dash_scaffold.dart';
import 'package:flutter_chan/ui/keys.dart';
import 'package:flutter_chan/ui/master_detail.dart';
import 'package:flutter_chan/ui/status_bar_tap.dart';
import 'package:flutter_chan/ui/window_size.dart';
import 'package:provider/provider.dart';

class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

/// The app's tabs, in the tab bar's order.
enum _Tab { boards, saved, bookmarks, settings }

class _AppShellState extends State<AppShell>
    with SingleTickerProviderStateMixin {
  static const Map<_Tab, Widget> _pages = <_Tab, Widget>{
    _Tab.boards: Dashboard(),
    _Tab.saved: SavedTab(),
    _Tab.bookmarks: Bookmarks(),
    _Tab.settings: DashScaffold(
      title: 'Settings',
      reserveTabBarSpace: true,
      readable: true,
      slivers: [Settings()],
    ),
  };

  _Tab _currentTab = _Tab.boards;

  /// Tabs are built on first visit and then kept alive, so switching back
  /// keeps their scroll position and doesn't reload their data. Bookmarks
  /// is built at once, so its tab can show how many threads have new
  /// replies.
  final Set<_Tab> _builtTabs = <_Tab>{_Tab.boards, _Tab.bookmarks};

  /// Each tab's own, so tapping the tab shown takes just it to the top.
  final Map<_Tab, ScrollController> _scrolls = <_Tab, ScrollController>{
    for (final _Tab tab in _Tab.values) tab: ScrollController(),
  };

  /// The tabs' pages, moved whole between the layouts with the tab bar
  /// along the bottom and down the side, so they keep their state when the
  /// window is resized or turned.
  final GlobalKey _pagesKey = GlobalKey();

  final CloudSync _sync = CloudSync.instance;
  bool _showingAlert = false;

  /// The tabs whose page has asked the sidebar to fold away, for a thread
  /// beside its list (see [SideBarFold]). It's away while one of them is
  /// shown, and back for the others, so they can be gone to.
  final Set<_Tab> _sideBarAwayFor = <_Tab>{};

  late final AnimationController _sideBarFolding = AnimationController(
    vsync: this,
    duration: MasterDetail.duration,
  );

  /// How far the sidebar's folded away, as the thread beside the list
  /// comes in and goes.
  late final CurvedAnimation _sideBarFolded = CurvedAnimation(
    parent: _sideBarFolding,
    curve: MasterDetail.curve,
    reverseCurve: MasterDetail.curve.flipped,
  );

  /// Each tab's way to ask, the same each build.
  late final Map<_Tab, FoldSideBar> _foldSideBarFor = {
    for (final _Tab tab in _Tab.values)
      tab: (bool away, {bool animate = true}) {
        if (!mounted ||
            (away ? !_sideBarAwayFor.add(tab) : !_sideBarAwayFor.remove(tab))) {
          return;
        }
        _foldSideBar(animate: animate);
      },
  };

  /// Folds the sidebar away for the tab shown, if it asked, or brings it
  /// back; at once, without [animate], as when the phone turns.
  void _foldSideBar({bool animate = true}) {
    final bool away = _sideBarAwayFor.contains(_currentTab);
    if (!animate) {
      _sideBarFolding.value = away ? 1 : 0;
    } else if (away) {
      _sideBarFolding.forward();
    } else {
      _sideBarFolding.reverse();
    }
  }

  @override
  void initState() {
    super.initState();
    _sync.addListener(_syncChanged);
    // Needs a Navigator for its dialog, which this is below once it's built.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        offerAppUpdate(context);
        unawaited(offerCloudSyncOnLaunch(context));
        _syncChanged();
      }
    });
  }

  @override
  void dispose() {
    for (final ScrollController scroll in _scrolls.values) {
      scroll.dispose();
    }
    _sideBarFolded.dispose();
    _sideBarFolding.dispose();
    _sync.removeListener(_syncChanged);
    super.dispose();
  }

  /// Shows what iCloud sync has to say, once, and the dot on Settings.
  void _syncChanged() {
    if (!mounted) {
      return;
    }
    setState(() {});
    if (_currentTab == _Tab.settings) {
      _sync.markNoticeSeen();
    }
    if (_showingAlert) {
      return;
    }
    final ({String title, String message})? alert = _sync.takeAlert();
    if (alert == null) {
      return;
    }
    _showingAlert = true;
    unawaited(
      showDashDialog<void>(
        context: context,
        builder: (dialogContext) => DashDialog(
          title: Text(alert.title),
          content: Text(alert.message),
          actions: [
            DashDialogAction(
              isDefaultAction: true,
              child: const Text('OK'),
              onPressed: () => Navigator.of(dialogContext).pop(),
            ),
          ],
        ),
      ).whenComplete(() {
        _showingAlert = false;
        _syncChanged();
      }),
    );
  }

  void _selectTab(_Tab tab) {
    if (tab == _currentTab) {
      scrollToTop(_scrolls[tab]);
      return;
    }
    setState(() {
      _currentTab = tab;
      _builtTabs.add(tab);
    });
    _foldSideBar();
    if (tab == _Tab.settings) {
      _sync.markNoticeSeen();
    }
  }

  @override
  Widget build(BuildContext context) {
    final ValueNotifier<int> withNewReplies = Provider.of<BookmarksProvider>(
      context,
      listen: false,
    ).withNewReplies;
    // Without its tab, Saved opens from History.
    final List<_Tab> shown = [
      for (final _Tab tab in _Tab.values)
        if (tab != _Tab.saved ||
            context.select<SettingsProvider, bool>(
              (settings) => settings.showSavedTab.value,
            ))
          tab,
    ];
    final _Tab current = shown.contains(_currentTab)
        ? _currentTab
        : _Tab.boards;
    final bool atSide = dashTabsAtSide(context);
    final double sideBarWidth =
        kDashSideBarWidth + MediaQuery.paddingOf(context).left;
    final EdgeInsets bleed = SideBleed.of(context);

    final Widget pages = ShowBoardsTab(
      show: () => _selectTab(_Tab.boards),
      child: IndexedStack(
        key: _pagesKey,
        // Pages' tinted tops and headers reach the window's edges (see
        // SideBleed).
        clipBehavior: Clip.none,
        // Every tab keeps its place, shown in the tab bar or not: the stack
        // goes by position, so the others keep their state when Saved goes.
        index: current.index,
        children: [
          for (final _Tab tab in _Tab.values)
            TickerMode(
              enabled: tab == current,
              child: _builtTabs.contains(tab) && shown.contains(tab)
                  // A page's list scrolls with the controller it's given.
                  ? SideBarFold(
                      width: atSide ? sideBarWidth : 0,
                      folded: _sideBarFolded,
                      fold: _foldSideBarFor[tab],
                      child: PrimaryScrollController(
                        controller: _scrolls[tab]!,
                        child: _pages[tab]!,
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
        ],
      ),
    );

    // With a keyboard, ⌘1 to ⌘4 go to the tabs, in their order.
    const List<LogicalKeyboardKey> digits = [
      LogicalKeyboardKey.digit1,
      LogicalKeyboardKey.digit2,
      LogicalKeyboardKey.digit3,
      LogicalKeyboardKey.digit4,
    ];
    return PageKeys(
      bindings: keyBindings({
        for (int i = 0; i < shown.length && i < digits.length; i++)
          withCommand(digits[i]): () => _selectTab(shown[i]),
      }),
      child: ValueListenableBuilder<int>(
        valueListenable: withNewReplies,
        builder: (context, newReplies, _) {
          final List<DashTab> tabs = [
            for (final _Tab tab in shown)
              switch (tab) {
                _Tab.boards => const DashTab(
                  CupertinoIcons.square_grid_2x2_fill,
                  'Boards',
                ),
                _Tab.saved => const DashTab(CupertinoIcons.paperclip, 'Saved'),
                _Tab.bookmarks => DashTab(
                  CupertinoIcons.bookmark_fill,
                  'Bookmarks',
                  count: newReplies,
                ),
                _Tab.settings => DashTab(
                  CupertinoIcons.settings,
                  'Settings',
                  badge: _sync.needsAttention,
                ),
              },
          ];
          final int selected = shown.indexOf(current);
          void onSelected(int index) => _selectTab(shown[index]);

          if (atSide) {
            final MediaQueryData media = MediaQuery.of(context);
            // Its background reaches the window's edge, across the strip
            // beside it.
            final Widget sideBar = MediaQuery(
              data: media.copyWith(
                padding: media.padding.copyWith(
                  left: media.padding.left + bleed.left,
                ),
              ),
              child: DashSideBar(
                tabs: tabs,
                selectedIndex: selected,
                onSelected: onSelected,
              ),
            );
            return AnimatedBuilder(
              animation: _sideBarFolded,
              // The sidebar has the window's left edge.
              child: MediaQuery.removePadding(
                context: context,
                removeLeft: true,
                child: PaneSize(
                  child: DashTabBarScope(
                    atBottom: false,
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        pages,
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: MediaQuery.paddingOf(context).bottom + 24,
                          child: const Center(child: CloudSyncProgress()),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              // Folding away, it slides out to the left, past the window's
              // edge, and the page widens into its place. The page reaches
              // under it to the edge, and shows there as it goes.
              builder: (BuildContext context, Widget? content) {
                final double folded = _sideBarFolded.value;
                final double shown = sideBarWidth * (1 - folded);
                final double sideBarRight = shown - bleed.left * folded;
                return Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Positioned(
                      left: shown,
                      top: 0,
                      right: 0,
                      bottom: 0,
                      child: content!,
                    ),
                    if (folded < 1)
                      Positioned(
                        left: sideBarRight - sideBarWidth - bleed.left,
                        top: 0,
                        bottom: 0,
                        width: sideBarWidth + bleed.left,
                        child: sideBar,
                      ),
                  ],
                );
              },
            );
          }
          return Stack(
            clipBehavior: Clip.none,
            children: [
              pages,
              Positioned(
                left: 0,
                right: 0,
                bottom: MediaQuery.paddingOf(context).bottom + 96,
                child: const Center(child: CloudSyncProgress()),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: DashTabBar(
                  selectedIndex: selected,
                  onSelected: onSelected,
                  tabs: tabs,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Lets a tab's page send the reader to the Boards tab, like an empty
/// Bookmarks tab's "Browse boards".
class ShowBoardsTab extends InheritedWidget {
  const ShowBoardsTab({super.key, required this.show, required super.child});

  final VoidCallback show;

  /// Null outside the tabs.
  static VoidCallback? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<ShowBoardsTab>()?.show;

  @override
  bool updateShouldNotify(ShowBoardsTab oldWidget) => false;
}
