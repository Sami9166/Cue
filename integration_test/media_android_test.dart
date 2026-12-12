import 'dart:io';

import 'package:cue/media/cue_media.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('saveVideo puts a file in Movies/Cue, names stay unique', (t) async {
    final tmp = File('${Directory.systemTemp.path}/cue_media_test.mp4')..writeAsBytesSync(List.filled(2048, 7));
    final media = PluginCueMedia();
    final name = 'cue_test_${DateTime.now().millisecondsSinceEpoch}';

    final a = await media.saveVideo(tmp.path, name);
    final b = await media.saveVideo(tmp.path, name);

    expect(a.uri, startsWith('content://'));
    expect(a.name, name);
    expect(b.name, isNot(name), reason: 'MediaStore keeps names unique');
    expect(await media.exists(a.uri), isTrue);
    expect(await media.exists('content://media/external/video/media/999999999'), isFalse);
    expect(tmp.existsSync(), isTrue, reason: 'the temp file is kept until the take record is saved');
  });
}
