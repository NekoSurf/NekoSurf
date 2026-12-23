import 'package:flutter_chan/thread/reply_sheet.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the reply sheet keeps to 4chan, and other sites open outside', () {
    for (final String page in [
      'https://boards.4chan.org/g/thread/1#p2',
      'https://sys.4chan.org/captcha?board=g',
      'https://4chan.org/',
      'about:blank',
    ]) {
      expect(staysInReplySheet(Uri.parse(page)), isTrue, reason: page);
    }
    for (final String page in [
      'https://example.com/',
      'https://not4chan.org/',
      'https://4chan.org.example.com/',
      'https://i.4cdn.org/g/1.jpg',
    ]) {
      expect(staysInReplySheet(Uri.parse(page)), isFalse, reason: page);
    }
  });

  test('the post is quoted in its own thread only', () {
    final String script = replyScript(123, 456);
    expect(script, contains('QR.quotePost(123, 456)'));
    expect(script, contains("location.pathname.includes('/thread/123')"));
  });

  test('replying to the thread opens the form without a quote', () {
    final String script = replyScript(123, null);
    expect(script, contains('QR.show(123);'));
    expect(script, isNot(contains('QR.quotePost(123')));
  });
}
