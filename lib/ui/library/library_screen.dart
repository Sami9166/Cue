import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../data/queries.dart';
import '../../data/trash.dart';
import '../../domain/script.dart';
import '../../import/import_queue.dart';
import '../common/widgets.dart';
import '../common/trash_screen.dart';

/// 대본 보관함 (prototype `library()`).
class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});
  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> with DeleteSelection<LibraryScreen> {
  String _query = '';
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final list = ref.watch(scriptListProvider);
    final all = list.value ?? const <ScriptSummary>[];
    final notice = asyncNotice(list, () => ref.invalidate(scriptListProvider));
    final pending = ref.watch(importQueueProvider.select((items) => items.length));
    final q = _query.trim();
    final shown = q.isEmpty ? all : all.where((s) => s.title.contains(q)).toList();
    final details = _sameTitleDetails(all);
    final takeCount = deleting
        ? shown.where((s) => markedForDelete(TrashKind.script, s.id)).fold<int>(0, (count, s) => count + s.takeCount)
        : 0;
    return PopScope(
      canPop: !deleting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) cancelDelete();
      },
      child: Scaffold(
        bottomNavigationBar: deleting
            ? deleteBar('대본', details: takeCount == 0
                ? '대본에 쓴 메모도 함께 옮겨요.'
                : '메모와 테이크 $takeCount개도 함께 옮겨요.\n영상은 갤러리에 남아요.')
            : null,
        body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          AppHead(
            title: deleting ? '대본 선택' : '대본',
            trailing: deleting ? null : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (shown.isNotEmpty) deleteButton('대본'),
                InkWell(
                  borderRadius: BorderRadius.circular(CueRadius.sm),
                  onTap: () => context.push('/import'),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        const CueIcon('plus', size: 18),
                        const SizedBox(width: 4),
                        Text('가져오기', style: cue(14)),
                      ]),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(padding: const EdgeInsets.fromLTRB(22, 0, 22, 24), children: [
              if (ref.watch(importWarningProvider))
                const Text('가져오기 기록을 저장하거나 불러오지 못했어요.'),
              if (!deleting && pending > 0)
                CueButton('가져오기 계속하기 ($pending개)', onPressed: () => context.push('/import/queue')),
              Container(
                height: 46,
                margin: const EdgeInsets.only(top: 4, bottom: 12),
                padding: const EdgeInsets.only(left: 2),
                decoration: BoxDecoration(border: Border(bottom: BorderSide(color: CueColors.ink, width: 1.2))),
                child: Row(children: [
                  const CueIcon('search', size: 19),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _search,
                      readOnly: deleting,
                      onChanged: (v) => setState(() => _query = v),
                      style: cue(14),
                      decoration: InputDecoration(
                        border: InputBorder.none,
                        isDense: true,
                        hintText: '대본 제목 검색',
                        hintStyle: cue(14, color: CueColors.flip(const Color(0xFF9A9E96))),
                      ),
                    ),
                  ),
                  if (!deleting && _query.isNotEmpty)
                    CueIconButton('close', tooltip: '검색어 지우기', size: 18, onPressed: () {
                      _search.clear();
                      setState(() => _query = '');
                    }),
                ]),
              ),
              if (notice != null)
                notice
              else if (all.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 30),
                  child: Column(children: [
                    Text('아직 대본이 없어요.', style: cue(14, color: CueColors.muted)),
                    const SizedBox(height: 14),
                    CueButton.primary('새 대본 가져오기', icon: 'plus', onPressed: () => context.push('/import')),
                  ]),
                )
              else if (shown.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 30),
                  child: Text('해당 제목의 대본이 없어요.', textAlign: TextAlign.center, style: cue(14, color: CueColors.muted)),
                ),
              for (final s in shown) deleteRow(TrashKind.script, s.id, _ScriptRow(s, detail: details[s.id])),
            ]),
          ),
        ]),
      ),
    );
  }
}
/// Scripts sharing a title get more detail, step by step, until their rows
/// differ. Counted over the whole list so a search does not change the lines.
Map<String, String> _sameTitleDetails(List<ScriptSummary> all) {
  final byTitle = <String, List<ScriptSummary>>{};
  for (final s in all) {
    (byTitle[s.title] ??= []).add(s);
  }
  String two(int n) => n.toString().padLeft(2, '0');
  final out = <String, String>{};
  for (final group in byTitle.values.where((g) => g.length > 1)) {
    final steps = <String Function(ScriptSummary)>[
      (s) => '씬 ${s.sceneCount}개, ${s.createdAt.month}월 ${s.createdAt.day}일',
      (s) => '메모 ${s.memoCount}개, 테이크 ${s.takeCount}개',
      (s) => '${two(s.createdAt.hour)}:${two(s.createdAt.minute)}',
      (s) => '${group.indexOf(s) + 1}번',
    ];
    String line(ScriptSummary s, int n) => [for (final f in steps.take(n)) f(s)].join(', ');
    for (final s in group) {
      var n = 1;
      while (n < steps.length && group.any((o) => o.id != s.id && line(o, n) == line(s, n))) {
        n++;
      }
      out[s.id] = line(s, n);
    }
  }
  return out;
}

class _ScriptRow extends StatelessWidget {
  const _ScriptRow(this.s, {this.detail});
  final ScriptSummary s;

  /// Set only when another script has the same title.
  final String? detail;
  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => context.push('/script/${s.id}'),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 18),
        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: CueColors.line))),
        child: Row(children: [
          const Doodle('script_bookmark', width: 48, height: 48),
          const SizedBox(width: 8),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(s.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: cue(17, weight: FontWeight.w700, height: 1.3, spacing: -0.5)),
              const SizedBox(height: 4),
              Text(detail ?? '씬 ${s.sceneCount}개', style: cue(14, height: 1.25, color: CueColors.muted)),
            ]),
          ),
        ]),
      ),
    );
  }
}
