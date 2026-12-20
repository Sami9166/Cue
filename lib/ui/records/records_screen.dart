import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/theme.dart';
import '../../data/queries.dart';
import '../../data/trash.dart';
import '../../shoot/compare_clock.dart' show clockLabel;
import '../common/marker.dart';
import '../common/widgets.dart';
import '../common/trash_screen.dart';
import '../script/script_screen.dart' show two;
import '../shoot/common.dart' show shareVideo, TakeThumb, videoExistsProvider, videoMissing;

const _modeKey = 'records.byScript';

/// 노트 tab (prototype `records()`): 메모 / 테이크 tabs, grouped by day like a
/// gallery (default) or by script.
class RecordsScreen extends ConsumerStatefulWidget {
  const RecordsScreen({super.key});
  @override
  ConsumerState<RecordsScreen> createState() => _RecordsScreenState();
}

class _RecordsScreenState extends ConsumerState<RecordsScreen> with WidgetsBindingObserver {
  bool _byScript = false;
  bool _takesTab = false;
  bool _selectingTakes = false;
  final _pickedTakes = <String>[];

  void _cancelComparison() {
    _selectingTakes = false;
    _pickedTakes.clear();
  }

  // Free takes form one group; scripted takes must share both IDs. A take
  // without a scene cannot establish a scripted comparison group.
  (String?, String?)? _comparisonGroup(TakeRecord record) {
    final take = record.take;
    if (take.isFree) return (null, null);
    return take.sceneId == null ? null : (take.scriptId, take.sceneId);
  }

  List<TakeRecord> _selectedRecords(List<TakeRecord> takes) {
    final byId = {for (final record in takes) record.take.id: record};
    final selected = <TakeRecord>[];
    for (final id in _pickedTakes) {
      final record = byId[id];
      if (record == null || _comparisonGroup(record) == null) continue;
      if (ref.read(videoExistsProvider(record.take.mediaUri)).value == false) continue;
      if (selected.isNotEmpty && _comparisonGroup(record) != _comparisonGroup(selected.first)) continue;
      selected.add(record);
      if (selected.length == 2) break;
    }
    return selected;
  }

  void _toggleTake(TakeRecord record, List<TakeRecord> takes) {
    final selected = _selectedRecords(takes);
    final ids = selected.map((item) => item.take.id).toList();
    if (!ids.remove(record.take.id)) {
      if (ids.length == 2 || _comparisonGroup(record) == null) return;
      if (selected.isNotEmpty && _comparisonGroup(record) != _comparisonGroup(selected.first)) return;
      ids.add(record.take.id);
    }
    setState(() => _pickedTakes..clear()..addAll(ids));
  }

