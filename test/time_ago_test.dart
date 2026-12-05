import 'package:flutter_chan/ui/time_ago.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  String ago(Duration before, {bool short = false}) =>
      timeAgo(DateTime.now().subtract(before), short: short);

  test('says how long ago, in full or short', () {
    expect(ago(const Duration(seconds: 20)), 'just now');
    expect(ago(const Duration(minutes: 5)), '5 min ago');
    expect(ago(const Duration(minutes: 5), short: true), '5m ago');
    expect(ago(const Duration(hours: 3)), '3 h ago');
    expect(ago(const Duration(hours: 3), short: true), '3h ago');
    expect(ago(const Duration(days: 1, hours: 2)), '1 day ago');
    expect(ago(const Duration(days: 4)), '4 days ago');
    expect(ago(const Duration(days: 4), short: true), '4d ago');
  });
}
