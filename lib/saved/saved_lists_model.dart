import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_chan/sync/cloud_sync.dart';
import 'package:flutter_chan/sync/sync_items.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A list in the Saved tab, like a playlist: of saved files, each of which
/// can be in any number of lists, or none.
@immutable
class SavedList {
  const SavedList({
    required this.id,
    required this.name,
    required this.createdAt,
    this.members = const <String>{},
  });

  /// Stored as [toJson] made it; null if it isn't one.
  static SavedList? fromJson(Object? json) {
    if (json is! Map) {
      return null;
    }
    final Object? id = json['id'];
    final Object? name = json['name'];
    final Object? createdAt = json['createdAt'];
    final Object? members = json['members'];
    if (id is! String || name is! String || createdAt is! num) {
      return null;
    }
    return SavedList(
      id: id,
      name: name,
      createdAt: createdAt.toInt(),
      members: Set<String>.unmodifiable(<String>[
        if (members is List)
          for (final Object? member in members)
            if (member is String) member,
      ]),
    );
  }

  /// Its own, made with it: the same on every device, whatever it's named.
  final String id;
  final String name;

  /// When it was made (milliseconds since 1970): lists are in that order.
  final int createdAt;

  /// The saved files in it, by [SavedAttachment.id], which is the same on
  /// every device and stays when a file's renamed. Those of files that
  /// aren't here, as one still coming from iCloud, are kept, not shown.
  final Set<String> members;

  SavedList copyWith({String? name, Set<String>? members}) => SavedList(
    id: id,
    name: name ?? this.name,
    createdAt: createdAt,
    members: members == null ? this.members : Set<String>.unmodifiable(members),
  );

  Map<String, Object> toJson() => <String, Object>{
    'id': id,
    'name': name,
    'createdAt': createdAt,
    'members': members.toList()..sort(),
  };
}

/// [list], as iCloud sync keeps it: its members are in its record, not in
/// their saved files', whose records carry the files.
SyncItem savedListSyncItem(SavedList list, {DateTime? modifiedAt}) => SyncItem(
  SyncKind.savedList,
  list.id,
  list.toJson(),
  modifiedAt: modifiedAt,
);

/// Both lists' [SavedList]s, by id: one in both has [theirs]' name and the
/// members of each. For a restore, so lists made since the backup stay.
List<SavedList> mergeSavedLists(List<SavedList> mine, List<SavedList> theirs) {
  final Map<String, SavedList> byId = <String, SavedList>{
    for (final SavedList list in mine) list.id: list,
  };
  for (final SavedList list in theirs) {
    final SavedList? here = byId[list.id];
    byId[list.id] = here == null
        ? list
        : list.copyWith(members: <String>{...here.members, ...list.members});
  }
  return byId.values.toList()..sort(_byCreation);
}

/// The [SavedList]s stored as [stored] (see [SavedListsProvider.storageKey]).
List<SavedList> savedListsIn(Object? stored) => <SavedList>[
  if (stored is List)
    for (final Object? entry in stored)
      if (entry is String) ?_parse(entry),
]..sort(_byCreation);

/// Each [SavedList] as it's stored.
List<String> storedSavedLists(List<SavedList> lists) => <String>[
  for (final SavedList list in lists) jsonEncode(list.toJson()),
];

SavedList? _parse(String entry) {
  try {
    return SavedList.fromJson(jsonDecode(entry));
  } on FormatException {
    return null;
  }
}

int _byCreation(SavedList a, SavedList b) {
  final int byTime = a.createdAt.compareTo(b.createdAt);
  return byTime != 0 ? byTime : a.id.compareTo(b.id);
}

/// The Saved tab's lists, in the order they were made; with iCloud sync on,
/// the same on every device.
class SavedListsProvider with ChangeNotifier implements SyncTarget {
  SavedListsProvider(this._prefs, {CloudSync? sync, DateTime Function()? now})
    : _sync = sync ?? CloudSync.instance,
      _now = now ?? DateTime.now {
    _lists = savedListsIn(_prefs.getStringList(storageKey));
    _sync.attach(this);
  }

  static const String storageKey = 'savedLists';

  final SharedPreferences _prefs;
  final CloudSync _sync;
  final DateTime Function() _now;
  final Random _random = Random.secure();

