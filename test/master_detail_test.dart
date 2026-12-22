import 'package:flutter/cupertino.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_chan/chan/post.dart';
import 'package:flutter_chan/ui/dash_header.dart';
import 'package:flutter_chan/ui/dash_scaffold.dart';
import 'package:flutter_chan/ui/master_detail.dart';
import 'package:flutter_chan/ui/open.dart';
import 'package:flutter_chan/ui/window_size.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _pageFor(Destination destination) => switch (destination) {
  ThreadDestination(:final post) => _ThreadPage(no: post.no),
  BoardDestination(:final board) => Text('Board $board'),
  OfflineGalleryDestination() => const Text('Offline gallery'),
};

/// A thread, and how far it's been read, as its page keeps it.
class _ThreadPage extends StatefulWidget {
  const _ThreadPage({required this.no});

  final int no;

  @override
  State<_ThreadPage> createState() => _ThreadPageState();
}

class _ThreadPageState extends State<_ThreadPage> {
  int _read = 0;

  @override
  Widget build(BuildContext context) {
    return CupertinoPageScaffold(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text('Thread ${widget.no}'),
          CupertinoButton(
            onPressed: () => setState(() => _read++),
            child: Text('Read $_read'),
          ),
          CupertinoButton(
            onPressed: () => Navigator.of(context).push(
              CupertinoPageRoute<void>(
                builder: (_) => const CupertinoPageScaffold(
                  child: Center(child: Text('Replies')),
                ),
              ),
            ),
            child: const Text('Open replies'),
          ),
        ],
      ),
    );
  }
}

/// A list of two threads, with the app's way of opening them; with
/// [besideSideBar], beside a sidebar as the app's tabs have it.
Widget _app({bool besideSideBar = false, bool besideList = true}) {
  return DestinationPages(
    pageFor: _pageFor,
    besideList: besideList,
    child: CupertinoApp(
      onGenerateRoute: (RouteSettings settings) {
        final Object? destination = settings.arguments;
        if (destination is Destination) {
          return CupertinoPageRoute<void>(
            builder: (_) => _pageFor(destination),
          );
        }
        return CupertinoPageRoute<void>(
          builder: (_) =>
              besideSideBar ? _BesideSideBar(child: _list()) : _list(),
        );
      },
    ),
  );
}

/// How wide the tabs down the side are, in these tests.
const double _sideBarWidth = 112;

/// [child] beside a sidebar of tabs that folds away while it asks, as the
/// app's does.
class _BesideSideBar extends StatefulWidget {
  const _BesideSideBar({required this.child});

  final Widget child;

  @override
  State<_BesideSideBar> createState() => _BesideSideBarState();
}

class _BesideSideBarState extends State<_BesideSideBar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _folded = AnimationController(
    vsync: this,
    duration: MasterDetail.duration,
  );

  @override
  void dispose() {
    _folded.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _folded,
      child: SideBarFold(
        width: _sideBarWidth,
        folded: _folded,
        fold: (bool away, {bool animate = true}) {
          if (!animate) {
            _folded.value = away ? 1 : 0;
          } else if (away) {
            _folded.forward();
          } else {
            _folded.reverse();
          }
        },
        child: widget.child,
      ),
      builder: (BuildContext context, Widget? child) {
        final double shown = _sideBarWidth * (1 - _folded.value);
        return Stack(
          children: [
            Positioned(left: shown, top: 0, right: 0, bottom: 0, child: child!),
            if (shown > 0)
              Positioned(
                left: shown - _sideBarWidth,
                top: 0,
                bottom: 0,
                width: _sideBarWidth,
                child: const Text('Tabs'),
              ),
          ],
        );
      },
    );
  }
}

/// Too narrow for a thread beside the list: an iPhone mini on its side,
/// 812 points across less the 100 kept clear of the camera and the corners.
const Size _narrow = Size(712, 355);

/// An iPhone 852 points across on its side, less the 118 kept clear: just
/// room for the list and a thread, without the tabs beside them.
const Size _onItsSide = Size(734, 372);

/// The page [text] is on.
Finder _pageOf(String text) => find.ancestor(
  of: find.text(text),
  matching: find.byType(CupertinoPageScaffold),
);

