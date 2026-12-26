import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../data/list_pages.dart';
import '../common/paged_list.dart';
import '../../data/trash.dart';
import '../../domain/script.dart';
import '../../import/import_queue.dart';
import '../common/coach_marks.dart';
import '../common/widgets.dart';
import '../common/trash_screen.dart';

/// 대본 보관함 (prototype `library()`).
class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});
  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen>
    with ItemSelection<LibraryScreen> {
  String _query = '';
  final _known = <String, ScriptSummary>{};
  final _counts = <String, int>{};
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final q = _query.trim();
    final store = ref.watch(listsProvider);
    ref.listen(listsProvider, (_, _) {
      _known.clear();
      _counts.clear();
      if (selecting) cancelSelection();
    });
    final list = ref.watch(libraryCountProvider(q));
    final count = list.value ?? 0;
    final notice = asyncNotice(
      list,
      () => ref.invalidate(libraryCountProvider(q)),
    );
    final pending = ref.watch(
      importQueueProvider.select((items) => items.length),
    );
    final takeCount = selectedIds.fold<int>(
      0,
      (n, id) => n + (_counts[id] ?? 0),
    );
    final details = _sameTitleDetails(_known.values.toList());
    return CoachMarks(
      targets: selectionCoach,
      guide: !selecting && count > 0 ? CoachGuide.selection : null,
      onBack: selecting ? cancelSelection : null,
      child: Scaffold(
        bottomNavigationBar: selecting
            ? FootBar(
                children: [
                  deleteAction(
                    '대본',
                    details: takeCount == 0
                        ? '메모도 함께 옮겨요.'
                        : '메모와 테이크 $takeCount개도 함께 옮겨요.\n영상은 갤러리에 남아요.',
                  ),
                ],
              )
            : null,
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (selecting)
              selectionHeader(() async {
                final all = await store.selection(q);
                _counts.addAll(all);
                return all.keys.map((id) => (TrashKind.script, id));
              }, total: count)
            else
              AppHead(
                title: '대본',
                trailing: count == 0 && q.isEmpty
                    ? null
                    : BarTextButton(
                        '＋ 올리기',
                        onPressed: () => context.push('/import'),
                      ),
              ),
            Expanded(
              child: PagedList<ScriptSummary>(
                controller: listScroll,
                revision: (store, q),
                count: count,
                load: (offset) async {
                  final page = await store.scripts(q, offset);
                  if (mounted &&
                      _query.trim() == q &&
                      ref.read(listsProvider) == store) {
                    for (final script in page) {
                      _known[script.id] = script;
                      _counts[script.id] = script.takeCount;
                    }
                    setState(() {});
                  }
                  return page;
                },
                row: (s, i) => selectionRow(
                  TrashKind.script,
                  s.id,
                  _ScriptRow(s, detail: details[s.id]),
                  first: i == 0,
                ),
                padding: const EdgeInsets.fromLTRB(22, 0, 22, 24),
                header: [
                  if (ref.watch(importWarningProvider))
                    const Text('올리기 기록을 저장하거나 불러오지 못했어요.'),
                  hideWhileSelecting(
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (pending > 0)
                          CueButton(
                            '올리기 계속하기 ($pending개)',
                            onPressed: () => context.push('/import/queue'),
                          ),
                        Padding(
                          padding: const EdgeInsets.only(top: 4, bottom: 12),
                          child: CueSearchField(
                            controller: _search,
                            hint: '대본 제목 검색',
                            onChanged: (v) => setState(() => _query = v),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (notice != null)
                    notice
                  else if (list.isLoading)
                    const Center(child: CircularProgressIndicator())
                  else if (count == 0 && q.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 30),
                      child: Column(
                        children: [
                          Text(
                            '아직 대본이 없어요.',
                            style: cue(14, color: CueColors.muted),
                          ),
                          const SizedBox(height: 14),
                          CueButton.primary(
                            '새 대본 올리기',
                            icon: 'plus',
                            onPressed: () => context.push('/import'),
                          ),
                        ],
                      ),
                    )
                  else if (count == 0)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 30),
                      child: Text(
                        '검색 결과가 없어요.',
                        textAlign: TextAlign.center,
                        style: cue(14, color: CueColors.muted),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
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
    String line(ScriptSummary s, int n) =>
        [for (final f in steps.take(n)) f(s)].join(', ');
    for (final s in group) {
      var n = 1;
      while (n < steps.length &&
          group.any((o) => o.id != s.id && line(o, n) == line(s, n))) {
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
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: CueColors.line)),
        ),
        child: Row(
          children: [
            const Doodle('script_bookmark', width: 48, height: 48),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    s.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: cue(
                      17,
                      weight: FontWeight.w700,
                      height: 1.3,
                      spacing: -0.5,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    detail ?? '씬 ${s.sceneCount}개',
                    style: cue(14, height: 1.25, color: CueColors.muted),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
