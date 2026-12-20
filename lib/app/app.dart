import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'router.dart';
import 'theme.dart';
import 'theme_mode.dart';
import '../data/providers.dart';
import '../data/trash.dart';
import '../import/import_queue.dart';
import '../schedule/dday_reminders.dart';
import '../ui/common/launch_reveal.dart';

class CueApp extends ConsumerStatefulWidget {
  const CueApp({super.key});

  @override
  ConsumerState<CueApp> createState() => _CueAppState();
}

class _CueAppState extends ConsumerState<CueApp> with WidgetsBindingObserver {
  late final DdayReminders _reminders;
  bool? _night;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ref.read(importQueueProvider.notifier).connect(ref.read(databaseProvider));
    _reminders = ref.read(ddayRemindersProvider);
    _reminders.listenForOpen(_openReminder);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_resume());
    });
  }

  Future<void> _openReminder() async {
    final day = await _reminders.takeOpenedDay();
    if (mounted && day != null)
      ref.read(routerProvider).go('/schedule?day=$day');
  }

  Future<void> _resume() async {
    await _openReminder();
    if (!mounted) return;
    try {
      await Trash.purgeExpired(await ref.read(databaseProvider));
    } catch (error) {
      debugPrint('Cue trash cleanup: $error');
    }
    if (mounted) await _reminders.sync(ref.read(scheduleRepositoryProvider));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_resume());
  }

  @override
  void didChangePlatformBrightness() => setState(() {});

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _reminders.stopListening();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mode = ref.watch(themeModeProvider);
    CueColors.night =
        mode == ThemeMode.dark ||
        (mode == ThemeMode.system &&
            WidgetsBinding.instance.platformDispatcher.platformBrightness ==
                Brightness.dark);
    if (_night != null && _night != CueColors.night) {
      // Widgets read CueColors while building, and const ones would not rebuild on their own.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        void rebuild(Element e) => e
          ..markNeedsBuild()
          ..visitChildren(rebuild);
        if (mounted) (context as Element).visitChildren(rebuild);
      });
    }
    _night = CueColors.night;
    return MaterialApp.router(
      title: 'Cue',
      debugShowCheckedModeBanner: false,
      theme: cueTheme(),
      routerConfig: ref.watch(routerProvider),
      builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
        value: CueColors.night
            ? SystemUiOverlayStyle.light
            : SystemUiOverlayStyle.dark,
        child: LaunchReveal(child: child ?? const SizedBox.shrink()),
      ),
      locale: const Locale('ko'),
      supportedLocales: const [Locale('ko'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
    );
  }
}
