import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'platform_info.dart';

/// The installed version. GitHub Actions passes it in with --dart-define=APP_VERSION=x.y.z.
const appVersion = String.fromEnvironment('APP_VERSION', defaultValue: '0.0.0');

class ReleaseInfo {
  ReleaseInfo(this.version, {this.apkUrl, this.zipUrl, this.setupUrl});
  final String version;
  final String? apkUrl;
  final String? zipUrl;
  final String? setupUrl;
}

/// Checks GitHub for a newer release and installs it. Works without internet too: then it
/// simply does nothing (when the app opens) or says it could not check (from Settings).
class Updater {
  Updater._();

  static const _latestUrl = 'https://api.github.com/repos/shihab97820/pdf-reader/releases/latest';
  static const _channel = MethodChannel('pdfreader/intent');

  /// Updates only work in the real Android and Windows apps built by GitHub Actions.
  static bool get supported => (isAndroid || isWindows) && appVersion != '0.0.0';

  static bool _busy = false;

  // ------------------------------------------------------------------ checking

  /// Compares "1.2.10" style versions. Returns >0 if [a] is newer than [b].
  static int compareVersions(String a, String b) {
    List<int> parts(String v) =>
        v.replaceFirst(RegExp(r'^[vV]'), '').split(RegExp(r'[.+-]')).map((s) => int.tryParse(s) ?? 0).toList();
    final x = parts(a), y = parts(b);
    for (var i = 0; i < 3; i++) {
      final d = (i < x.length ? x[i] : 0) - (i < y.length ? y[i] : 0);
      if (d != 0) return d;
    }
    return 0;
  }

