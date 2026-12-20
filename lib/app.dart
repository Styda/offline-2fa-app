import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart' show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:material_ui/material_ui.dart';

import 'state/app_controller.dart';
import 'state/app_settings.dart';

import 'ui/create_vault_page.dart';
import 'ui/unlock_page.dart';
import 'ui/vault_page.dart';

class AppScope extends InheritedNotifier<AppController> {
  const AppScope({super.key, required AppController controller, required super.child})
      : super(notifier: controller);

  static AppController of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<AppScope>();
    return scope!.notifier!;
  }

  static AppController read(BuildContext context) {
    final scope = context.getInheritedWidgetOfExactType<AppScope>();
    return scope!.notifier!;
  }
}

class Offline2FaApp extends StatefulWidget {
  const Offline2FaApp({super.key, required this.controller});

  final AppController controller;

  @override
  State<Offline2FaApp> createState() => _Offline2FaAppState();
}

class _Offline2FaAppState extends State<Offline2FaApp> {
  final GlobalKey<ScaffoldMessengerState> _messengerKey =
      GlobalKey<ScaffoldMessengerState>();
  int _lastStatusSerial = 0;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onControllerChanged);
    unawaited(widget.controller.init());
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    super.dispose();
  }

  void _onControllerChanged() {
    final controller = widget.controller;
    if (controller.statusSerial == _lastStatusSerial) {
      return;
    }
    _lastStatusSerial = controller.statusSerial;
    final key = controller.statusKey;
    if (key == null) {
      return;
    }
    final args = List<Object?>.of(controller.statusArgs);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final messenger = _messengerKey.currentState;
      if (messenger == null) {
        return;
      }
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        SnackBar(
          content: Text(controller.text.fmt(key, args)),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 3),
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) {
        final controller = widget.controller;
        final locale = Locale(controller.resolvedLanguageCode);
        const seed = Color(0xFF2563EB);
        return AppScope(
          controller: controller,
          child: MaterialApp(
            scaffoldMessengerKey: _messengerKey,
            debugShowCheckedModeBanner: false,
            onGenerateTitle: (context) => controller.text['appTitle'],
            theme: ThemeData(
              useMaterial3: true,
              colorScheme: ColorScheme.fromSeed(seedColor: seed),
            ),
            darkTheme: ThemeData(
              useMaterial3: true,
              colorScheme: ColorScheme.fromSeed(
                seedColor: seed,
                brightness: Brightness.dark,
              ),
            ),
            themeMode: switch (controller.settings.themeMode) {
              AppThemeMode.light => ThemeMode.light,
              AppThemeMode.dark => ThemeMode.dark,
              AppThemeMode.system => ThemeMode.system,
            },
            locale: locale,
            supportedLocales: const [Locale('en'), Locale('zh')],
            localizationsDelegates: const [
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            builder: (context, child) {
              return Listener(
                behavior: HitTestBehavior.translucent,
                onPointerDown: (_) => controller.registerUserActivity(),
                onPointerMove: (_) => controller.registerUserActivity(),
                onPointerSignal: (_) => controller.registerUserActivity(),
                child: child ?? const SizedBox.shrink(),
              );
            },
            home: const AppRoot(),
          ),
        );
      },
    );
  }
}

class AppRoot extends StatelessWidget {
  const AppRoot({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    switch (controller.phase) {
      case VaultPhase.loading:
        return _LoadingPage(controller: controller);
      case VaultPhase.noVault:
        return const CreateVaultPage();
      case VaultPhase.locked:
        return const UnlockPage();
      case VaultPhase.unlocked:
        return const VaultPage();
    }
  }
}

class _LoadingPage extends StatelessWidget {
  const _LoadingPage({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 16),
            Text(controller.text['loading']),
          ],
        ),
      ),
    );
  }
}