  // The user may have deleted videos in the gallery app meanwhile.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) ref.invalidate(videoExistsProvider);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadMode();
  }

  // A light preference, not data (design 6). Missing storage keeps the default.
  Future<void> _loadMode() async {
    try {
      final v = (await SharedPreferences.getInstance()).getBool(_modeKey) ?? false;
      if (mounted) setState(() => _byScript = v);
    } catch (_) {}
  }

  Future<void> _setMode(bool v) async {
    setState(() => _byScript = v);
    try {
      await (await SharedPreferences.getInstance()).setBool(_modeKey, v);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(takeRecordsProvider, (_, next) {
      final records = next.asData?.value;
      if (records == null || _pickedTakes.isEmpty) return;
      final ids = _selectedRecords(records).map((record) => record.take.id).toList();
      // Drop deleted or moved takes so a later refresh cannot restore a stale
      // selection. Group checks also apply before the next frame is built.
      if (ids.length != _pickedTakes.length || ids.indexed.any((item) => item.$2 != _pickedTakes[item.$1])) {
        setState(() => _pickedTakes..clear()..addAll(ids));
      }
    });
    final memoState = ref.watch(memoRecordsProvider);
    final noteState = ref.watch(takeNoteRecordsProvider);
    final takeState = ref.watch(takeRecordsProvider);
    final memos = memoState.value ?? const <MemoRecord>[];
    final notes = noteState.value ?? const <TakeNoteRecord>[];
    final takes = takeState.value ?? const <TakeRecord>[];
    // Each tab only shows the failures of what it lists.
    final notice = _takesTab
        ? asyncNotice(takeState, () => ref.invalidate(takeRecordsProvider))
        : asyncNotice(memoState, () => ref.invalidate(memoRecordsProvider)) ??
              asyncNotice(noteState, () {
                ref.invalidate(takeRecordsProvider);
                ref.invalidate(takeNoteRecordsProvider);
              });
    final pickedRecords = _selectedRecords(takes);
    final picked = pickedRecords.map((record) => record.take.id).toList();
    final comparisonGroups = <(String?, String?), int>{};
    // Takes whose video is gone don't count toward a comparison.
    for (final record in takes) {
      if (ref.watch(videoExistsProvider(record.take.mediaUri)).value == false) continue;
      final group = _comparisonGroup(record);
      if (group != null) comparisonGroups.update(group, (count) => count + 1, ifAbsent: () => 1);
    }
    final canCompare = comparisonGroups.values.any((count) => count >= 2);
    bool canSelect(TakeRecord record) => ((comparisonGroups[_comparisonGroup(record)] ?? 0) >= 2 || picked.contains(record.take.id)) &&
        (pickedRecords.isEmpty || _comparisonGroup(record) == _comparisonGroup(pickedRecords.first)) &&
        (picked.length < 2 || picked.contains(record.take.id));
    // Script memos and video time notes share the memo tab (design 5.7).
    final items = _takesTab
        ? [for (final t in takes) _Item(t.groupId, t.source, t.take.createdAt, _TakeRow(t, selecting: _selectingTakes, selected: picked.contains(t.take.id), enabled: !_selectingTakes || canSelect(t), onSelect: _selectingTakes ? () => _toggleTake(t, takes) : null, onLongPress: _selectingTakes ? null : () {
          setState(() => _selectingTakes = true);
          if (canSelect(t) && ref.read(videoExistsProvider(t.take.mediaUri)).value != false) _toggleTake(t, takes);
        }))]
        : ([for (final m in memos) _Item(m.script.id, m.script.title, m.memo.updatedAt, _MemoWithTrash(kind: TrashKind.memo, id: m.memo.id, child: _MemoCard(m))), for (final n in notes) _Item(n.take.groupId, n.take.source, n.note.createdAt, _MemoWithTrash(kind: TrashKind.takeNote, id: n.note.id, child: _VideoNoteRow(n)))]
            ..sort((a, b) => b.date.compareTo(a.date)));
    final groups = <String, List<_Item>>{};
    for (final i in items) {
      (groups[_byScript ? i.scriptId : _dayKey(i.date)] ??= []).add(i);
    }
    final now = DateTime.now();
    return PopScope(
      canPop: !_selectingTakes,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _selectingTakes) setState(_cancelComparison);
      },
      child: Scaffold(
        bottomNavigationBar: _selectingTakes
            ? FootBar(
                children: [
                  CueButton('취소', onPressed: () => setState(_cancelComparison)),
                  CueButton(
                    '비교하기',
                    kind: CueButtonKind.primary,
                    onPressed: picked.length == 2
                        ? () async {
                            final current = _selectedRecords(ref.read(takeRecordsProvider).value ?? const <TakeRecord>[]);
                            if (current.length != 2) return;
                            final gone = [
                              for (final r in current)
                                if (await videoMissing(ref, r.take.mediaUri)) r.take.id,
                            ];
                            if (!context.mounted) return;
                            if (gone.isNotEmpty) {
                              setState(() => _pickedTakes.removeWhere(gone.contains));
                              return toast(context, '영상 파일이 없는 테이크가 있어요.');
                            }
                            setState(_cancelComparison);
                            context.push('/compare/${Uri.encodeComponent(current[0].take.id)}/${Uri.encodeComponent(current[1].take.id)}');
                          }
                        : null,
                  ),
                ],
              )
            : null,
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppHead(
              title: _selectingTakes ? '테이크 선택' : '노트',
              trailing: _selectingTakes ? null : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_takesTab && canCompare)
                    TextButton(
                      style: TextButton.styleFrom(minimumSize: const Size(48, 48), foregroundColor: CueColors.ink),
                      onPressed: () => setState(() => _selectingTakes = true),
                      child: Text('비교하기', style: cue(14, weight: FontWeight.w600)),
                    ),
                  const TrashButton(),
                ],
              ),
            ),
            if (!_selectingTakes)
              Container(
                height: 44,
                padding: const EdgeInsets.symmetric(horizontal: 22),
                decoration: BoxDecoration(
                  border: Border(bottom: BorderSide(color: CueColors.line)),
                ),
                child: Row(
                  children: [
                    CueTab('메모', selected: !_takesTab, onTap: () => setState(() => _takesTab = false)),
                    const SizedBox(width: 24),
                    CueTab('테이크', selected: _takesTab, onTap: () => setState(() => _takesTab = true)),
                  ],
                ),
              ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 0, 22, 24),
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 12, bottom: 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(_selectingTakes ? '${picked.length}개 선택' : '', style: cue(14, color: CueColors.muted)),
                        ),
                        PopupMenuButton<bool>(
                          tooltip: '보기 방식',
                          initialValue: _byScript,
                          onSelected: _setMode,
                          color: CueColors.surface,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(CueRadius.md)),
                          itemBuilder: (_) => [PopupMenuItem(value: false, child: Text('날짜별', style: cue(14))), PopupMenuItem(value: true, child: Text('대본별', style: cue(14)))],
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 44),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(_byScript ? '대본별' : '날짜별', style: cue(14)),
                                const SizedBox(width: 4),
                                const CueIcon('down', size: 16),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  ?notice,
                  if (items.isEmpty && notice == null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 40),
                      child: Text(
                        _selectingTakes
                            ? '비교할 테이크가 없어요.'
                            : _takesTab
                            ? '아직 촬영한 테이크가 없어요.'
                            : '아직 남긴 메모가 없어요.',
                        textAlign: TextAlign.center,
                        style: cue(14, color: CueColors.muted),
                      ),
                    )
                  else if (items.isNotEmpty)
                    for (final (k, g) in groups.values.indexed) ...[
                      Container(
                        margin: EdgeInsets.only(top: k == 0 ? 4 : 16, bottom: 12),
                        padding: EdgeInsets.only(top: k == 0 ? 0 : 14),
                        decoration: k == 0
                            ? null
                            : BoxDecoration(
                                border: Border(top: BorderSide(color: CueColors.line)),
                              ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(_byScript ? g.first.title : _dayLabel(g.first.date, now), style: cue(16, weight: FontWeight.w600)),
                            ),
                            Text('${g.length}개', style: cue(13.5, color: CueColors.muted)),
                          ],
                        ),
                      ),
                      for (final i in g) i.child,
                    ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _dayKey(DateTime d) => '${d.year}-${d.month}-${d.day}';

