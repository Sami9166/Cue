import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/app.dart';
import 'ui/onboarding/onboarding_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Portrait app; the shooting screens switch to landscape themselves.
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  final onboarded = await readOnboarded();
  runApp(ProviderScope(overrides: [onboardedProvider.overrideWithValue(onboarded)], child: const CueApp()));
}
