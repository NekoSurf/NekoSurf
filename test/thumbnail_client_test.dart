import 'package:flutter_chan/chan/http_client.dart';
import 'package:flutter_chan/media/image_cache.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('thumbnails are asked for by name, so archives answer', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final Map<String, String?> agents = <String, String?>{};
    http.runWithClient(
      () => imageClient,
      () => MockClient((http.Request request) async {
        agents[request.url.host] = request.headers['User-Agent'];
        return http.Response('', 200);
      }),
    );
    for (final String url in <String>[
      'https://archiveofsins.com/hc/thumb/1700/00/1700000000000s.jpg',
      'https://i.4cdn.org/g/1700000000000s.jpg',
    ]) {
      await thumbnailService.get(url);
    }
    expect(agents, <String, String?>{
      'archiveofsins.com': 'NekoSurf',
      'i.4cdn.org': null,
    });
  });
}
