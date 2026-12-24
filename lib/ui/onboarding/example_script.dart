import 'package:flutter/foundation.dart' show listEquals;
import 'package:shared_preferences/shared_preferences.dart';

import '../../data/repositories.dart';
import '../../domain/script.dart';
import '../../parse/script_parser.dart';
import 'onboarding_sample.dart';

const _exampleScriptKey = 'onboarding.exampleScriptId.v2';

/// The example script, added once and reused after. Its practice lines are
/// picked and its first scene is marked opened, ready to read.
Future<Script> openExampleScript(ScriptRepository repository) async {
  final preferences = await SharedPreferences.getInstance();
  final storedId = preferences.getString(_exampleScriptKey);
  var script = storedId == null ? null : await repository.getScript(storedId);

  if (script == null) {
    final sample = createOnboardingSampleScript();
    // The script is saved before its id is remembered. If the app stopped
    // in between, reuse that copy instead of adding a second one.
    for (final summary in await repository.listScripts()) {
      if (summary.title != sample.title) continue;
      final found = await repository.getScript(summary.id);
      if (found != null &&
          found.sourceName == sample.sourceName &&
          listEquals([for (final p in found.paragraphs) p.text], sample.paragraphs)) {
        script = found;
        break;
      }
    }
    script ??= await repository.createScript(sample);
    await preferences.setString(_exampleScriptKey, script.id);
  }

  final sampleLines = {
    for (final paragraph in script.paragraphs)
      if (speakerMark(paragraph.text)?.name == onboardingPracticeSpeaker) paragraph.id: true,
  };
  if (sampleLines.isNotEmpty && !script.paragraphs.any((paragraph) => paragraph.picked)) {
    await repository.setPicked(script.id, sampleLines);
  }
  await repository.markOpened(script.id, script.scenes.first.id);
  return script;
}
