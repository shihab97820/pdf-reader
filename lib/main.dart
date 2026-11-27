import 'dart:async';
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart';

import 'app_controller.dart';
import 'screens/desktop_shell.dart';
import 'screens/home_screen.dart';
import 'services/platform_bridge.dart';
import 'services/single_instance.dart';
import 'services/store.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  final initialArg = args.isNotEmpty ? args.first : null;

  if (Platform.isWindows) {
    final primary = await SingleInstance.ensure(initialArg);
    if (!primary) exit(0);
    await windowManager.ensureInitialized();
    SingleInstance.onActivate = () async {
      try {
        if (await windowManager.isMinimized()) await windowManager.restore();
        await windowManager.show();
        await windowManager.focus();
      } catch (_) {}
    };
    unawaited(
      windowManager.waitUntilReadyToShow(
        const WindowOptions(title: 'PDF Reader', minimumSize: Size(640, 480)),
        () async {
          await windowManager.show();
          await windowManager.focus();
        },
      ),
    );
  }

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
      theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: seed), useMaterial3: true),
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: seed, brightness: Brightness.dark),
        useMaterial3: true,
      ),
      home: isDesktop ? const DesktopShell() : const HomeScreen(),
    );
  }
}
