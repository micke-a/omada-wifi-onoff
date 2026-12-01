import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/app_theme.dart';
import 'providers/diagnostics.dart';
import 'providers/providers.dart';
import 'router/app_router.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // Network failures are surfaced to the user with a retry button rather
  // than retried silently in the background. Every failure is also recorded
  // in the on-device error log (About → Error log).
  final container = ProviderContainer(
    retry: (_, _) => null,
    observers: const [ErrorLogObserver()],
  );
  void report(Object error, StackTrace? stack) {
    try {
      container.read(errorReporterProvider).report(error, stack, source: 'App');
    } on Object {
      // Ignore: reporting must never crash the app.
    }
  }

  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    report(details.exception, details.stack);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    report(error, stack);
    return true;
  };

  runApp(UncontrolledProviderScope(container: container, child: const OmadaWifiApp()));
}

class OmadaWifiApp extends ConsumerWidget {
  const OmadaWifiApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Wait for saved settings so the router's first redirect is correct.
    final settingsLoaded = ref.watch(settingsProvider.select((s) => s.hasValue || s.hasError));
    if (!settingsLoaded) {
      return MaterialApp(
        theme: lightTheme(),
        darkTheme: darkTheme(),
        home: const Scaffold(body: Center(child: CircularProgressIndicator())),
      );
    }
    return MaterialApp.router(
      title: 'Wi-Fi Switch for Omada',
      theme: lightTheme(),
      darkTheme: darkTheme(),
      themeMode: ThemeMode.system,
      routerConfig: ref.watch(appRouterProvider),
    );
  }
}
