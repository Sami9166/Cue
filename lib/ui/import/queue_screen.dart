import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/theme.dart';
import '../../domain/script.dart' show missedPageMessage;
import '../../import/extract/extractor.dart';
import '../../import/import_queue.dart';
import '../common/widgets.dart';

String failureText(ExtractionFailure f, String ext) => switch (f) {
      ExtractionFailure.missingSource => '원본이 없어요. 목록에서 뺀 뒤 다시 고르세요.',
      ExtractionFailure.tooLarge => '파일은 최대 20MB, PDF는 1,000쪽까지 가져올 수 있어요.',
      ExtractionFailure.corrupt => ext == 'hwp'
          ? 'HWP 파일을 열 수 없어요. 한글에서 HWPX로 다시 저장해 주세요.'
          : '파일을 읽을 수 없어요. 파일이 손상됐는지 확인해 주세요.',
      ExtractionFailure.empty => '본문이 없어요. 다른 파일을 고르거나 대본을 붙여넣으세요.',
      ExtractionFailure.recognitionFailed => '글자를 읽지 못했어요. 파일을 다시 선택해 주세요.',
      ExtractionFailure.scannedPdf => 'PDF에서 글자를 읽지 못했어요. 다른 파일을 고르거나 대본을 붙여넣으세요.',
      ExtractionFailure.notUtf8 => '텍스트 파일을 UTF-8로 저장한 뒤 다시 고르세요.',
      ExtractionFailure.encrypted => '파일 암호를 해제한 뒤 다시 올려주세요.',
      ExtractionFailure.unsupported => ext == 'hwp'
          ? 'HWP 파일을 열 수 없어요. 한글에서 HWPX로 다시 저장해 주세요.'
          : '지원하지 않는 파일 형식이에요.',
    };

class QueueScreen extends ConsumerWidget {
  const QueueScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items = ref.watch(importQueueProvider);
    final groups = <String, List<QueueItem>>{};
    for (final item in items) {
      (groups[item.batchId ?? item.id] ??= []).add(item);
    }
    return Scaffold(
      appBar: CueBar(title: '대본 올리기', sub: '남은 대본 ${items.length}개', onBack: () => context.go('/library')),
      body: ListView(padding: const EdgeInsets.fromLTRB(22, 14, 22, 24), children: [
        if (ref.watch(importWarningProvider))
          const Text('올리기 기록을 저장하거나 불러오지 못했어요. 앱을 닫기 전에 대본을 저장해 주세요.'),
        if (items.isEmpty) CueButton('보관함으로', onPressed: () => context.go('/library')),
        for (final group in groups.values)
          if (group.length > 1)
            _Batch(key: ValueKey(group.first.batchId), items: group)
          else
            _Row(key: ValueKey(group.single.id), item: group.single),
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
      _Step.wait => ('○', CueColors.flip(const Color(0xFFB9BEB3)), CueColors.muted, FontWeight.w400),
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

/// 대본 읽는 중, with the pages read so far.
class _ReadProgress extends StatelessWidget {
  const _ReadProgress(this.done, this.total, this.unit);
  final int done, total;
  final String unit;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      ClipRRect(
        borderRadius: BorderRadius.circular(3),
        child: LinearProgressIndicator(value: total == 0 ? 0 : done / total, minHeight: 6, color: CueColors.lime, backgroundColor: CueColors.line),
      ),
      const SizedBox(height: 8),
      Row(children: [
        Expanded(child: Text('대본 읽는 중', style: cue(13.5, weight: FontWeight.w500))),
        Text('$done / $total$unit', style: cue(13.5, color: CueColors.muted)),
      ]),
    ]),
  );
}

// Keep choices through navigation and app restarts while imports are pending.
class _BatchOptions {
  const _BatchOptions({this.together = false, this.order = const []});
  final bool together;
  final List<String> order;
}

class _BatchOptionsStore extends AsyncNotifier<Map<String, _BatchOptions>> {
  static const _key = 'import.batchOptions';
  Future<void> _writes = Future.value();

  @override
  Future<Map<String, _BatchOptions>> build() async {
    try {
      final json = (await SharedPreferences.getInstance()).getString(_key);
      if (json == null) return {};
      final data = jsonDecode(json) as Map<String, dynamic>;
      return data.map((id, value) {
        final options = value as Map<String, dynamic>;
        return MapEntry(id, _BatchOptions(
          together: options['together'] == true,
          order: List<String>.from(options['order'] as List),
        ));
      });
    } catch (_) {
      if (ref.mounted) ref.read(importWarningProvider.notifier).show();
      return {};
    }
  }