const _weekdays = ['월', '화', '수', '목', '금', '토', '일'];

/// 오늘 / 어제 / 12월 1일 월요일 / 2025년 12월 1일 월요일, as a gallery labels days.
String _dayLabel(DateTime d, DateTime now) {
  final day = DateTime(d.year, d.month, d.day);
  final today = DateTime(now.year, now.month, now.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return '오늘';
  if (diff == 1) return '어제';
  final md = '${d.month}월 ${d.day}일 ${_weekdays[d.weekday - 1]}요일';
  return d.year == now.year ? md : '${d.year}년 $md';
}

class _Item {
  const _Item(this.scriptId, this.title, this.date, this.child);
  final String scriptId;
  final String title;
  final DateTime date;
  final Widget child;
}

class _MemoWithTrash extends ConsumerWidget {
  const _MemoWithTrash({required this.kind, required this.id, required this.child});
  final TrashKind kind;
  final String id;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Row(
    children: [
      Expanded(child: child),
      CueIconButton('trash', tooltip: '메모 삭제', onPressed: () => moveToTrash(context, ref, kind, id)),
    ],
  );
}

/// `.memo-card`: a slip of note paper with the quoted line marked.
class _MemoCard extends StatelessWidget {
  const _MemoCard(this.r);
  final MemoRecord r;

  @override
  Widget build(BuildContext context) {
    final speaker = r.speakerName;
    final quote = TextSpan(text: '“${r.memo.quote}”', style: cue(16.5, weight: FontWeight.w600, height: 1.75, color: CueColors.onLime));
    final r0 = BorderRadius.circular(CueRadius.paper);
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Stack(children: [
        Positioned.fill(
          child: DecoratedBox(decoration: BoxDecoration(color: _memoPaper, borderRadius: r0, border: Border.all(color: CueColors.border))),
        ),
        Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: r0,
            onTap: () => context.push('/script/${r.script.id}/read/${r.sceneIndex}?p=${r.memo.paragraphId}'),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${r.script.title}, 씬 ${two(r.sceneIndex + 1)}${speaker.isEmpty ? '' : ', $speaker'}', style: cue(12.5, color: CueColors.muted)),
                  const SizedBox(height: 12),
                  MarkedText(text: quote, from: 0, seed: r.memo.id.hashCode, child: Text.rich(quote)),
                  if (r.memo.body.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Text(r.memo.body, style: cue(14.5, height: 1.75)),
                    ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      CueIcon(r.memo.remindBeforeShoot ? 'camera' : 'comment', size: 14, color: CueColors.muted),
                      const SizedBox(width: 5),
                      Text(r.memo.remindBeforeShoot ? '촬영 전 메모' : '대본 메모', style: cue(12.5, color: CueColors.muted)),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ]),
    );
  }
}

/// Pale green note paper.
Color get _memoPaper => CueColors.flip(const Color(0xFFF2F6E9));

/// `.vnote`: time chip, note, where it was taken.
class _VideoNoteRow extends StatelessWidget {
  const _VideoNoteRow(this.n);
  final TakeNoteRecord n;
  @override
  Widget build(BuildContext context) => InkWell(
    onTap: () => context.push('/take/${n.take.take.id}?pos=${n.note.positionMs}'),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(0, 12, 0, 18),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
            decoration: BoxDecoration(color: CueColors.flip(const Color(0xFFEFF0EB)), borderRadius: BorderRadius.circular(6)),
            child: Text(clockLabel(n.note.positionMs), style: cue(12)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  n.note.body.isEmpty ? '시점 표시' : n.note.body,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: cue(14.5, weight: FontWeight.w500),
                ),
                const SizedBox(height: 4),
                Text('${n.take.source}, ${n.take.title}', style: cue(13, color: CueColors.muted)),
              ],
            ),
          ),
          const CueIcon('arrow', size: 12),
        ],
      ),
    ),
  );
}

