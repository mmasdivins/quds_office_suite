import 'dart:async';

import 'package:crisp_link_safety_flutter/crisp_link_safety_flutter.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'sample_library.dart';
import 'studio_background_sync.dart';
import 'studio_data_root.dart';
import 'studio_diagnostics.dart';
import 'studio_fonts.dart';
import 'studio_licenses.dart';
import 'studio_window.dart';
import 'suite_workspace.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  PaintingBinding.instance.imageCache
    ..maximumSize = 160
    ..maximumSizeBytes = 32 * 1024 * 1024;
  registerStudioLicenses();
  await initializeStudioDataRoot();
  installStudioDiagnostics();
  await StudioWindow.bootstrap();
  await Future.wait<void>([
    StudioFonts.register(),
    if (kIsWeb) BrowserContextMenu.disableContextMenu(),
  ]);
  await SampleLibrary.preload();
  runApp(const QudsOfficeStudioApp());
}

class QudsOfficeStudioApp extends StatefulWidget {
  const QudsOfficeStudioApp({super.key, this.home});

  /// The workspace to show; defaults to the ordinary [SuiteWorkspace].
  final Widget? home;

  @override
  State<QudsOfficeStudioApp> createState() => _QudsOfficeStudioAppState();
}

class _QudsOfficeStudioAppState extends State<QudsOfficeStudioApp> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    unawaited(LinkSafetyController.instance.start());
    unawaited(StudioBackgroundSyncService.instance.ensureStarted());
    _lifecycle = AppLifecycleListener(
      onResume: () => unawaited(LinkSafetyController.instance.resume()),
      onPause: LinkSafetyController.instance.pause,
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    LinkSafetyController.instance.pause();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'CrispOffice',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        fontFamily: 'Liberation Sans',
        fontFamilyFallback: const <String>['Noto Naskh Arabic', 'Tajawal'],
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF2B579A)),
      ),
      builder: (BuildContext context, Widget? child) {
        return StudioWindow.wrap(child ?? const SizedBox.shrink());
      },
      home: widget.home ?? const SuiteWorkspace(),
    );
  }
}
