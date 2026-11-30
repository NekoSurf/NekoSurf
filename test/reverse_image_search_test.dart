import 'package:flutter/cupertino.dart';
import 'package:flutter_chan/chan/archives.dart';
import 'package:flutter_chan/chan/post.dart';
import 'package:flutter_chan/media/reverse_image_search.dart';
import 'package:flutter_test/flutter_test.dart';

Post _post({String ext = '.jpg', String? md5 = 'T4aeKBSZEjVX6aw+b3aq5g=='}) =>
    Post.fromJson(<String, dynamic>{
      'no': 1,
      'tim': 1700000000000,
      'ext': ext,
      'md5': ?md5,
    }, 'g');

void main() {
  test('reads the MD5 4chan gives and keeps it', () {
    final Post post = _post();
    expect(post.md5, 'T4aeKBSZEjVX6aw+b3aq5g==');
    expect(Post.fromJson(post.toJson(), 'g').md5, post.md5);
  });

  test('searches a video by its thumbnail and an image by itself', () {
    expect(imageToSearch(_post()), _post().fileUrl);
    expect(imageToSearch(_post(ext: '.webm')), _post().thumbnailUrl);
  });

  test('gives every engine the image, encoded', () {
    const String image = 'https://i.4cdn.org/g/1700000000000.jpg';
    expect(reverseSearchEngines.map((e) => e.name), <String>[
      'Google',
      'Google Lens',
      'Yandex',
      'Bing',
      'SauceNAO',
      'IQDB',
      'TinEye',
      'trace.moe',
    ]);
    for (final engine in reverseSearchEngines) {
      final Uri url = engine.url(image);
      expect(url.scheme, 'https');
      expect(url.toString(), contains(Uri.encodeQueryComponent(image)));
    }
    expect(
      reverseSearchEngines[6].url(image).toString(),
      'https://tineye.com/search?url=${Uri.encodeQueryComponent(image)}',
    );
  });

  test('looks for the same file in the archives keeping the board', () {
    expect(archivesToSearch(_post()).map((a) => a.name), <String>[
      'Desuarchive',
      'b4k',
      'archived.moe',
    ]);
    expect(archivesToSearch(_post(md5: null)), isEmpty);
  });

  test("links to each archive's page of posts with that file", () {
    final ThreadArchive foolFuuka = threadArchives.first;
    final ThreadArchive warosu = threadArchives.firstWhere((a) => a.pagesOnly);
    expect(
      foolFuuka.imageSearch('g', 'T4ae/BSZ+jVX6aw+b3aq5g==').toString(),
      'https://desuarchive.org/g/search/image/T4ae_BSZ-jVX6aw-b3aq5g/',
    );
    expect(
      warosu.imageSearch('sci', 'T4ae/BSZ+jVX6aw+b3aq5g==').toString(),
      'https://warosu.org/sci/image/T4ae_BSZ-jVX6aw-b3aq5g',
    );
  });

  testWidgets('lists the archives, then the engines', (tester) async {
    await tester.pumpWidget(
      CupertinoApp(
        home: Builder(
          builder: (context) => CupertinoButton(
            onPressed: () => showReverseImageSearchMenu(context, _post()),
            child: const Text('Search'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Search'));
    await tester.pumpAndSettle();
    expect(find.text('Search image on…'), findsOneWidget);
    for (final String name in <String>['Desuarchive', 'TinEye', 'trace.moe']) {
      expect(find.text(name), findsOneWidget);
    }
  });
}
