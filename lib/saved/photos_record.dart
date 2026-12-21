import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Which files were saved to Photos from this phone, by upload (a post's
/// `uploadId`, a saved file's `id`), so the viewer can
/// say so later. Only this phone's: kept out of backups and iCloud, as
/// another phone's Photos may not have them. Photos itself isn't asked, so a
/// file deleted there still counts.
class PhotosRecord extends ChangeNotifier {
  PhotosRecord(this._prefs)
    : _saved = (_prefs.getStringList(key) ?? const <String>[]).toSet();

  static const String key = 'photos.saved';

  /// The most remembered: the oldest are forgotten past it.
  static const int limit = 5000;

  final SharedPreferences _prefs;
  final Set<String> _saved;

  bool contains(String upload) => _saved.contains(upload);

  Future<void> add(Iterable<String> uploads) async {
    bool added = false;
    for (final String upload in uploads) {
      // Moved to the end, as the newest.
      _saved.remove(upload);
      _saved.add(upload);
      added = true;
    }
    if (!added) {
      return;
    }
    while (_saved.length > limit) {
      _saved.remove(_saved.first);
    }
    notifyListeners();
    await _prefs.setStringList(key, _saved.toList());
  }
}
