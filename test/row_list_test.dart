import 'package:flutter/cupertino.dart';
import 'package:flutter_chan/ui/row_list.dart';
import 'package:flutter_test/flutter_test.dart';

const double _screen = 800;

/// Rows of different heights, as posts are; [inserted] new rows of another
/// height are listed above row [insertedAt] of the originals.
double _heightOf(int id) => id >= 10000 ? 310 : 60.0 + ((id * 7919) % 340);

void main() {
  late RowListController controller;
  late List<int> ids;
  late StateSetter rebuild;

  Future<void> pumpList(WidgetTester tester, {int count = 1500}) async {
    tester.view.physicalSize = const Size(400, _screen);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    controller = RowListController();
    ids = List<int>.generate(count, (int i) => i);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: StatefulBuilder(
          builder: (BuildContext context, StateSetter set) {
            rebuild = set;
            return RowList.builder(
              controller: controller,
              itemCount: ids.length,
              physics: const BouncingScrollPhysics(),
              itemBuilder: (BuildContext context, int index) => SizedBox(
                key: ValueKey<int>(ids[index]),
                height: _heightOf(ids[index]),
              ),
            );
          },
        ),
      ),
    );
    await tester.pump();
  }

  double? topOf(WidgetTester tester, int id) {
    final Finder row = find.byKey(ValueKey<int>(id));
    return row.evaluate().isEmpty ? null : tester.getTopLeft(row).dy;
  }

  RowPosition positionOf(int index) => controller.positions.value.firstWhere(
    (RowPosition p) => p.index == index,
  );

  group('jumpTo', () {
    testWidgets('puts a row far down exactly at the alignment, at once', (
      tester,
    ) async {
      await pumpList(tester);
      controller.jumpTo(index: 1200, alignment: 0.3);
      await tester.pump();
      expect(topOf(tester, 1200), 0.3 * _screen);
      await tester.pump(const Duration(milliseconds: 16));
      expect(topOf(tester, 1200), 0.3 * _screen);
    });

    testWidgets('puts a row partly above the screen, as the scrollbar does', (
      tester,
    ) async {
      await pumpList(tester);
      controller.jumpTo(index: 700, alignment: -0.2);
      await tester.pump();
      expect(topOf(tester, 700), -0.2 * _screen);
      controller.jumpTo(index: 700, alignment: 0.95);
      await tester.pump();
      expect(topOf(tester, 700), 0.95 * _screen);
    });

    testWidgets('keeps a row in place when rows come in above it', (
      tester,
    ) async {
      await pumpList(tester);
      controller.jumpTo(index: 1200, alignment: 0.3);
      await tester.pump();
      final double before = topOf(tester, 1200)!;

      for (final int at in <int>[0, 1195, 1199]) {
        rebuild(() {
          ids = <int>[
            ...ids.sublist(0, at),
            for (int k = 0; k < 5; k++) 10000 + at + k,
            ...ids.sublist(at),
          ];
        });
        // As the thread page does: told in the same go, before a frame.
        controller.jumpTo(
          index: ids.indexOf(1200),
          alignment: before / _screen,
        );
        await tester.pump();
        expect(topOf(tester, 1200), before, reason: 'rows added at $at');
      }
    });

    testWidgets('keeps a row cut off at the top where it is', (tester) async {
      await pumpList(tester);
      controller.jumpTo(index: 300, alignment: 0.3);
      await tester.pump();
      await tester.drag(find.byType(RowList), const Offset(0, -2000));
      await tester.pumpAndSettle();
      final RowPosition top = controller.positions.value
          .where((RowPosition p) => p.itemTrailingEdge > 0)
          .reduce(
            (RowPosition a, RowPosition b) =>
                a.itemLeadingEdge < b.itemLeadingEdge ? a : b,
          );
      final int id = ids[top.index];
      final double was = topOf(tester, id)!;
      // A row above the screen goes: the top one stays, and keeps its state.
      final int hidden = top.index - 3;
      rebuild(() => ids = <int>[...ids]..removeAt(hidden));
      controller.jumpTo(index: ids.indexOf(id), alignment: was / _screen);
      await tester.pump();
      expect(topOf(tester, id), closeTo(was, 0.51));
    });

    testWidgets(
      'stops at the ends: no gap above the first row or below the last',
      (tester) async {
        await pumpList(tester);
        controller.jumpTo(index: 1499, alignment: 0.3);
        await tester.pump();
        expect(
          topOf(tester, 1499),
          _screen - _heightOf(1499),
          reason: 'the last row ends at the bottom',
        );
        controller.jumpTo(index: 2, alignment: 0.9);
        await tester.pump();
        expect(topOf(tester, 0), 0, reason: 'the first row starts at the top');
      },
    );

    testWidgets('a short list starts at the top', (tester) async {
      await pumpList(tester, count: 3);
      controller.jumpTo(index: 1, alignment: 0.5);
      await tester.pump();
      expect(topOf(tester, 0), 0);
      await tester.drag(find.byType(RowList), const Offset(0, 100));
      await tester.pump();
      expect(topOf(tester, 0), greaterThan(0), reason: 'it still bounces');
      await tester.pumpAndSettle();
      expect(topOf(tester, 0), 0);
    });
  });

  group('positions', () {
    testWidgets('are the rows laid out, as fractions of the height', (
      tester,
    ) async {
      await pumpList(tester);
      controller.jumpTo(index: 500, alignment: 0.25);
      await tester.pump();
      await tester.pump();
      final RowPosition row = positionOf(500);
      expect(row.itemLeadingEdge, 0.25);
      expect(
        row.itemTrailingEdge,
        closeTo(0.25 + _heightOf(500) / _screen, 1e-9),
      );
      final RowPosition next = positionOf(501);
      expect(next.itemLeadingEdge, row.itemTrailingEdge);
      expect(positionOf(499).itemTrailingEdge, row.itemLeadingEdge);
    });

    testWidgets('follow a scroll', (tester) async {
      await pumpList(tester);
      controller.jumpTo(index: 500, alignment: 0.25);
      await tester.pump();
      await tester.pump();
      await tester.drag(find.byType(RowList), const Offset(0, -100));
      await tester.pump();
      await tester.pump();
      expect(positionOf(500).itemLeadingEdge, lessThan(0.25));
      expect(
        positionOf(500).itemLeadingEdge,
        closeTo(topOf(tester, 500)! / _screen, 1 / _screen),
      );
    });
  });

  testWidgets(
    'lays rows out two screens ahead and behind, for images to load',
    (tester) async {
      await pumpList(tester);
      controller.jumpTo(index: 700, alignment: 0.3);
      await tester.pump();
      await tester.pump();
      final List<RowPosition> laidOut = controller.positions.value;
      final double ahead = laidOut
          .map((RowPosition p) => p.itemTrailingEdge)
          .reduce((double a, double b) => a > b ? a : b);
      final double behind = laidOut
          .map((RowPosition p) => p.itemLeadingEdge)
          .reduce((double a, double b) => a < b ? a : b);
      expect(ahead, greaterThanOrEqualTo(2.5));
      expect(behind, lessThanOrEqualTo(-1.5));
    },
  );

  group('scrollTo', () {
    testWidgets('goes to a row that is laid out, exactly', (tester) async {
      await pumpList(tester);
      await tester.pump();
      final Future<void> done = controller.scrollTo(
        index: 4,
        alignment: 0.1,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeInOut,
      );
      await tester.pumpAndSettle();
      await done;
      expect(topOf(tester, 4), closeTo(0.1 * _screen, 1));
    });

    testWidgets('goes to a row far away, and arrives exactly', (tester) async {
      await pumpList(tester);
      bool arrived = false;
      controller
          .scrollTo(
            index: 900,
            alignment: 0.1,
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeInOut,
          )
          .then((_) => arrived = true);
      await tester.pumpAndSettle();
      expect(arrived, isTrue);
      expect(topOf(tester, 900), closeTo(0.1 * _screen, 1));
      // And back up.
      controller.scrollTo(
        index: 20,
        alignment: 0.1,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeInOut,
      );
      await tester.pumpAndSettle();
      expect(topOf(tester, 20), closeTo(0.1 * _screen, 1));
    });

    testWidgets('to the last row, stops at the end of the list', (
      tester,
    ) async {
      await pumpList(tester);
      controller.scrollTo(
        index: 1499,
        alignment: 0,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeInOut,
      );
      await tester.pumpAndSettle();
      expect(topOf(tester, 1499), closeTo(_screen - _heightOf(1499), 1));
    });
  });
}
