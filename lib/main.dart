import 'dart:async';
import 'dart:io' show exit;
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/services.dart' show BrowserContextMenu;
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

import 'app_controller.dart';
import 'screens/desktop_shell.dart';
import 'screens/home_screen.dart';
import 'services/platform_bridge.dart';
import 'services/single_instance.dart';
import 'services/store.dart';
import 'services/updater.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  final initialArg = args.isNotEmpty ? args.first : null;

  if (isWindows) {
    final primary = await SingleInstance.ensure(initialArg);
    if (!primary) exit(0);
  }

  // Browser preview: let the app show its own right-click menu instead of the browser's.
  if (isWeb) await BrowserContextMenu.disableContextMenu();

  await pdfrxFlutterInitialize();
  await Store.instance.init();
  PlatformBridge.init();

  // Show a friendly message instead of crashing on unexpected errors.
  FlutterError.onError = (details) {
    FlutterError.presentError(details);
  };

  PlatformDispatcher.instance.onError = (error, stack) {
    debugPrint('Unhandled error: $error\n$stack');
    return true;
  };

  runApp(PdfReaderApp(initialArg: initialArg));
}

class PdfReaderApp extends StatefulWidget {
  const PdfReaderApp({super.key, this.initialArg});
  final String? initialArg;

  @override
  State<PdfReaderApp> createState() => _PdfReaderAppState();
}

class _PdfReaderAppState extends State<PdfReaderApp> {
  StreamSubscription<String>? _sub;

  @override
  void initState() {
    super.initState();
    _sub = PlatformBridge.incomingFiles.listen((path) => AppController.instance.open(path));
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final initial = widget.initialArg ?? await PlatformBridge.initialFile();
      if (initial != null && initial.isNotEmpty) {
        await AppController.instance.open(initial);
      }
      // Look for a newer version on GitHub (silently skipped when offline).
      await Future<void>.delayed(const Duration(seconds: 2));
      final ctx = navigatorKey.currentContext;
      if (ctx != null) unawaited(Updater.checkOnStartup(() => navigatorKey.currentContext ?? ctx));
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final seed = const Color(0xFFD93025);
    return MaterialApp(
      title: 'PDF Reader',
      debugShowCheckedModeBanner: false,
      navigatorKey: navigatorKey,
      scaffoldMessengerKey: scaffoldMessengerKey,
      themeMode: ThemeMode.system,
      theme: _theme(ColorScheme.fromSeed(seedColor: seed)),
      darkTheme: _theme(ColorScheme.fromSeed(seedColor: seed, brightness: Brightness.dark)),
      home: isDesktop ? const DesktopShell() : const HomeScreen(),
    );
  }
}

/// App theme with a slim, clean bottom bar.
ThemeData _theme(ColorScheme scheme) {
  return ThemeData(
    colorScheme: scheme,
    useMaterial3: true,
    navigationBarTheme: NavigationBarThemeData(
      height: 58,
      elevation: 0,
      backgroundColor: scheme.surfaceContainer,
      indicatorColor: scheme.primaryContainer,
      indicatorShape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          size: 21,
          color: states.contains(WidgetState.selected) ? scheme.onPrimaryContainer : scheme.onSurfaceVariant,
        ),
      ),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => TextStyle(
          fontSize: 11,
          letterSpacing: 0.2,
          fontWeight: states.contains(WidgetState.selected) ? FontWeight.w600 : FontWeight.w500,
          color: states.contains(WidgetState.selected) ? scheme.onSurface : scheme.onSurfaceVariant,
        ),
      ),
    ),
    bottomAppBarTheme: BottomAppBarThemeData(color: scheme.surfaceContainer, elevation: 0, height: 56),
  );
}
