import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/app.dart';
import 'app/theme_mode.dart';
import 'ui/onboarding/onboarding_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(
      const ['Supertonic 3 음성 모델 이용 약관'],
      'Cue의 상대역 음성 모델 사용에는 아래 BigScience Open RAIL-M 약관이 적용됩니다. '
      'Section III 5항과 Attachment A의 이용 제한을 준수해야 합니다.\n\n'
      '${await rootBundle.loadString('assets/voice/NOTICE')}\n\n'
      '${await rootBundle.loadString('assets/voice/LICENSE')}',
    );
    yield LicenseEntryWithLineBreaks(
      const ['ONNX Runtime 음성 합성 엔진'],
      await rootBundle.loadString('assets/voice/LICENSE-ENGINE'),
    );
  });
  // Portrait app; the shooting screens switch to landscape themselves.
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  final onboarded = await readOnboarded();
  final mode = await readThemeMode();
  syncLaunchTheme(mode);
  runApp(ProviderScope(overrides: [
    onboardedProvider.overrideWithValue(onboarded),
    themeModeProvider.overrideWith(() => CueThemeMode(mode)),
  ], child: const CueApp()));
}
