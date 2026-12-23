import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_chan/media/inline_video.dart';
import 'package:flutter_chan/media/media_video.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visibility_detector/visibility_detector.dart';

void main() {
  testWidgets("videos flung past don't start, the ones it stops at do", (
    tester,
  ) async {
    VisibilityDetectorController.instance.updateInterval = Duration.zero;
    // What's asked of 4chan; none of it arrives.
    final Set<String> asked = <String>{};
    final Future<String> Function(String) served = MediaVideo.served;
    addTearDown(() => MediaVideo.served = served);
    MediaVideo.served = (String url) {
      asked.add(url);
      return Completer<String>().future;
    };
    final ScrollController list = ScrollController();
    addTearDown(list.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: ListView.builder(
          controller: list,
          itemCount: 40,
          itemExtent: 600,
          itemBuilder: (_, int i) => InlineVideo(
            videoUrl: 'https://i.4cdn.org/wsg/$i.webm',
            thumbnailUrl: '/videos/flung-$i.jpg',
            aspectRatio: 4 / 3,
            autoplay: true,
            startMuted: true,
          ),
        ),
      ),
    );
    const Duration frame = Duration(milliseconds: 16);
    Future<void> scroll(int frames, double by) async {
      for (int i = 0; i < frames; i++) {
        list.jumpTo(list.offset + by);
        await tester.pump(frame);
      }
    }

    String video(int i) => 'https://i.4cdn.org/wsg/$i.webm';

    await tester.pump(frame);
    await tester.pump(frame);
    expect(asked, {video(0)});

    // Ten screens in under a second.
    await scroll(50, 120);
    expect(asked, {video(0)});

    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(frame);
    expect(asked, {video(0), video(10)});

    // Read past slowly, each starts as it comes.
    await scroll(150, 4);
    await tester.pump(frame);
    expect(asked, contains(video(11)));

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}
