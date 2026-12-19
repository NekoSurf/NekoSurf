import 'package:flutter/material.dart';
import 'package:flutter_chan/media/zoom_bounds.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const Size viewport = Size(400, 800);
  // A landscape picture, with empty space above and below it.
  const Size picture = Size(400, 200);

  Offset moved(double scale, Offset to) {
    final Matrix4 bounded = boundedZoom(
      Matrix4.identity()
        ..translateByDouble(to.dx, to.dy, 0, 1)
        ..scaleByDouble(scale, scale, 1, 1),
      viewport: viewport,
      picture: picture,
    );
    expect(bounded.getMaxScaleOnAxis(), closeTo(scale, 0.001));
    return Offset(bounded.storage[12], bounded.storage[13]);
  }

  test('not zoomed, it stays where it is', () {
    expect(moved(1, const Offset(50, 50)), Offset.zero);
  });

  test('still shorter than the screen, it only moves sideways', () {
    // Twice as large, it's 800 by 400: centred, it's 400 down and up.
    expect(moved(2, const Offset(-100, 0)), const Offset(-100, -400));
    expect(moved(2, const Offset(-100, -700)), const Offset(-100, -400));
    expect(moved(2, const Offset(100, -400)), const Offset(0, -400));
    expect(moved(2, const Offset(-900, -400)), const Offset(-400, -400));
  });

  test('taller than the screen, it moves up to its own edges', () {
    // Five times as large, it's 1000 high, from 1500 down in the viewer.
    expect(moved(5, const Offset(-800, -1600)), const Offset(-800, -1600));
    expect(moved(5, const Offset(-800, 0)), const Offset(-800, -1500));
    expect(moved(5, const Offset(-800, -3000)), const Offset(-800, -1700));
  });

  testWidgets('dragged in the viewer, the picture never leaves its edge', (
    tester,
  ) async {
    final GlobalKey viewer = GlobalKey();
    final GlobalKey shown = GlobalKey();
    Size? sizeOf(GlobalKey key) => key.currentContext?.size;
    final ZoomBoundsController controller = ZoomBoundsController(
      viewport: () => sizeOf(viewer),
      picture: () => sizeOf(shown),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: SizedBox.fromSize(
            key: viewer,
            size: const Size(400, 600),
            child: InteractiveViewer(
              transformationController: controller,
              minScale: 1,
              maxScale: 4,
              child: Center(
                child: ColoredBox(
                  key: shown,
                  color: const Color(0xFF00FF00),
                  child: const SizedBox(width: 400, height: 200),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    Rect rect() {
      final RenderBox box =
          shown.currentContext!.findRenderObject()! as RenderBox;
      return MatrixUtils.transformRect(
        box.getTransformTo(viewer.currentContext!.findRenderObject()),
        Offset.zero & box.size,
      );
    }

    controller.value = Matrix4.diagonal3Values(2, 2, 1);
    await tester.pump();
    await tester.drag(find.byType(InteractiveViewer), const Offset(300, 300));
    await tester.pumpAndSettle();
    // Its left edge on the viewer's, and centred from top to bottom.
    expect(rect(), const Rect.fromLTWH(0, 100, 800, 400));

    await tester.fling(
      find.byType(InteractiveViewer),
      const Offset(-300, -300),
      3000,
    );
    await tester.pumpAndSettle();
    expect(rect(), const Rect.fromLTWH(-400, 100, 800, 400));
  });
}
