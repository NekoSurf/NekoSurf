import 'package:flutter/foundation.dart';
import 'package:flutter_chan/saved/saved_attachment.dart';
import 'package:flutter_chan/saved/saved_lists_model.dart';
import 'package:flutter_chan/settings/settings_model.dart';
import 'package:flutter_chan/ui/pills.dart';

/// How the Saved tab is being looked through: what's shown, in what order, and
/// what's selected, by file name.
class SavedBrowsing with ChangeNotifier {
  SavedBrowsing(this._settings);

  final SettingsProvider _settings;

  bool selecting = false;
  final Set<String> selected = <String>{};

  MediaFilter filter = MediaFilter.all;

  /// The id of the list shown; null for all of Saved. Only while the app's
  /// open.
  String? list;

  bool get newestFirst => _settings.savedNewestFirst.value;

  void setFilter(MediaFilter value) {
    filter = value;
    notifyListeners();
  }

  /// Shows the list [id], or with null all of Saved; what was selected
  /// stays selected.
  void setList(String? id) {
    list = id;
    notifyListeners();
  }

  /// The list shown, from [lists]; null for all of Saved, as when the list
  /// was deleted, here or on another device.
  SavedList? shownList(SavedListsProvider lists) {
    final String? id = list;
    return id == null ? null : lists.byId(id);
  }

  void setNewestFirst(bool value) {
    _settings.savedNewestFirst.set(value);
    notifyListeners();
  }

  /// Those of [attachments] in [list] (all, without one), as they're shown.
  static List<SavedAttachment> inList(
    List<SavedAttachment> attachments,
    SavedList? list,
  ) => list == null
      ? attachments
      : attachments.where((a) => list.members.contains(a.id)).toList();

  /// [attachments] in [list], as they're shown.
  List<SavedAttachment> visible(
    List<SavedAttachment> attachments, {
    SavedList? list,
  }) {
    final List<SavedAttachment> items = inList(
      attachments,
      list,
    ).where((a) => filter.shows(isVideo: a.isVideo)).toList();
    return newestFirst ? items.reversed.toList() : items;
  }

  void setSelecting(bool value) {
    selecting = value;
    selected.clear();
    notifyListeners();
  }

  void selectAll(List<SavedAttachment> shown) {
    selected
      ..clear()
      ..addAll(shown.map((a) => a.fileName));
    notifyListeners();
  }

  void deselectAll() {
    selected.clear();
    notifyListeners();
  }

  void toggleSelected(String fileName) {
    if (!selected.remove(fileName)) {
      selected.add(fileName);
    }
    notifyListeners();
  }
}