  static Future<ReleaseInfo?> fetchLatest() async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      final req = await client.getUrl(Uri.parse(_latestUrl)).timeout(const Duration(seconds: 8));
      req.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
      req.headers.set(HttpHeaders.userAgentHeader, 'pdf-reader-app');
      final res = await req.close().timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) return await _fetchLatestNoApi();
      final body = await res.transform(utf8.decoder).join().timeout(const Duration(seconds: 15));
      final j = jsonDecode(body) as Map<String, dynamic>;
      final tag = (j['tag_name'] as String?) ?? '';
      String? asset(bool Function(String name) test) {
        for (final a in (j['assets'] as List? ?? const [])) {
          final name = (a as Map)['name'] as String? ?? '';
          if (test(name.toLowerCase())) return a['browser_download_url'] as String?;
        }
        return null;
      }

      return ReleaseInfo(
        tag.replaceFirst(RegExp(r'^[vV]'), ''),
        apkUrl: asset((n) => n.contains('arm64') && n.endsWith('.apk')) ?? asset((n) => n.endsWith('.apk')),
        zipUrl: asset((n) => n.contains('portable') && n.endsWith('.zip')),
        setupUrl: asset((n) => n.contains('setup') && n.endsWith('.exe')),
      );
    } catch (_) {
      return _fetchLatestNoApi();
    } finally {
      client.close(force: true);
    }
  }


  /// Fallback when the GitHub API is unreachable or rate-limited: read the
  /// redirect of /releases/latest and build the known asset URLs.
  static Future<ReleaseInfo?> _fetchLatestNoApi() async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      final req = await client
          .getUrl(Uri.parse(
              'https://github.com/shihab97820/pdf-reader/releases/latest'))
          .timeout(const Duration(seconds: 8));
      req.followRedirects = false;
      req.headers.set(HttpHeaders.userAgentHeader, 'pdf-reader-app');
      final res = await req.close().timeout(const Duration(seconds: 10));
      final location = res.headers.value(HttpHeaders.locationHeader) ?? '';
      await res.drain<void>();
      final match = RegExp(r'/tag/v?([0-9]+\.[0-9]+\.[0-9]+)').firstMatch(location);
      if (match == null) return null;
      final version = match.group(1)!;
      const base =
          'https://github.com/shihab97820/pdf-reader/releases/download';
      return ReleaseInfo(
        version,
        apkUrl: '$base/v$version/PDF-Reader-Android-arm64.apk',
        zipUrl: '$base/v$version/PDF-Reader-Windows-Portable.zip',
        setupUrl: '$base/v$version/PDF-Reader-Windows-Setup.exe',
      );
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// Called once when the app opens. Silent when offline or already up to date.
  static Future<void> checkOnStartup(BuildContext Function() context) async {
    if (!supported) return;
    final latest = await fetchLatest();
    if (latest == null || compareVersions(latest.version, appVersion) <= 0) return;
    final ctx = context();
    if (!ctx.mounted) return;
    await showUpdateDialog(ctx, latest);
  }

  /// "Check for updates" in Settings.
  static Future<void> checkManually(BuildContext context) async {
    if (!supported) {
      _snack(context, 'Updates are available in the Android and Windows app.');
      return;
    }
    _snack(context, 'Checking for updates…');
    final latest = await fetchLatest();
    if (!context.mounted) return;
    if (latest == null) {
      _snack(context, 'Could not check for updates. Please check your internet connection.');
      return;
    }
    if (compareVersions(latest.version, appVersion) <= 0) {
      _snack(context, 'You have the latest version ($appVersion).');
      return;
    }
    ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
    await showUpdateDialog(context, latest);
  }

  static void _snack(BuildContext context, String text) {
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  static Future<void> showUpdateDialog(BuildContext context, ReleaseInfo info) async {
    if (_busy) return;
    final go = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('New update available (version ${info.version})'),
        content: Text('You have version $appVersion. Your files, recent list and settings are kept.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Later')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Update now')),
        ],
      ),
    );
    if (go != true || !context.mounted) return;
    _busy = true;
    try {
      if (isAndroid) {
        await _updateAndroid(context, info);
      } else if (isWindows) {
        await _updateWindows(context, info);
      }
    } finally {
      _busy = false;
    }
  }

  // ------------------------------------------------------------------ downloading

  /// Downloads [url] to [target] with a progress dialog. Returns false if cancelled or failed.
  /// The phone Back button (or "Cancel") stops the download.
  static Future<bool> _download(BuildContext context, String url, File target, String title) async {
    final progress = ValueNotifier<double?>(null);
    var cancelled = false;
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    var dialogOpen = true;

    void close() {
      if (dialogOpen && context.mounted) {
        dialogOpen = false;
        Navigator.of(context, rootNavigator: true).pop();
      }
    }

    unawaited(showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (c) => PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          cancelled = true;
          client.close(force: true);
        },
        child: AlertDialog(
          title: Text(title),
          content: ValueListenableBuilder<double?>(
            valueListenable: progress,
            builder: (_, v, _) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                LinearProgressIndicator(value: v),
                const SizedBox(height: 10),
                Text(v == null ? 'Starting…' : '${(v * 100).toStringAsFixed(0)}%'),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                cancelled = true;
                client.close(force: true);
              },
              child: const Text('Cancel'),
            ),
          ],
        ),
      ),
    ).whenComplete(() => dialogOpen = false));

    try {
      await target.parent.create(recursive: true);
      final req = await client.getUrl(Uri.parse(url));
      req.headers.set(HttpHeaders.userAgentHeader, 'pdf-reader-app');
      final res = await req.close();
      if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}');
      final total = res.contentLength;
      var received = 0;
      final sink = target.openWrite();
      try {
        await for (final chunk in res) {
          if (cancelled) break;
          sink.add(chunk);
          received += chunk.length;
          if (total > 0) progress.value = received / total;
        }
      } finally {
        await sink.close();
      }
      if (cancelled || (total > 0 && received != total)) {
        if (target.existsSync()) await target.delete();
        close();
        if (context.mounted && !cancelled) _snack(context, 'The download was interrupted. Please try again.');
        return false;
      }
      close();
      return true;
    } catch (_) {
      close();
      if (target.existsSync()) await target.delete();
      if (context.mounted && !cancelled) {
        _snack(context, 'Could not download the update. Please check your internet connection.');
      }
      return false;
    } finally {
      client.close(force: true);
    }
  }

  // ------------------------------------------------------------------ Android

  static Future<void> _updateAndroid(BuildContext context, ReleaseInfo info) async {
    final url = info.apkUrl;
    if (url == null) {
      _snack(context, 'This update has no Android file.');
      return;
    }
    final dir = Directory(p.join((await getTemporaryDirectory()).path, 'opened'));
    // Remove older downloaded updates.
    if (dir.existsSync()) {
      for (final f in dir.listSync().whereType<File>()) {
        if (f.path.toLowerCase().endsWith('.apk')) {
          try {
            f.deleteSync();
          } catch (_) {}
        }
      }
    }
    final name = 'PDF-Reader-${info.version}.apk';
    final file = File(p.join(dir.path, name));
    if (!context.mounted) return;
    if (!await _download(context, url, file, 'Downloading update ${info.version}')) return;
    if (!context.mounted) return;
    await _installApk(context, name);
  }

  static Future<void> _installApk(BuildContext context, String name) async {
    final r = await _channel.invokeMethod<String>('installApk', name);
    if (r == 'ok' || !context.mounted) return;
    if (r != 'needPermission') {
      _snack(context, 'Could not open the installer.');
      return;
    }
    // Android asks once: allow PDF Reader to install its own updates.
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Allow installing updates'),
        content: const Text(
          'To install the update, Android needs your permission once.\n\n'
          'On the next screen, turn on "Allow from this source", then press Back to return here.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Open settings')),
        ],
      ),
    );
    if (ok != true) return;
    final back = Completer<void>();
    final listener = AppLifecycleListener(onResume: () {
      if (!back.isCompleted) back.complete();
    });
    await _channel.invokeMethod('openInstallSettings');
    await back.future.timeout(const Duration(minutes: 5), onTimeout: () {});
    listener.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 400));
    final again = await _channel.invokeMethod<String>('installApk', name);
    if (again == 'needPermission' && context.mounted) {
      _snack(context, 'Permission was not given, so the update was not installed.');
    }
  }

  // ------------------------------------------------------------------ Windows

  static Future<void> _updateWindows(BuildContext context, ReleaseInfo info) async {
    final exe = Platform.resolvedExecutable;
    final appDir = File(exe).parent.path;
    final tmp = Directory(p.join((await getTemporaryDirectory()).path, 'pdf_reader_update'));
    if (tmp.existsSync()) {
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    }

    var writable = false;
    try {
      final t = File(p.join(appDir, '.update_test'));
      t.writeAsStringSync('x');
      t.deleteSync();
      writable = true;
    } catch (_) {}

    if (writable && info.zipUrl != null) {
      final zip = File(p.join(tmp.path, 'PDF-Reader-${info.version}.zip'));
      if (!context.mounted) return;
      if (!await _download(context, info.zipUrl!, zip, 'Downloading update ${info.version}')) return;
      String q(String s) => "'${s.replaceAll("'", "''")}'";
      final script = File(p.join(tmp.path, 'update.ps1'));
      await script.writeAsString('''
\$ErrorActionPreference = 'SilentlyContinue'
Wait-Process -Id $pid -Timeout 60
Start-Sleep -Milliseconds 800
\$extract = ${q(p.join(tmp.path, 'extract'))}
Expand-Archive -LiteralPath ${q(zip.path)} -DestinationPath \$extract -Force
\$src = Join-Path \$extract 'PDF Reader'
if (-not (Test-Path \$src)) { \$src = \$extract }
robocopy \$src ${q(appDir)} /E /R:5 /W:1 /NFL /NDL /NJH /NJS /NP | Out-Null
Start-Process -FilePath ${q(exe)}
''');
      await Process.start(
        'powershell.exe',
        ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', script.path],
        mode: ProcessStartMode.detached,
      );
      exit(0);
    }

    // The app folder cannot be changed (e.g. installed for all users): run the new installer.
    if (info.setupUrl == null) {
      if (context.mounted) _snack(context, 'This update has no Windows file.');
      return;
    }
    final setup = File(p.join(tmp.path, 'PDF-Reader-Setup-${info.version}.exe'));
    if (!context.mounted) return;
    if (!await _download(context, info.setupUrl!, setup, 'Downloading update ${info.version}')) return;
    await Process.start(setup.path, const ['/SILENT', '/CLOSEAPPLICATIONS', '/RESTARTAPPLICATIONS'], mode: ProcessStartMode.detached);
    exit(0);
  }
}
