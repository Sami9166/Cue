import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../import/import_queue.dart';
import '../common/widgets.dart';

/// Opens the file picker and sends the picked files to the import queue.
/// Shared by this screen and the home "파일에서" tile.
Future<void> pickScriptFiles(BuildContext context, WidgetRef ref) async {
  final picked = await FilePicker.pickFiles(
    type: FileType.custom,
    allowedExtensions: const ['hwp', 'hwpx', 'docx', 'pdf', 'txt', 'jpg', 'jpeg', 'png', 'webp', 'heic'],
  );
  if (picked.isEmpty || !context.mounted) return; // cancelled: keep current input
  final files = [for (final f in picked) ImportSource(f.name, await f.readAsBytes())];
  if (!context.mounted) return;
  ref.read(importQueueProvider.notifier).addFiles(files); // extraction continues on the queue screen
  context.push('/import/queue');
}

class ImportScreen extends ConsumerStatefulWidget {
  const ImportScreen({super.key, this.paste = false});

  /// Opened from the home "붙여넣기" tile: focus the paste box.
  final bool paste;
  @override
  ConsumerState<ImportScreen> createState() => _ImportScreenState();
}

class _ImportScreenState extends ConsumerState<ImportScreen> {
  final _title = TextEditingController();
  final _text = TextEditingController();
  String? _error;

  Future<void> _pick() => pickScriptFiles(context, ref);

  void _paste() {
    try {
      final id = ref.read(importQueueProvider.notifier).addPasted(_title.text, _text.text);
      context.push('/import/$id/check');
    } on ArgumentError catch (e) {
      setState(() => _error = e.message as String);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const CueBar(title: '대본 올리기'),
      body: ListView(padding: const EdgeInsets.fromLTRB(22, 6, 22, 24), children: [
        // .drop
        Material(
          color: const Color(0xFFFAFBF8),
          borderRadius: BorderRadius.circular(CueRadius.lg),
          child: InkWell(
            borderRadius: BorderRadius.circular(CueRadius.lg),
            onTap: _pick,
            child: DashedBox(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 26, horizontal: 20),
                child: Column(children: [
                  const CueIcon('file', size: 30),
                  const SizedBox(height: 10),
                  Text('파일 선택', style: cue(17, weight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  Text('HWP, HWPX, DOCX, PDF, TXT, 사진', textAlign: TextAlign.center, style: cue(13.5, color: CueColors.muted, height: 1.7)),
                ]),
              ),
            ),
          ),
        ),
        // .or
        Padding(
          padding: const EdgeInsets.only(top: 22, bottom: 14),
          child: Row(children: [
            const Expanded(child: Divider()),
            Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: Text('또는', style: cue(13, color: CueColors.muted))),
            const Expanded(child: Divider()),
          ]),
        ),
        CueField(label: '대본 이름 *', controller: _title, hint: '예: 여름이 끝나기 전에', fieldKey: const Key('pasteTitle')),
        CueField(label: '대본 붙여넣기', controller: _text, hint: '여기에 붙여넣기', minLines: 6, maxLines: 12, error: _error, fieldKey: const Key('pasteText'), autofocus: widget.paste),
        CueButton('이 글로 올리기', onPressed: _paste),
      ]),
    );
  }
}