/// `.take-item` in the 테이크 tab.
class _TakeRow extends ConsumerWidget {
  const _TakeRow(this.t, {this.selecting = false, this.selected = false, this.enabled = true, this.onSelect, this.onLongPress});
  final TakeRecord t;
  final bool selecting;
  final bool selected;
  final bool enabled;
  final VoidCallback? onSelect;
  final VoidCallback? onLongPress;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final exists = ref.watch(videoExistsProvider(t.take.mediaUri)).value != false;
    final enabled = this.enabled && (exists || !selecting);
    return Opacity(
    opacity: enabled ? 1 : 0.3,
    child: Container(
      padding: const EdgeInsets.symmetric(vertical: 13),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: CueColors.line)),
      ),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              onTap: enabled ? (onSelect ?? () => context.push('/take/${t.take.id}')) : null,
              onLongPress: onLongPress,
              child: Row(
                children: [
                  TakeThumb(t.take.durationMs),
                  const SizedBox(width: 13),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                t.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: cue(15, weight: FontWeight.w500),
                              ),
                            ),
                            if (t.take.isBest) ...[const SizedBox(width: 5), const CueIcon('star', size: 15, filled: true)],
                          ],
                        ),
                        const SizedBox(height: 5),
                        Text(
                          [if (!exists) '영상 파일 없음', t.source, if (t.tally.isNotEmpty) t.tally].join(', '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: cue(13, color: exists ? CueColors.muted : CueColors.error),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (selecting)
            Checkbox(
              value: selected,
              onChanged: enabled ? (_) => onSelect?.call() : null,
              activeColor: CueColors.ink,
              checkColor: CueColors.lime,
              side: BorderSide(color: CueColors.border, width: 1.5),
              semanticLabel: '${t.title} 선택',
            )
          else ...[
            if (exists) CueIconButton('share', tooltip: '공유', onPressed: () => shareVideo(context, ref, t.take.mediaUri)),
            CueIconButton('trash', tooltip: '테이크 삭제', onPressed: () => moveToTrash(
              context, ref, TrashKind.take, t.take.id,
            )),
          ],
        ],
      ),
    ),
  );
  }
}
