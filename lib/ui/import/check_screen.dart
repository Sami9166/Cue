import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../import/extract/paragraphs.dart';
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

  @override
  void initState() {
    super.initState();
    final d = queueItemById(ref.read(importQueueProvider), widget.itemId)?.draft;
    _title = TextEditingController(text: d?.title);
    _text = TextEditingController(text: d?.paragraphs.join('\n'));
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
    ref.read(importQueueProvider.notifier).update(widget.itemId, (d) => d.copyWith(title: t, paragraphs: paras));
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final d = queueItemById(ref.watch(importQueueProvider), widget.itemId)?.draft;
    if (d == null) {
      return const Scaffold(
        appBar: CueBar(title: '본문 확인'),
        body: Center(child: Text('대기열에 없는 파일이에요.')),
      );
    }
    final count = d.paragraphs.length;
    return Scaffold(
      appBar: const CueBar(title: '본문 확인'),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(22, 14, 22, 20),
        children: [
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
              ref.read(importQueueProvider.notifier).splitScenes(widget.itemId);
              context.push('/import/${widget.itemId}/scenes');
            },
          ),
        ],
      ),
    );
  }
}
