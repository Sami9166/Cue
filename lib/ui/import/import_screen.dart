import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../import/extract/extractor.dart';
import '../../import/import_queue.dart';
import '../common/widgets.dart';

/// Opens the file picker and sends the picked files to the import queue.
/// Shared by this screen and the home "파일에서" tile.
Future<void> pickScriptFiles(BuildContext context, WidgetRef ref, {String? targetId}) async {
  const formats = ['hwp', 'hwpx', 'docx', 'pdf', 'txt', 'jpg', 'jpeg', 'png', 'webp', 'heic'];
  final picked = targetId == null
      ? await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: formats)
      : [?await FilePicker.pickFile(type: FileType.custom, allowedExtensions: formats)];
  if (picked.isEmpty || !context.mounted) return; // cancelled: keep current input
  if (picked.length > maxImportFiles) {
    return toast(context, '파일은 한 번에 $maxImportFiles개까지 선택할 수 있어요.');
  }
  final files = [
    for (final f in picked)
      ImportSource.lazy(f.name, () async {
        if ((await f.length() ?? 0) > maxImportBytes) {
          throw const ExtractionException(ExtractionFailure.tooLarge);
        }
        return f.readAsBytes();
      }, path: f.path),
  ];
  ref.read(importQueueProvider.notifier).addFiles(files, targetId: targetId);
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

  Future<void> _paste() async {
    try {
      final id = ref.read(importQueueProvider.notifier).addPasted(_title.text, _text.text);
      FocusManager.instance.primaryFocus?.unfocus();
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      context.push('/import/$id/scenes');
    } on ArgumentError catch (e) {
      setState(() => _error = e.message as String);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const CueBar(title: '대본 올리기'),
      body: ListView(padding: const EdgeInsets.fromLTRB(22, 16, 22, 24), children: [
        // .drop
        Material(
          color: CueColors.surface,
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
                  Text('최대 $maxImportFiles개', style: cue(13.5, color: CueColors.muted, height: 1.7)),
                  Text('사진은 한 대본으로 묶여요.', style: cue(13.5, color: CueColors.muted)),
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
        CueField(label: '대본 제목', controller: _title, hint: '예: 여름이 끝나기 전에', fieldKey: const Key('pasteTitle')),
        CueField(label: '대본 붙여넣기', controller: _text, hint: '여기에 붙여넣기', minLines: 6, maxLines: 12, error: _error, fieldKey: const Key('pasteText'), autofocus: widget.paste),
        CueButton('씬 나누기', onPressed: _paste),
      ]),
    );
  }
}