  late List<SavedList> _lists;

  List<SavedList> get lists => List<SavedList>.unmodifiable(_lists);

  SavedList? byId(String id) =>
      _lists.where((SavedList list) => list.id == id).firstOrNull;

  /// The lists the saved file [id] is in.
  List<SavedList> listsOf(String id) => <SavedList>[
    for (final SavedList list in _lists)
      if (list.members.contains(id)) list,
  ];

  /// A new list named [name], with [members] in it.
  Future<SavedList> create(
    String name, {
    Set<String> members = const <String>{},
  }) async {
    final SavedList list = SavedList(
      id: _newId(),
      name: name.trim(),
      createdAt: _now().millisecondsSinceEpoch,
      members: Set<String>.unmodifiable(members),
    );
    _lists = <SavedList>[..._lists, list]..sort(_byCreation);
    await _changed(<SavedList>[list]);
    return list;
  }

  Future<void> rename(String id, String name) =>
      _update(id, (SavedList list) => list.copyWith(name: name.trim()));

  /// Takes the list away; the files in it stay in Saved.
  Future<void> delete(String id) async {
    final int before = _lists.length;
    _lists = <SavedList>[
      for (final SavedList list in _lists)
        if (list.id != id) list,
    ];
    if (_lists.length == before) {
      return;
    }
    notifyListeners();
    await _store();
    _sync.remove(SyncKind.savedList, id);
  }

  Future<void> add(String id, Iterable<String> members) => _update(
    id,
    (SavedList list) =>
        list.copyWith(members: <String>{...list.members, ...members}),
  );

  Future<void> remove(String id, Iterable<String> members) => _update(
    id,
    (SavedList list) =>
        list.copyWith(members: list.members.difference(members.toSet())),
  );

  /// Takes the saved files [ids] out of every list, once they're deleted.
  Future<void> removeEverywhere(Iterable<String> ids) async {
    final Set<String> gone = ids.toSet();
    final List<SavedList> changed = <SavedList>[
      for (final SavedList list in _lists)
        if (list.members.any(gone.contains))
          list.copyWith(members: list.members.difference(gone)),
    ];
    if (changed.isEmpty) {
      return;
    }
    final Map<String, SavedList> byId = <String, SavedList>{
      for (final SavedList list in changed) list.id: list,
    };
    _lists = <SavedList>[
      for (final SavedList list in _lists) byId[list.id] ?? list,
    ];
    await _changed(changed);
  }

  Future<void> _update(String id, SavedList Function(SavedList) change) async {
    final SavedList? list = byId(id);
    if (list == null) {
      return;
    }
    final SavedList changed = change(list);
    _lists = <SavedList>[
      for (final SavedList each in _lists)
        if (each.id == id) changed else each,
    ];
    await _changed(<SavedList>[changed]);
  }

  Future<void> _changed(List<SavedList> changed) async {
    notifyListeners();
    await _store();
    _sync.putAll(<SyncItem>[
      for (final SavedList list in changed)
        savedListSyncItem(list, modifiedAt: _now()),
    ]);
  }

  Future<void> _store() =>
      _prefs.setStringList(storageKey, storedSavedLists(_lists));

  String _newId() => <String>[
    for (int i = 0; i < 8; i++)
      _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();

  @override
  Set<SyncKind> get syncKinds => const <SyncKind>{SyncKind.savedList};

  /// Takes lists made, changed or deleted on another device.
  @override
  Future<void> applySync(List<SyncChange> changes) async {
    final Map<String, SavedList> byId = <String, SavedList>{
      for (final SavedList list in _lists) list.id: list,
    };
    bool changed = false;
    for (final SyncChange change in changes) {
      final String? key = change.key;
      if (key == null) {
        continue;
      }
      if (change.deleted) {
        changed |= byId.remove(key) != null;
        continue;
      }
      final SavedList? list = SavedList.fromJson(change.data);
      if (list == null || list.id != key) {
        continue;
      }
      byId[key] = list;
      changed = true;
    }
    if (!changed) {
      return;
    }
    _lists = byId.values.toList()..sort(_byCreation);
    notifyListeners();
    await _store();
  }

  @override
  void dispose() {
    _sync.detach(this);
    super.dispose();
  }
}
