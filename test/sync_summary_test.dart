import 'package:flutter_chan/settings/sync_settings.dart';
import 'package:flutter_chan/sync/cloud_sync.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('says it is up to date once caught up with nothing to do', () {
    expect(
      syncSummary(const SyncStatus(), caughtUp: true),
      startsWith('Up to date.'),
    );
  });

  test("says when it hasn't caught up with the other devices yet", () {
    expect(
      syncSummary(const SyncStatus(), caughtUp: false),
      startsWith('Not caught up with your other devices yet'),
    );
    // Asking iCloud now.
    expect(
      syncSummary(const SyncStatus(syncing: true), caughtUp: false),
      'Syncing…',
    );
  });

  test('says how far what comes down is', () {
    expect(
      syncSummary(
        const SyncStatus(
          downloadId: 'saved.a',
          downloadProgress: 0.42,
          downloadIds: {'saved.b', 'saved.c'},
        ),
        caughtUp: true,
      ),
      '3 saved files coming down from iCloud… 42 % of the first.',
    );
    expect(
      syncSummary(
        const SyncStatus(downloadId: 'saved.a', downloadProgress: 0.5),
        caughtUp: true,
      ),
      '1 saved file coming down from iCloud… 50 %.',
    );
    // Waiting its turn.
    expect(
      syncSummary(const SyncStatus(downloadIds: {'saved.b'}), caughtUp: true),
      '1 saved file coming down from iCloud…',
    );
  });

  test('shows what goes up and what comes down together', () {
    expect(
      syncSummary(
        const SyncStatus(
          syncing: true,
          pending: 2,
          pendingMedia: 1,
          uploadProgress: 0.1,
          uploadBytes: 2 * 1024 * 1024,
          downloadIds: {'saved.b', 'saved.c'},
        ),
        caughtUp: true,
      ),
      '1 saved file and 1 change going up to iCloud… 10 % of 2.0 MB.\n'
      '2 saved files coming down from iCloud…',
    );
  });

  test('a problem, or being turned on, comes first', () {
    expect(
      syncSummary(
        const SyncStatus(problem: 'quotaExceeded', downloadIds: {'saved.b'}),
        caughtUp: true,
      ),
      startsWith('Your iCloud storage is full'),
    );
    expect(
      syncSummary(
        const SyncStatus(pending: 3),
        caughtUp: false,
        joining: true,
        broughtIn: 5,
      ),
      'Bringing in from iCloud… 5 things',
    );
  });
}