/// The list of two threads.
Widget _list() {
  return MasterDetail(
    master: CupertinoPageScaffold(
      child: Builder(
        builder: (context) => Column(
          children: [
            for (final int no in [1, 2])
              CupertinoButton(
                onPressed: () => openThread(context, Post(board: 'g', no: no)),
                child: Text('Open $no'),
              ),
          ],
        ),
      ),
    ),
  );
}

void main() {
  void windowOf(WidgetTester tester, Size size) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  testWidgets('in a narrow window, a thread opens over the list', (
    tester,
  ) async {
    windowOf(tester, _narrow);
    await tester.pumpWidget(_app());

    await tester.tap(find.text('Open 1'));
    await tester.pumpAndSettle();

    expect(find.text('Thread 1'), findsOneWidget);
    expect(find.text('Open 1'), findsNothing);
  });

  testWidgets('in a wide window, a thread opens beside the list, in place '
      'of the one there', (tester) async {
    windowOf(tester, const Size(1376, 1032));
    await tester.pumpWidget(_app());
    // Until a thread is chosen, the list has the page.
    expect(tester.getSize(find.byType(CupertinoPageScaffold)).width, 1376);

    await tester.tap(find.text('Open 1'));
    await tester.pumpAndSettle();
    expect(find.text('Thread 1'), findsOneWidget);
    expect(find.text('Open 1'), findsOneWidget);

    await tester.tap(find.text('Open 2'));
    await tester.pumpAndSettle();
    expect(find.text('Thread 2'), findsOneWidget);
    expect(find.text('Thread 1'), findsNothing);
    expect(
      tester.getTopLeft(find.text('Thread 2')).dx,
      greaterThan(MasterDetail.masterWidth),
    );
  });

  testWidgets('turned off, a thread opens over the list even in a wide '
      'window, and one already beside it stays till closed', (tester) async {
    windowOf(tester, const Size(1376, 1032));
    await tester.pumpWidget(_app());
    await tester.tap(find.text('Open 1'));
    await tester.pumpAndSettle();

    await tester.pumpWidget(_app(besideList: false));
    await tester.pumpAndSettle();
    expect(find.text('Thread 1'), findsOneWidget);
    expect(find.text('Open 1'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Thread 1'), findsNothing);

    await tester.tap(find.text('Open 2'));
    await tester.pumpAndSettle();
    expect(find.text('Open 2'), findsNothing);
    expect(tester.getSize(_pageOf('Thread 2')).width, 1376);
  });

  testWidgets('on an iPhone Duo open, a thread opens beside the list in '
      'its narrower column', (tester) async {
    // What a tab gets there: the screen's 951 points across, less the 84
    // kept clear of the camera and the tabs' sidebar.
    windowOf(tester, const Size(755, 669));
    await tester.pumpWidget(_app());

    await tester.tap(find.text('Open 1'));
    await tester.pumpAndSettle();
    expect(find.text('Thread 1'), findsOneWidget);
    expect(find.text('Open 1'), findsOneWidget);
    final Finder thread = find.ancestor(
      of: find.text('Thread 1'),
      matching: find.byType(CupertinoPageScaffold),
    );
    expect(tester.getTopLeft(thread).dx, MasterDetail.narrowMasterWidth);
  });

  testWidgets('a thread beside the list is at least as wide as a big phone '
      'upright, beside the list in its narrower column', (tester) async {
    expect(
      MasterDetail.minWidth,
      MasterDetail.narrowMasterWidth + MasterDetail.minThreadWidth,
    );
  });

  testWidgets('on an iPad mini upright, a thread opens beside the list', (
    tester,
  ) async {
    windowOf(tester, const Size(744, 1133));
    await tester.pumpWidget(_app());

    await tester.tap(find.text('Open 1'));
    await tester.pumpAndSettle();
    expect(find.text('Open 1'), findsOneWidget);
    expect(
      tester.getRect(_pageOf('Thread 1')),
      const Rect.fromLTRB(320, 0, 744, 1133),
    );
  });

  testWidgets('on an iPhone on its side, the tabs beside the list fold away '
      'while a thread is open beside it', (tester) async {
    windowOf(tester, _onItsSide);
    await tester.pumpWidget(_app(besideSideBar: true));
    expect(find.text('Tabs'), findsOneWidget);

    await tester.tap(find.text('Open 1'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    // As the tabs go, the thread is already as wide as it'll be.
    expect(find.text('Tabs'), findsOneWidget);
    expect(
      tester.getSize(_pageOf('Thread 1')).width,
      MasterDetail.minThreadWidth,
    );

    await tester.pumpAndSettle();
    expect(find.text('Tabs'), findsNothing);
    expect(find.text('Open 1'), findsOneWidget);
    expect(
      tester.getRect(_pageOf('Thread 1')),
      const Rect.fromLTRB(320, 0, 734, 372),
    );
    // Nothing in the list or the pane is beside the tabs.
    expect(SideBarFold.maybeOf(tester.element(find.text('Open 1')))!.width, 0);
    expect(
      SideBarFold.maybeOf(tester.element(find.text('Thread 1')))!.width,
      0,
    );

    // Going back from the thread brings them back, beside the list.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Thread 1'), findsNothing);
    expect(find.text('Tabs'), findsOneWidget);
    expect(
      tester.getRect(_pageOf('Open 1')),
      const Rect.fromLTRB(_sideBarWidth, 0, 734, 372),
    );
  });

  testWidgets('beside tabs that leave room for a thread, they stay', (
    tester,
  ) async {
    // An 11" iPad on its side.
    windowOf(tester, const Size(1180, 820));
    await tester.pumpWidget(_app(besideSideBar: true));

    await tester.tap(find.text('Open 1'));
    await tester.pumpAndSettle();
    expect(find.text('Tabs'), findsOneWidget);
    expect(
      tester.getTopLeft(_pageOf('Thread 1')).dx,
      _sideBarWidth + MasterDetail.masterWidth,
    );
  });

  testWidgets('too narrow for a thread beside the list even without the '
      'tabs, it opens over them', (tester) async {
    windowOf(tester, _narrow);
    await tester.pumpWidget(_app(besideSideBar: true));

    await tester.tap(find.text('Open 1'));
    await tester.pumpAndSettle();
    expect(find.text('Thread 1'), findsOneWidget);
    expect(find.text('Open 1'), findsNothing);
    expect(tester.getSize(_pageOf('Thread 1')).width, _narrow.width);
  });

  testWidgets('turned upright and back, the thread beside the list goes '
      'over it, then back beside it with the tabs folded away', (tester) async {
    windowOf(tester, _onItsSide);
    await tester.pumpWidget(_app(besideSideBar: true));
    await tester.tap(find.text('Open 1'));
    await tester.pumpAndSettle();

    tester.view.physicalSize = const Size(393, 818);
    await tester.pumpAndSettle();
    expect(find.text('Thread 1'), findsOneWidget);
    expect(find.text('Open 1'), findsNothing);

    // Back on its side.
    tester.view.physicalSize = _onItsSide;
    await tester.pumpAndSettle();
    expect(find.text('Thread 1'), findsOneWidget);
    expect(find.text('Open 1'), findsOneWidget);
    expect(find.text('Tabs'), findsNothing);
    expect(tester.getTopLeft(_pageOf('Thread 1')).dx, 320);
  });

  testWidgets('the list narrows to its column at once as a thread opens, '
      'and widens back at once as the thread slides out over it', (
    tester,
  ) async {
    windowOf(tester, const Size(1376, 1032));
    await tester.pumpWidget(_app());
    final Finder list = _pageOf('Open 1');

    await tester.tap(find.text('Open 1'));
    await tester.pump();
    // Not through every width between, laying its cards out at each.
    for (int frame = 0; frame < 5; frame++) {
      await tester.pump(const Duration(milliseconds: 60));
      expect(tester.getSize(list).width, MasterDetail.masterWidth);
    }
    await tester.pumpAndSettle();
    // VoiceOver reads them both.
    final SemanticsHandle semantics = tester.ensureSemantics();
    await tester.pump();
    expect(find.bySemanticsLabel('Open 2'), findsOneWidget);
    expect(find.bySemanticsLabel('Thread 1'), findsOneWidget);
    semantics.dispose();

    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.pump(const Duration(milliseconds: 20));
    expect(find.text('Thread 1'), findsOneWidget);
    expect(tester.getSize(list).width, 1376);
    await tester.pumpAndSettle();
    expect(find.text('Thread 1'), findsNothing);

    // Where the thread was, the list takes taps again.
    final RenderObject listBox = tester.renderObject(list);
    expect(
      tester
          .hitTestOnBinding(const Offset(1000, 500))
          .path
          .any((HitTestEntry entry) => entry.target == listBox),
      isTrue,
    );
  });

  testWidgets('turned upright and back, the thread goes over the list and '
      'back beside it at once, without sliding in again', (tester) async {
    windowOf(tester, _onItsSide);
    await tester.pumpWidget(_app(besideSideBar: true));
    await tester.tap(find.text('Open 1'));
    await tester.pumpAndSettle();

    // Frames only, with no time for anything to slide.
    tester.view.physicalSize = const Size(393, 818);
    await tester.pump();
    await tester.pump();
    expect(find.text('Open 1'), findsNothing);
    expect(
      tester.getRect(_pageOf('Thread 1')),
      const Rect.fromLTRB(0, 0, 393, 818),
    );

    tester.view.physicalSize = _onItsSide;
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(find.text('Open 1'), findsOneWidget);
    expect(find.text('Tabs'), findsNothing);
    expect(
      tester.getRect(_pageOf('Thread 1')),
      const Rect.fromLTRB(320, 0, 734, 372),
    );
  });

  testWidgets('turned upright and back, the thread is the same page, where '
      'it was, over the list and beside it', (tester) async {
    windowOf(tester, _onItsSide);
    await tester.pumpWidget(_app(besideSideBar: true));
    await tester.tap(find.text('Open 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Read 0'));
    await tester.pump();
    final State<StatefulWidget> page = tester.state(find.byType(_ThreadPage));

    tester.view.physicalSize = const Size(393, 818);
    await tester.pumpAndSettle();
    expect(find.text('Open 1'), findsNothing);
    expect(find.text('Read 1'), findsOneWidget);
    expect(tester.state(find.byType(_ThreadPage)), same(page));

    tester.view.physicalSize = _onItsSide;
    await tester.pumpAndSettle();
    expect(find.text('Open 1'), findsOneWidget);
    expect(find.text('Read 1'), findsOneWidget);
    expect(tester.state(find.byType(_ThreadPage)), same(page));

    // And again, now that it's been moved.
    tester.view.physicalSize = const Size(393, 818);
    await tester.pumpAndSettle();
    tester.view.physicalSize = _onItsSide;
    await tester.pumpAndSettle();
    expect(tester.state(find.byType(_ThreadPage)), same(page));

    // Going back closes the pane, as for a thread opened there.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Read 1'), findsNothing);
    expect(find.text('Tabs'), findsOneWidget);
  });

  testWidgets("on a phone on its side, the list's header reaches across "
      "what's kept clear of the camera, to the window's edges; beside a "
      'thread, only to the left one', (tester) async {
    windowOf(tester, const Size(874, 402));
    tester.view.padding = const FakeViewPadding(
      left: 62,
      right: 62,
      bottom: 21,
    );
    await tester.pumpWidget(
      DestinationPages(
        pageFor: _pageFor,
        child: CupertinoApp(
          home: SideSafeArea(
            child: MasterDetail(
              master: DashScaffold(
                title: 'Board',
                slivers: [
                  SliverToBoxAdapter(
                    child: Builder(
                      builder: (context) => CupertinoButton(
                        onPressed: () =>
                            openThread(context, Post(board: 'g', no: 1)),
                        child: const Text('Open 1'),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    final Finder header = find.byType(DashHeader);
    expect(tester.getRect(header).left, 0);
    expect(tester.getRect(header).right, 874);
    // What's on it keeps clear.
    expect(tester.getTopLeft(find.text('Board')).dx, greaterThan(62));

    await tester.tap(find.text('Open 1'));
    await tester.pumpAndSettle();
    expect(tester.getRect(header).left, 0);
    expect(tester.getRect(header).right, 62 + MasterDetail.narrowMasterWidth);
    // The thread's page reaches the right edge.
    expect(
      SideBleed.of(tester.element(find.text('Thread 1'))),
      const EdgeInsets.only(right: 62),
    );
  });

  testWidgets('when the window gets narrow, the thread beside the list '
      'opens over it', (tester) async {
    windowOf(tester, const Size(1376, 1032));
    await tester.pumpWidget(_app());
    await tester.tap(find.text('Open 2'));
    await tester.pumpAndSettle();

    tester.view.physicalSize = _narrow;
    await tester.pumpAndSettle();

    expect(find.text('Thread 2'), findsOneWidget);
    expect(find.text('Open 2'), findsNothing);
  });

  testWidgets('when the window gets wide again, the thread goes back beside '
      'the list', (tester) async {
    windowOf(tester, const Size(1376, 1032));
    await tester.pumpWidget(_app());
    await tester.tap(find.text('Open 2'));
    await tester.pumpAndSettle();

    tester.view.physicalSize = _narrow;
    await tester.pumpAndSettle();
    expect(find.text('Open 2'), findsNothing);

    tester.view.physicalSize = const Size(1376, 1032);
    await tester.pumpAndSettle();
    expect(find.text('Thread 2'), findsOneWidget);
    expect(find.text('Open 2'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Thread 2')).dx,
      greaterThan(MasterDetail.masterWidth),
    );

    // Back closes the pane: nothing's left over the list.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Thread 2'), findsNothing);
    expect(find.text('Open 2'), findsOneWidget);
  });

  testWidgets('a thread opened over the one that went over the list stays '
      'when the window gets wide again', (tester) async {
    windowOf(tester, const Size(1376, 1032));
    await tester.pumpWidget(_app());
    await tester.tap(find.text('Open 2'));
    await tester.pumpAndSettle();

    tester.view.physicalSize = _narrow;
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open replies'));
    await tester.pumpAndSettle();

    tester.view.physicalSize = const Size(1376, 1032);
    await tester.pumpAndSettle();
    expect(find.text('Open 2'), findsNothing);
  });

  testWidgets('back goes back in the pane, closes it, then leaves the list', (
    tester,
  ) async {
    windowOf(tester, const Size(1376, 1032));
    await tester.pumpWidget(
      DestinationPages(
        pageFor: _pageFor,
        child: CupertinoApp(
          home: Builder(
            builder: (context) => CupertinoButton(
              onPressed: () => Navigator.of(
                context,
              ).push(CupertinoPageRoute<void>(builder: (_) => _list())),
              child: const Text('Open the list'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open the list'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open replies'));
    await tester.pumpAndSettle();
    expect(find.text('Replies'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Replies'), findsNothing);
    expect(find.text('Thread 1'), findsOneWidget);

    // Back from the thread gives the list the page again.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Thread 1'), findsNothing);
    expect(find.text('Open 1'), findsOneWidget);
    expect(tester.getSize(find.byType(CupertinoPageScaffold)).width, 1376);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Open the list'), findsOneWidget);
  });

  testWidgets("the list's back icon leaves it, with a thread open beside it", (
    tester,
  ) async {
    windowOf(tester, const Size(1376, 1032));
    await tester.pumpWidget(
      DestinationPages(
        pageFor: _pageFor,
        child: CupertinoApp(
          home: Builder(
            builder: (context) => CupertinoButton(
              onPressed: () => Navigator.of(context).push(
                CupertinoPageRoute<void>(
                  builder: (_) => MasterDetail(
                    master: DashScaffold(
                      title: 'Board',
                      slivers: [
                        SliverToBoxAdapter(
                          child: Builder(
                            builder: (context) => CupertinoButton(
                              onPressed: () =>
                                  openThread(context, Post(board: 'g', no: 1)),
                              child: const Text('Open 1'),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              child: const Text('Boards'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Boards'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open 1'));
    await tester.pumpAndSettle();
    expect(find.text('Thread 1'), findsOneWidget);

    await tester.tap(
      find.byWidgetPredicate(
        (Widget widget) => widget is Icon && widget.semanticLabel == 'Back',
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Boards'), findsOneWidget);
    expect(find.text('Thread 1'), findsNothing);
  });
}
