import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../import/extract/paragraphs.dart';
import '../../domain/script.dart' show missedPageMessage;
import '../../import/import_queue.dart';
import '../common/widgets.dart';

class CheckScreen extends ConsumerStatefulWidget {
  const CheckScreen({super.key, required this.itemId});
  final String itemId;
  @override
  ConsumerState<CheckScreen> createState() => _CheckScreenState();
}

class _CheckScreenState extends ConsumerState<CheckScreen> {
  late final TextEditingController _title;
  late final TextEditingController _text;
  String? _titleError;
  String? _textError;
  late String _savedTitle;
  late String _savedText;
  bool _leaving = false;
  bool _allowPop = false;

  @override
  void initState() {
    super.initState();
    final d = queueItemById(ref.read(importQueueProvider), widget.itemId)?.draft;
    _title = TextEditingController(text: d?.title);
    _text = TextEditingController(text: d?.paragraphs.join('\n'));
    _savedTitle = _title.text;
    _savedText = _text.text;
  }

  @override
  void dispose() {
    _title.dispose();
    _text.dispose();
    super.dispose();
  }

  /// Saves edits into the draft. The edited text becomes the original text.
  bool _commit() {
    final t = _title.text.trim();
    final paras = splitParagraphs([_text.text]);
    setState(() {
      _titleError = t.isEmpty ? '대본 이름을 입력해 주세요.' : null;
      _textError = paras.isEmpty ? '본문이 비어 있어요.' : null;
    });
    if (t.isEmpty || paras.isEmpty) return false;
    ref.read(importQueueProvider.notifier).update(widget.itemId, (d) {
      if (d.boundaries.isNotEmpty && listEquals(d.paragraphs, paras)) {
        return d.title == t ? d : d.copyWith(title: t);
      }
      final scenes = proposeScenes(paras);
      return d.copyWith(title: t, paragraphs: paras, boundaries: scenes, proposal: scenes);
    });
    _savedTitle = _title.text;
    _savedText = _text.text;
    return true;
  }

  Future<void> _leave() async {
    if (_leaving) return;
    _leaving = true;
    if (_title.text != _savedTitle || _text.text != _savedText) {
      final choice = await showCueSheet<String>(
        context,
        (c) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Expanded(child: SheetTitle('수정한 내용을 저장할까요?')),
                CueIconButton('close', tooltip: '닫기', onPressed: () => Navigator.pop(c)),
              ],
            ),
            Row(
              children: [
                Expanded(child: CueButton('아니요', onPressed: () => Navigator.pop(c, 'discard'))),
                const SizedBox(width: 8),
                Expanded(child: CueButton.primary('네', onPressed: () => Navigator.pop(c, 'save'))),
              ],
            ),
          ],
        ),
      );
      if (!mounted) return;
      if (choice == null || (choice == 'save' && !_commit())) {
        _leaving = false;
        return;
      }
    }
    if (!mounted) return;
    setState(() => _allowPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.pop();
    });
  }

  @override
  Widget build(BuildContext context) {
    final item = queueItemById(ref.watch(importQueueProvider), widget.itemId);
    final d = item?.draft;
    if (d == null) {
      return const Scaffold(
        appBar: CueBar(title: '본문 확인'),
        body: Center(child: Text('파일을 찾을 수 없어요. 다시 선택해 주세요.')),
      );
    }
    final count = d.paragraphs.length;
    return PopScope(
      canPop: _allowPop,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: Scaffold(
        appBar: CueBar(title: '본문 확인', onBack: _leave),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(22, 14, 22, 20),
          children: [
            for (final warning in item!.sourceWarnings) Text(warning),
            if (item.missedPages.isNotEmpty)
              Text(missedPageMessage(item.missedPages)),
            CueField(label: '대본 이름 *', controller: _title, error: _titleError, fieldKey: const Key('draftTitle')),
            CueField(label: '본문 문단 $count개', controller: _text, error: _textError, minLines: 10, maxLines: null, fieldKey: const Key('draftText')),
          ],
        ),
        bottomNavigationBar: FootBar(
          children: [
            CueButton.primary(
              '씬 나누기',
              onPressed: () {
                if (!_commit()) return;
                context.push('/import/${widget.itemId}/scenes');
              },
            ),
          ],
        ),
      ),
    );
  }
}
