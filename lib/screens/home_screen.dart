import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../app_controller.dart';
import '../services/device_scanner.dart';
import '../services/doc_types.dart';
import '../services/file_actions.dart';
import '../services/platform_bridge.dart';
import '../services/store.dart';
import '../convert/convert_panel.dart';
import '../services/default_app.dart';
import 'bijoy_screen.dart';
import 'settings_screen.dart';
import 'organize_screen.dart';

enum HomeSection { recent, starred, device, convert }

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final store = Store.instance;
  HomeSection section = HomeSection.recent;
  DocKind? filter; // null = all
  final searchController = TextEditingController();
  bool searching = false;
  bool scanning = false;

  @override
  void initState() {
    super.initState();
    store.addListener(_changed);
    searchController.addListener(_changed);
  }

  @override
  void dispose() {
    store.removeListener(_changed);
    searchController.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  // ---------------------------------------------------------------- data

  List<_Item> get _items {
    List<_Item> items;
    switch (section) {
      case HomeSection.recent:
        items = store.recents.map((r) => _Item(r.path, r.openedAt)).toList();
      case HomeSection.starred:
        items = store.favorites.map((f) => _Item(f, null)).toList()
          ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      case HomeSection.device:
        items = store.deviceFiles.map((f) => _Item(f, null)).toList();
      case HomeSection.convert:
        items = [];
    }
    final q = searchController.text.trim().toLowerCase();
    return items.where((i) {
      if (filter != null && i.kind != filter) return false;
      if (q.isNotEmpty && !i.name.toLowerCase().contains(q)) return false;
      return true;
    }).toList();
  }

  Future<void> _scan({bool addFolder = false}) async {
    var roots = DeviceScanner.defaultRoots();
    if (addFolder) {
      final dir = await FilePicker.getDirectoryPath();
      if (dir == null) return;
      roots = [dir];
    }
    if (isWeb) {
      AppController.instance.showMessage('Scanning the device works in the phone and PC app, not in the browser preview.');
      return;
    }
    if (isAndroid && !await PlatformBridge.hasAllFilesAccess()) {
      if (!mounted) return;
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Allow file access'),
          content: const Text(
            'To find all documents on your phone, PDF Reader needs "All files access".\n\n'
            'On the next screen, turn on the switch for PDF Reader, then come back and tap "Scan" again.',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Continue')),
          ],
        ),
      );
      if (ok == true) await PlatformBridge.requestAllFilesAccess();
      return;
    }
    setState(() => scanning = true);
    try {
      final found = await DeviceScanner.scan(roots);
      if (addFolder) {
        final merged = {...store.deviceFiles, ...found}.toList()
          ..sort((a, b) => p.basename(a).toLowerCase().compareTo(p.basename(b).toLowerCase()));
        store.setDeviceFiles(merged);
      } else {
        store.setDeviceFiles(found);
      }
      AppController.instance.showMessage('Found ${found.length} documents.');
    } catch (_) {
      AppController.instance.showMessage('Scanning failed.');
    } finally {
      if (mounted) setState(() => scanning = false);
    }
  }

  Future<void> _merge() async {
    try {
      final files = await FilePicker.pickFiles(
        dialogTitle: 'Choose the PDFs to merge',
        type: FileType.custom,
        allowedExtensions: const ['pdf'],
      );
      final paths = <String>[
        for (final f in files)
          if (await pathOfPicked(f) case final String path) path,
      ];
      if (paths.isEmpty || !mounted) return;
      await OrganizeScreen.open(context, paths);
    } catch (_) {
      AppController.instance.showMessage('Could not open the files.');
    }
  }

  Future<bool> _confirmExit() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Exit PDF Reader?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Exit')),
        ],
      ),
    );
    return ok == true;
  }

  // ---------------------------------------------------------------- UI

  @override
  Widget build(BuildContext context) {
    return isDesktop ? _buildDesktop(context) : _buildMobile(context);
  }

  Widget _buildMobile(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (searching) {
          setState(() {
            searching = false;
            searchController.clear();
          });
          return;
        }
        if (await _confirmExit()) {
          await SystemNavigator.pop();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: searching
              ? TextField(
                  controller: searchController,
                  autofocus: true,
                  decoration: const InputDecoration(hintText: 'Search by file name', border: InputBorder.none),
                )
              : Text(section == HomeSection.convert ? 'Convert' : 'PDF Reader'),
          actions: [
            if (section != HomeSection.convert)
            IconButton(
              tooltip: searching ? 'Close search' : 'Search',
              icon: Icon(searching ? Icons.close : Icons.search),
              onPressed: () => setState(() {
                searching = !searching;
                if (!searching) searchController.clear();
              }),
            ),
            _moreMenu(),
          ],
        ),
        body: section == HomeSection.convert
            ? const ConvertPanel()
            : Column(
                children: [
                  _filterChips(),
                  if (section == HomeSection.device) _scanBar(),
                  Expanded(child: _list()),
                ],
              ),
        floatingActionButton: section == HomeSection.convert
            ? null
            : FloatingActionButton.extended(
                onPressed: pickAndOpenFiles,
                icon: const Icon(Icons.folder_open),
                label: const Text('Open file'),
              ),
        bottomNavigationBar: NavigationBar(
          selectedIndex: section.index,
          onDestinationSelected: (i) => setState(() {
            section = HomeSection.values[i];
            searching = false;
            searchController.clear();
          }),
          destinations: const [
            NavigationDestination(icon: Icon(Icons.history_rounded), label: 'Recent'),
            NavigationDestination(icon: Icon(Icons.star_border_rounded), selectedIcon: Icon(Icons.star_rounded), label: 'Starred'),
            NavigationDestination(icon: Icon(Icons.folder_outlined), selectedIcon: Icon(Icons.folder), label: 'Files'),
            NavigationDestination(icon: Icon(Icons.swap_horiz_rounded), label: 'Convert'),
          ],
        ),
      ),
    );
  }

  Widget _buildDesktop(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        NavigationRail(
          selectedIndex: section.index,
          labelType: NavigationRailLabelType.all,
          onDestinationSelected: (i) => setState(() => section = HomeSection.values[i]),
          leading: Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: FloatingActionButton(
              tooltip: 'Open file (Ctrl+O)',
              onPressed: pickAndOpenFiles,
              child: const Icon(Icons.folder_open),
            ),
          ),
          destinations: const [
            NavigationRailDestination(icon: Icon(Icons.history), label: Text('Recent')),
            NavigationRailDestination(icon: Icon(Icons.star_border), selectedIcon: Icon(Icons.star), label: Text('Starred')),
            NavigationRailDestination(icon: Icon(Icons.computer), label: Text('All documents')),
            NavigationRailDestination(icon: Icon(Icons.swap_horiz_rounded), label: Text('Convert')),
          ],
        ),
        VerticalDivider(width: 1, color: scheme.outlineVariant),
        Expanded(
          child: section == HomeSection.convert
              ? const ConvertPanel()
              : Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: searchController,
                        decoration: InputDecoration(
                          prefixIcon: const Icon(Icons.search),
                          hintText: 'Search by file name',
                          isDense: true,
                          border: const OutlineInputBorder(),
                          suffixIcon: searchController.text.isEmpty
                              ? null
                              : IconButton(icon: const Icon(Icons.clear), onPressed: searchController.clear),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _moreMenu(),
                  ],
                ),
              ),
              _filterChips(),
              if (section == HomeSection.device) _scanBar(),
              Expanded(child: _list()),
            ],
          ),
        ),
      ],
    );
  }

  Widget _moreMenu() {
    return PopupMenuButton<String>(
      tooltip: 'More',
      onSelected: (v) {
        if (v == 'clear') store.clearRecents();
        if (v == 'bijoy') BijoyScreen.open(context);
        if (v == 'merge') _merge();
        if (v == 'default') setAsDefaultReader(context);
        if (v == 'settings') SettingsScreen.open(context);
        if (v == 'about') {
          showAboutDialog(
            context: context,
            applicationName: 'PDF Reader',
            children: const [Text('A personal, fully offline document reader.\nNo internet, no ads, no tracking.')],
          );
        }
      },
      itemBuilder: (c) => const [
        PopupMenuItem(value: 'merge', child: Text('Merge PDFs')),
        PopupMenuItem(value: 'bijoy', child: Text('Bijoy ↔ Unicode converter')),
        PopupMenuItem(value: 'clear', child: Text('Clear recent list')),
        PopupMenuItem(value: 'default', child: Text('Set as default reader')),
        PopupMenuItem(value: 'settings', child: Text('Settings')),
        PopupMenuItem(value: 'about', child: Text('About')),
      ],
    );
  }

  Widget _filterChips() {
    final kinds = [null, DocKind.pdf, DocKind.word, DocKind.excel, DocKind.powerpoint];
    return SizedBox(
      height: 52,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        children: [
          for (final k in kinds)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                label: Text(k == null ? 'All' : k.label),
                selected: filter == k,
                onSelected: (_) => setState(() => filter = k),
              ),
            ),
        ],
      ),
    );
  }

  Widget _scanBar() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          Expanded(
            child: Text(
              scanning ? 'Scanning…' : '${store.deviceFiles.length} documents found',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          if (scanning) const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
          if (!scanning) ...[
            TextButton.icon(onPressed: () => _scan(), icon: const Icon(Icons.refresh), label: const Text('Scan')),
            if (isDesktop)
              TextButton.icon(
                onPressed: () => _scan(addFolder: true),
                icon: const Icon(Icons.create_new_folder_outlined),
                label: const Text('Add folder'),
              ),
          ],
        ],
      ),
    );
  }

  Widget _list() {
    final items = _items;
    if (items.isEmpty) {
      final msg = switch (section) {
        HomeSection.recent => 'No recent files yet.\nTap "Open file" to open a document.',
        HomeSection.starred => 'No starred files.\nTap the star next to a file to add it here.',
        HomeSection.device => 'Tap "Scan" to find all documents on this device.',
        HomeSection.convert => '',
      };
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                isWeb && section == HomeSection.recent
                    ? 'Browser preview\n\nOpen a PDF, Word, Excel or PowerPoint file from your computer, or try a sample.\n'
                        'Files stay in your browser and are not uploaded.'
                    : msg,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyLarge,
              ),
              if (isWeb && section == HomeSection.recent) ...[
                const SizedBox(height: 16),
                FilledButton.icon(onPressed: openSamplePdf, icon: const Icon(Icons.picture_as_pdf), label: const Text('Try a sample PDF')),
              ],
            ],
          ),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 96),
      itemCount: items.length,
      itemBuilder: (c, i) => _tile(items[i]),
    );
  }

  Widget _tile(_Item item) {
    final fav = store.isFavorite(item.path);
    final subtitle = [
      if (item.when != null) _formatDate(item.when!),
      p.dirname(item.path),
    ].join('  ·  ');
    return ListTile(
      leading: Icon(item.kind.icon, color: item.kind.color, size: 32),
      title: Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
      onTap: () => AppController.instance.open(item.path),
      onLongPress: () => _itemMenu(item),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: fav ? 'Remove star' : 'Star',
            icon: Icon(fav ? Icons.star : Icons.star_border, color: fav ? Colors.amber : null),
            onPressed: () => store.toggleFavorite(item.path),
          ),
          if (section == HomeSection.recent)
            IconButton(
              tooltip: 'Remove from recent',
              icon: const Icon(Icons.close),
              onPressed: () => store.removeRecent(item.path),
            ),
        ],
      ),
    );
  }

  void _itemMenu(_Item item) {
    showModalBottomSheet<void>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(title: Text(item.name), subtitle: Text(item.path)),
            ListTile(
              leading: const Icon(Icons.open_in_new),
              title: const Text('Open'),
              onTap: () {
                Navigator.pop(c);
                AppController.instance.open(item.path);
              },
            ),
            ListTile(
              leading: Icon(store.isFavorite(item.path) ? Icons.star : Icons.star_border),
              title: Text(store.isFavorite(item.path) ? 'Remove star' : 'Star'),
              onTap: () {
                Navigator.pop(c);
                store.toggleFavorite(item.path);
              },
            ),
            if (section == HomeSection.recent)
              ListTile(
                leading: const Icon(Icons.close),
                title: const Text('Remove from recent'),
                onTap: () {
                  Navigator.pop(c);
                  store.removeRecent(item.path);
                },
              ),
          ],
        ),
      ),
    );
  }

  static String _formatDate(DateTime d) {
    final now = DateTime.now();
    final two = (int v) => v.toString().padLeft(2, '0');
    if (d.year == now.year && d.month == now.month && d.day == now.day) {
      return 'Today ${two(d.hour)}:${two(d.minute)}';
    }
    return '${d.day}/${d.month}/${d.year}';
  }
}

class _Item {
  _Item(this.path, this.when);
  final String path;
  final DateTime? when;
  String get name => p.basename(path);
  DocKind get kind => docKindOf(path);
}
