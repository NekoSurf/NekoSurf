import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_chan/chan/post.dart';
import 'package:flutter_chan/media/frame_search.dart';
import 'package:flutter_chan/media/reverse_image_search.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

final Uint8List _jpeg = Uint8List.fromList(<int>[0xFF, 0xD8, 1, 2, 3]);
final SearchImage _frame = SearchImage(_jpeg);

Map<String, dynamic> _answer() => <String, dynamic>{
  'error': '',
  'result': <Object>[
    <String, dynamic>{
      'anilist': <String, dynamic>{
        'title': <String, dynamic>{'romaji': 'Nanatsu', 'english': null},
        'siteUrl': 'https://anilist.co/anime/5525',
      },
      'filename': 'x.mp4',
      'episode': 21,
      'from': 1229.4,
      'similarity': 0.9576,
      'image': 'https://media.trace.moe/image/1.jpg',
    },
    <String, dynamic>{
      'filename': 'y.mp4',
      'episode': '166|386',
      'from': 3725,
      'similarity': 0.5,
    },
  ],
};

void main() {
  test('the upload page posts the frame to the site at once', () {
    final FrameSearchSite sauce = frameSearchSites.firstWhere(
      (s) => s.name == 'SauceNAO',
    );
    final String page = frameUploadPage(sauce, _frame);
    expect(page, contains('action="https://saucenao.com/search.php"'));
    expect(page, contains('name="file"'));
    expect(page, contains(base64Encode(_jpeg)));
    expect(page, contains('.submit()'));
    expect(page, contains('Sending this frame to SauceNAO…'));
  });

  test('the upload page goes back out of the search, not up again', () {
    final String page = frameUploadPage(
      frameSearchSites.first,
      SearchImage(_jpeg, mimeType: 'image/png'),
      what: 'this image',
    );
    expect(page, contains('Sending this image to Google Lens…'));
    expect(page, contains('"image.png", { type: "image/png" }'));
    expect(page, contains('sessionStorage.getItem("nekosurf-sent")'));
    expect(page, contains('$uploadChannel.postMessage("back")'));
  });

  test('a result on another site is told apart from the search site', () {
    final Uri lens = frameSearchSites.first.action;
    expect(
      sameSite(Uri.parse('https://www.google.com/search?q=x'), lens),
      isTrue,
    );
    expect(
      sameSite(Uri.parse('https://danbooru.donmai.us/posts/1'), lens),
      isFalse,
    );
    expect(
      sameSite(Uri.parse('https://iqdb.org/'), Uri.https('iqdb.org', '/')),
      isTrue,
    );
  });

  test("the page a picture was sent to isn't given as an address", () {
    final Uri sauce = Uri.https('saucenao.com', '/search.php');
    expect(
      sameAddress(Uri.parse('https://saucenao.com/search.php'), sauce),
      isTrue,
    );
    expect(
      sameAddress(Uri.parse('https://iqdb.org'), Uri.https('iqdb.org', '/')),
      isTrue,
    );
    expect(
      sameAddress(
        Uri.parse('https://yandex.com/images/search?rpt=imageview&cbir_id=1'),
        Uri.https('yandex.com', '/images/search'),
      ),
      isFalse,
    );
  });

  test("escapes the address's & in the form", () {
    final String page = frameUploadPage(frameSearchSites.first, _frame);
    expect(
      page,
      contains('https://lens.google.com/v3/upload?ep=ccm&amp;s&amp;st='),
    );
    expect(page, contains('name="encoded_image"'));
  });

  test("reads trace.moe's matches, with the AniList title when known", () {
    final List<TraceMoeMatch> matches = parseTraceMoe(_answer());
    expect(matches.first.title, 'Nanatsu');
    expect(matches.first.episode, '21');
    expect(sceneTime(matches.first.at), '20:29');
    expect(matches.first.page, 'https://anilist.co/anime/5525');
    expect(matches.last.title, 'y.mp4');
    expect(matches.last.episode, '166 or 386');
    expect(sceneTime(matches.last.at), '1:02:05');
  });

  test('says what trace.moe refused', () {
    expect(
      () => parseTraceMoe(<String, dynamic>{'error': 'Search quota depleted'}),
      throwsA(isA<TraceMoeFailed>()),
    );
  });

  test('sends trace.moe the frame itself', () async {
    late http.Request sent;
    final List<TraceMoeMatch> matches = await searchTraceMoe(
      _frame,
      client: MockClient((request) async {
        sent = request;
        return http.Response(jsonEncode(_answer()), 200);
      }),
    );
    expect(sent.url.host, 'api.trace.moe');
    expect(sent.headers['Content-Type'], 'image/jpeg');
    expect(sent.bodyBytes, _jpeg);
    expect(matches, hasLength(2));
  });

  test('gets the results page for a frame from Yandex', () async {
    late http.BaseRequest sent;
    final Uri page = await uploadToYandex(
      _frame,
      MockClient((request) async {
        sent = request;
        return http.Response(
          jsonEncode(<String, dynamic>{
            'blocks': <Object>[
              <String, dynamic>{
                'params': <String, dynamic>{'cbirId': '833/1MAZ'},
              },
            ],
          }),
          200,
        );
      }),
    );
    expect(sent.url.queryParameters['format'], 'json');
    expect(sent.headers['content-type'], startsWith('multipart/form-data'));
    expect(
      page.toString(),
      'https://yandex.com/images/search?rpt=imageview&cbir_id=833%2F1MAZ',
    );
  });

  test("says when Yandex doesn't give a results page", () {
    expect(
      uploadToYandex(
        _frame,
        MockClient((_) async => http.Response('<html>captcha</html>', 200)),
      ),
      throwsA(isA<FrameSearchFailed>()),
    );
  });

  group('the search menu', () {
    Future<void> open(
      WidgetTester tester,
      Post post, {
      Future<Uint8List?> Function()? frame,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topCenter,
              child: Builder(
                builder: (button) => TextButton(
                  onPressed: () =>
                      showReverseImageSearchMenu(button, post, frame: frame),
                  child: const Text('Search'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Search'));
      await tester.pumpAndSettle();
    }

    Post post(String ext) =>
        Post.fromJson(<String, dynamic>{'no': 1, 'tim': 1, 'ext': ext}, 'g');

    testWidgets('offers no frame of an image', (tester) async {
      await open(tester, post('.jpg'), frame: () async => _jpeg);
      expect(find.text('This frame…'), findsNothing);
    });

    testWidgets('offers the frame of a video', (tester) async {
      await open(tester, post('.webm'), frame: () async => _jpeg);
      expect(find.text('Search video on…'), findsOneWidget);
      await tester.tap(find.text('This frame…'));
      await tester.pumpAndSettle();
      expect(find.text('Search this frame on…'), findsOneWidget);
      for (final String site in <String>[
        'Google Lens',
        'Yandex',
        'SauceNAO',
        'IQDB',
        'trace.moe',
      ]) {
        expect(find.text(site), findsOneWidget);
      }
    });
  });
}
