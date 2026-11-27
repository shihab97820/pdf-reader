import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'doc_types.dart';

/// One entry in the "Recent" list.
class RecentFile {
  RecentFile({required this.path, required this.name, required this.openedAt});

  final String path;
  final String name;
  final DateTime openedAt;

  DocKind get kind => docKindOf(path);

  Map<String, dynamic> toJson() => {'path': path, 'name': name, 'at': openedAt.millisecondsSinceEpoch};

  static RecentFile? fromJson(Object? j) {
    if (j is! Map) return null;
    final path = j['path'];
    final name = j['name'];
    final at = j['at'];
    if (path is! String || name is! String || at is! int) return null;
    return RecentFile(path: path, name: name, openedAt: DateTime.fromMillisecondsSinceEpoch(at));
  }
}

enum ReadingMode { continuous, singlePage }

/// Everything the app remembers between runs. Stored locally only (shared_preferences).
class Store extends ChangeNotifier {
  Store._();
  static final Store instance = Store._();

  late SharedPreferences _prefs;

  final List<RecentFile> recents = [];
  final Set<String> favorites = {};
  List<String> deviceFiles = [];

  bool nightMode = false;
  ReadingMode readingMode = ReadingMode.continuous;
  int columns = 1; // desktop only: 1, 2 or 3 pages side by side

  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
    try {
      final raw = _prefs.getString('recents');
      if (raw != null) {
        for (final j in (jsonDecode(raw) as List)) {
          final r = RecentFile.fromJson(j);
          if (r != null) recents.add(r);
        }
      }
    } catch (_) {}
    favorites.addAll(_prefs.getStringList('favorites') ?? const []);
    deviceFiles = _prefs.getStringList('deviceFiles') ?? [];
    nightMode = _prefs.getBool('nightMode') ?? false;
    readingMode = (_prefs.getString('readingMode') == 'single') ? ReadingMode.singlePage : ReadingMode.continuous;
    columns = (_prefs.getInt('columns') ?? 1).clamp(1, 3);
  }

  void _saveRecents() {
    _prefs.setString('recents', jsonEncode(recents.map((e) => e.toJson()).toList()));
  }

  void addRecent(String path, String name) {
    recents.removeWhere((r) => r.path == path);
    recents.insert(0, RecentFile(path: path, name: name, openedAt: DateTime.now()));
    if (recents.length > 200) recents.removeRange(200, recents.length);
    _saveRecents();
    notifyListeners();
  }

  void removeRecent(String path) {
    recents.removeWhere((r) => r.path == path);
    _saveRecents();
    notifyListeners();
  }

  void clearRecents() {
    recents.clear();
    _saveRecents();
    notifyListeners();
  }

  bool isFavorite(String path) => favorites.contains(path);

  void toggleFavorite(String path) {
    if (!favorites.remove(path)) favorites.add(path);
    _prefs.setStringList('favorites', favorites.toList());
    notifyListeners();
  }

  void setDeviceFiles(List<String> files) {
    deviceFiles = files;
    _prefs.setStringList('deviceFiles', files);
    notifyListeners();
  }

  int? lastPage(String path) => _prefs.getInt('page:$path');

  void setLastPage(String path, int page) {
    _prefs.setInt('page:$path', page);
  }

  void setNightMode(bool v) {
    nightMode = v;
    _prefs.setBool('nightMode', v);
    notifyListeners();
  }

  void setReadingMode(ReadingMode m) {
    readingMode = m;
    _prefs.setString('readingMode', m == ReadingMode.singlePage ? 'single' : 'continuous');
    notifyListeners();
  }

  void setColumns(int c) {
    columns = c.clamp(1, 3);
    _prefs.setInt('columns', columns);
    notifyListeners();
  }
}
