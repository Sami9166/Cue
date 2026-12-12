import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../import/extract/extractor.dart';
import '../../import/import_queue.dart';
import '../common/widgets.dart';

String failureText(ExtractionFailure f, String ext) => switch (f) {
      ExtractionFailure.tooLarge => '파일이 너무 커요. 20MB, PDF 1,000쪽까지 올릴 수 있어요',
      ExtractionFailure.corrupt => ext == 'hwp' ? '이 HWP는 읽지 못했어요. 한글에서 HWPX로 저장해서 다시 올려주세요' : '파일이 손상됐거나 읽을 수 없어요',
      ExtractionFailure.empty => '글자가 없어요. 다른 파일을 고르거나 대본을 붙여넣어 주세요',
      ExtractionFailure.recognitionFailed => '글자를 읽지 못했어요. 파일을 다시 올려주세요',
      ExtractionFailure.scannedPdf => '글자가 없어요. 스캔한 PDF 같아요',
      ExtractionFailure.notUtf8 => 'UTF-8이 아닌 텍스트예요. UTF-8로 저장해서 다시 올려주세요',
      ExtractionFailure.encrypted => '암호가 걸린 문서예요. 암호를 풀고 다시 올려주세요',
      ExtractionFailure.unsupported => ext == 'hwp' ? 'HWP를 읽을 수 없어요. 한글에서 HWPX로 저장해서 다시 올려주세요' : '지원하지 않는 형식이에요',
    };

class QueueScreen extends ConsumerWidget {
  const QueueScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items = ref.watch(importQueueProvider);
    return Scaffold(
      appBar: CueBar(title: '올리는 중', sub: '${items.length}개 파일', onBack: () => context.go('/library')),
      body: ListView(padding: const EdgeInsets.fromLTRB(22, 14, 22, 24), children: [
        for (final item in items) _Row(key: ValueKey(item.id), item: item),
      ]),
    );
  }
}

/// `.q-steps li`: ○ waiting, ● now, ✓ done, ! failed.
enum _Step { wait, now, done, fail }

class _StepLine extends StatelessWidget {
  const _StepLine(this.text, this.step);
  final String text;
  final _Step step;
  @override
  Widget build(BuildContext context) {
    final (mark, markColor, textColor, weight) = switch (step) {
      _Step.wait => ('○', const Color(0xFFB9BEB3), CueColors.muted, FontWeight.w400),
      _Step.now => ('●', CueColors.leaf, CueColors.ink, FontWeight.w500),
      _Step.done => ('✓', CueColors.deepGreen, CueColors.muted, FontWeight.w400),
      _Step.fail => ('!', CueColors.error, CueColors.error, FontWeight.w400),
    };
    return Text.rich(
      TextSpan(children: [
        TextSpan(text: '$mark ', style: cue(13.5, color: markColor, height: 1.9)),
        TextSpan(text: text, style: cue(13.5, color: textColor, weight: weight, height: 1.9)),
      ]),
    );
  }
}

class _Row extends ConsumerWidget {
  const _Row({super.key, required this.item});
  final QueueItem item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final q = ref.read(importQueueProvider.notifier);
    final first = item.ext == 'hwp' ? 'HWPX로 변환' : item.ext == 'pdf' || item.ext == '사진' ? '글자 읽기' : '문단 나누기';
    final steps = switch (item.status) {
      QueueStatus.extracting => [_StepLine(first, _Step.now)],
      QueueStatus.ready => [
        _StepLine(first, _Step.done),
        if (item.missedPages.isNotEmpty) _StepLine('${item.missedPages.join(', ')}쪽은 읽지 못했어요', _Step.fail),
        _StepLine('문단 ${item.draft!.paragraphs.length}개, 확인 필요', _Step.now),
      ],
      QueueStatus.failed => [_StepLine(failureText(item.failure!, item.ext), _Step.fail)],
      QueueStatus.done => [_StepLine(first, _Step.done), const _StepLine('올렸어요', _Step.done)],
    };
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(border: Border.all(color: CueColors.line), borderRadius: BorderRadius.circular(CueRadius.md)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          CueBadge(item.ext.toUpperCase()),
          const SizedBox(width: 10),
          Expanded(child: Text(item.fileName, maxLines: 1, overflow: TextOverflow.ellipsis, style: cue(15, weight: FontWeight.w500))),
        ]),
        const SizedBox(height: 10),
        ...steps,
        if (item.status == QueueStatus.ready)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: CueButton.primary('본문 확인하기', height: 40, fontSize: 14, onPressed: () => context.push('/import/${item.id}/check')),
          ),
        if (item.status == QueueStatus.failed)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: CueButton('빼기', height: 40, fontSize: 14, onPressed: () => q.remove(item.id)),
          ),
      ]),
    );
  }
}