  void setOptions(String id, _BatchOptions options) {
    final updated = {...?state.value, id: options};
    state = AsyncData(updated);
    final json = jsonEncode({for (final entry in updated.entries) entry.key: {
      'together': entry.value.together, 'order': entry.value.order,
    }});
    _writes = _writes.then((_) async {
      await (await SharedPreferences.getInstance()).setString(_key, json);
    }).catchError((Object _) {
      if (ref.mounted) ref.read(importWarningProvider.notifier).show();
    });
    unawaited(_writes);
  }
}

final _batchOptionsProvider = AsyncNotifierProvider<_BatchOptionsStore, Map<String, _BatchOptions>>(_BatchOptionsStore.new);

class _Batch extends ConsumerStatefulWidget {
  const _Batch({super.key, required this.items});
  final List<QueueItem> items;
  @override
  ConsumerState<_Batch> createState() => _BatchState();
}

class _BatchState extends ConsumerState<_Batch> {
  @override
  Widget build(BuildContext context) {
    final batchId = widget.items.first.batchId!;
    final storedOptions = ref.watch(_batchOptionsProvider);
    if (storedOptions.isLoading) return const Center(child: CircularProgressIndicator());
    final options = storedOptions.value?[batchId] ?? const _BatchOptions();
    final together = options.together;
    final current = {for (final x in widget.items) x.id: x};
    final known = options.order.toSet();
    final sorted = [for (final id in options.order) ?current[id], for (final item in widget.items) if (!known.contains(item.id)) item];
    final ready = sorted.isNotEmpty && sorted.every((x) => x.status == QueueStatus.ready);
    void move(int i, int j) {
      final order = sorted.map((item) => item.id).toList();
      final temp = order[i];
      order[i] = order[j];
      order[j] = temp;
      ref.read(_batchOptionsProvider.notifier).setOptions(batchId, _BatchOptions(together: together, order: order));
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      CueSwitch(
        title: '한 대본으로 합치기',
        sub: together ? '위에서부터 순서대로 이어 붙여요.' : '대본을 각각 저장해요.',
        value: together,
        onChanged: (v) => ref.read(_batchOptionsProvider.notifier).setOptions(batchId, _BatchOptions(together: v, order: sorted.map((item) => item.id).toList())),
      ),
      const SizedBox(height: 10),
      for (var i = 0; i < sorted.length; i++)
        _Row(key: ValueKey(sorted[i].id), item: sorted[i], together: together,
            up: i == 0 ? null : () => move(i, i - 1),
            down: i == sorted.length - 1 ? null : () => move(i, i + 1)),
      if (together) ...[
        CueButton.primary(ready ? '씬 나누기' :
            sorted.any((x) => x.status == QueueStatus.failed) ? '올리지 못한 파일이 있어요' : '대본 올리는 중',
            onPressed: !ready ? null : () {
              final id = ref.read(importQueueProvider.notifier).combine(sorted.map((x) => x.id).toList());
              context.push('/import/$id/scenes');
            }),
        const SizedBox(height: 20),
      ],
    ]);
  }
}

class _Row extends ConsumerWidget {
  const _Row({super.key, required this.item, this.together = false, this.up, this.down});
  final bool together;
  final VoidCallback? up, down;
  final QueueItem item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final q = ref.read(importQueueProvider.notifier);
    final first = item.ext == 'hwp' ? 'HWPX로 변환' : item.ext == 'pdf' || item.ext == '사진' ? '대본 읽기' : '문단 나누기';
    final progress = item.status == QueueStatus.extracting
        ? ref.watch(importProgressProvider.select((all) => all[item.id]))
        : null;
    final steps = switch (item.status) {
      QueueStatus.waiting => [const _StepLine('대기 중', _Step.wait)],
      QueueStatus.extracting => [
        if (progress == null) _StepLine(first, _Step.now) else _ReadProgress(progress.done, progress.total, item.ext == '사진' ? '장' : '쪽'),
      ],
      QueueStatus.ready => [
        _StepLine(first, _Step.done),
        if (item.missedPages.isNotEmpty)
          _StepLine(missedPageMessage(item.missedPages), _Step.fail),
        _StepLine('문단 ${item.draft!.paragraphs.length}개', _Step.now),
      ],
      QueueStatus.failed => [_StepLine(failureText(item.failure!, item.ext), _Step.fail)],
    };
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(border: Border.all(color: CueColors.line), borderRadius: BorderRadius.circular(CueRadius.md)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          CueBadge(item.ext.toUpperCase()),
          if (item.targetId != null) const Text(' 이어 붙이기'),
          const SizedBox(width: 10),
          Expanded(child: Text(item.fileName, maxLines: 1, overflow: TextOverflow.ellipsis, style: cue(15, weight: FontWeight.w500))),
          if (together) ...[
            CueIconButton('up', tooltip: '위로', extent: 40, onPressed: up),
            CueIconButton('down', tooltip: '아래로', extent: 40, onPressed: down),
          ],
          if (!together && item.status == QueueStatus.ready && item.sourceJobs.isEmpty)
            CueIconButton('close', tooltip: '목록에서 빼기', onPressed: () async {
              final discard = await confirmSheet(context,
                  title: '목록에서 뺄까요?',
                  body: '이 대본에서 수정한 내용은 저장되지 않아요.',
                  confirm: '빼기',
                  danger: true);
              if (!discard || !context.mounted) return;
              q.remove(item.id);
              if (ref.read(importQueueProvider).isEmpty) context.go('/library');
            }),
        ]),
        const SizedBox(height: 10),
        ...steps,
        for (final text in item.sourceWarnings) _StepLine(text, _Step.fail),
        if (item.sourceJobs.isNotEmpty)
          CueSwitch(title: '한 대본으로 합치기', value: true, onChanged: (_) async {
            final ok = await confirmSheet(context, title: '다시 나눌까요?',
                body: '합친 뒤 수정한 내용은 사라지고, 합치기 전 대본으로 돌아가요.', confirm: '나누기');
            if (ok && context.mounted) q.remove(item.id);
          }),
        if (!together && item.status == QueueStatus.ready)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: CueButton.primary(item.draft!.boundaries.isEmpty ? '씬 나누기' : '씬 나누기 계속하기', height: 40, fontSize: 14,
                onPressed: () => context.push('/import/${item.id}/scenes')),
          ),
        if (item.status == QueueStatus.failed &&
            (item.failure == ExtractionFailure.recognitionFailed || item.failure == ExtractionFailure.corrupt))
          CueButton.primary('다시 시도', height: 40, fontSize: 14, onPressed: () => q.retry(item.id)),
        if (item.status != QueueStatus.ready)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: CueButton('목록에서 빼기', height: 40, fontSize: 14, onPressed: () {
              q.remove(item.id);
              if (ref.read(importQueueProvider).isEmpty) context.go('/library');
            }),
          ),
      ]),
    );
  }
}
