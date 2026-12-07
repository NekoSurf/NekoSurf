import 'dart:async';
import 'dart:math';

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

  /// Shown in a random order, instead of newest or oldest first.
  bool get shuffled => _settings.savedShuffled.value;

  /// Which random order: a new one each time the app's opened, or Random's
  /// picked again; the same meanwhile, so the cards stay put.
  int _shuffleSeed = Random().nextInt(1 << 32);

  /// How big the cards are.
  SavedTileSize get tileSize => _settings.savedTileSize.value;

  /// How many columns of cards fit across [width]: as many as are at least
  /// so wide, for the size pinched to. On a phone one, two (as on a board's
  /// grid) or three; more on an iPad.
  int columnsFor(double width) {
    final (double narrowest, int fewest) = switch (tileSize) {
      SavedTileSize.large => (400, 1),
      SavedTileSize.medium => (230, 2),
      SavedTileSize.small => (140, 3),
    };
    return max(fewest, (width / narrowest).floor());
  }

  /// Makes the cards a size [bigger], or smaller, as a pinch does; whether
  /// they changed, not being at that end already.
  bool resize({required bool bigger}) {
    final SavedTileSize next = bigger ? tileSize.bigger : tileSize.smaller;
    if (next == tileSize) {
      return false;
    }
    unawaited(_settings.savedTileSize.set(next));
    notifyListeners();
    return true;
  }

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
    if (shuffled) {
      _settings.savedShuffled.set(false);
    }
    _settings.savedNewestFirst.set(value);
    notifyListeners();
  }

  /// Shows the saves in a random order; a new one, when they already were.
  void shuffle() {
    _shuffleSeed = Random().nextInt(1 << 32);
    _settings.savedShuffled.set(true);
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
    if (shuffled) {
      // Each by a number from its id, so a save made meanwhile takes its
      // place without moving the others.
      final Map<String, int> places = <String, int>{
        for (final a in items) a.id: Object.hash(_shuffleSeed, a.id),
      };
      return items..sort((a, b) => places[a.id]!.compareTo(places[b.id]!));
    }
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
