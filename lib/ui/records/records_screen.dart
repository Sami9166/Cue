import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/theme.dart';
import '../../data/queries.dart';
import '../../shoot/compare_clock.dart' show clockLabel;
import '../common/widgets.dart';
import '../script/script_screen.dart' show two;
import '../shoot/common.dart' show shareVideo, TakeThumb;

const _modeKey = 'records.byScript';

/// 노트 tab (prototype `records()`): 메모 / 테이크 tabs, grouped by day like a
/// gallery (default) or by script.
class RecordsScreen extends ConsumerStatefulWidget {
  const RecordsScreen({super.key});
  @override
  ConsumerState<RecordsScreen> createState() => _RecordsScreenState();
}

class _RecordsScreenState extends ConsumerState<RecordsScreen> {
  bool _byScript = false;
  bool _takesTab = false;

  @override
  void initState() {
    super.initState();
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
    final memos = ref.watch(memoRecordsProvider).value ?? const <MemoRecord>[];
    final notes = ref.watch(takeNoteRecordsProvider).value ?? const <TakeNoteRecord>[];
    final takes = ref.watch(takeRecordsProvider).value ?? const <TakeRecord>[];
    // Script memos and video time notes share the memo tab (design 5.7).
    final items = _takesTab
        ? [for (final t in takes) _Item(t.groupId, t.source, t.take.createdAt, _TakeRow(t))]
        : ([
            for (final m in memos) _Item(m.script.id, m.script.title, m.memo.updatedAt, _MemoCard(m)),
            for (final n in notes) _Item(n.take.groupId, n.take.source, n.note.createdAt, _VideoNoteRow(n)),
          ]..sort((a, b) => b.date.compareTo(a.date)));
    final groups = <String, List<_Item>>{};
    for (final i in items) {
      (groups[_byScript ? i.scriptId : _dayKey(i.date)] ??= []).add(i);
    }
    final now = DateTime.now();
    return Scaffold(
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const AppHead(title: '노트'),
        Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 22),
          decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: CueColors.line))),
          child: Row(children: [
            CueTab('메모', selected: !_takesTab, onTap: () => setState(() => _takesTab = false)),
            const SizedBox(width: 24),
            CueTab('테이크', selected: _takesTab, onTap: () => setState(() => _takesTab = true)),
          ]),
        ),
        Expanded(
          child: ListView(padding: const EdgeInsets.fromLTRB(22, 0, 22, 24), children: [
            Padding(
              padding: const EdgeInsets.only(top: 12, bottom: 8),
              child: Row(children: [
                Expanded(child: Text('${_takesTab ? '테이크' : '메모'} ${items.length}개', style: cue(14, color: CueColors.muted))),
                PopupMenuButton<bool>(
                  tooltip: '보기 방식',
                  initialValue: _byScript,
                  onSelected: _setMode,
                  color: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(CueRadius.md)),
                  itemBuilder: (_) => [
                    PopupMenuItem(value: false, child: Text('날짜별', style: cue(14))),
                    PopupMenuItem(value: true, child: Text('대본별', style: cue(14))),
                  ],
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 44),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Text(_byScript ? '대본별' : '날짜별', style: cue(14)),
                      const SizedBox(width: 4),
                      const CueIcon('down', size: 16),
                    ]),
                  ),
                ),
              ]),
            ),
            if (items.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 40),
                child: Text(_takesTab ? '아직 촬영한 테이크가 없어요.' : '아직 남긴 메모가 없어요.', textAlign: TextAlign.center, style: cue(14, color: CueColors.muted)),
              )
            else
              for (final (k, g) in groups.values.indexed) ...[
                Container(
                  margin: EdgeInsets.only(top: k == 0 ? 4 : 16, bottom: 12),
                  padding: EdgeInsets.only(top: k == 0 ? 0 : 14),
                  decoration: k == 0 ? null : const BoxDecoration(border: Border(top: BorderSide(color: CueColors.line))),
                  child: Row(children: [
                    Expanded(child: Text(_byScript ? g.first.title : _dayLabel(g.first.date, now), style: cue(16, weight: FontWeight.w600))),
                    Text('${g.length}개', style: cue(13.5, color: CueColors.muted)),
                  ]),
                ),
                for (final i in g) i.child,
              ],
          ]),
        ),
      ]),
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

/// `.memo-card`: tinted with the script's cover colour.
class _MemoCard extends StatelessWidget {
  const _MemoCard(this.r);
  final MemoRecord r;

  @override
  Widget build(BuildContext context) {
    final speaker = r.speakerName;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: coverColorFor(r.script.id),
        borderRadius: BorderRadius.circular(CueRadius.md),
        child: InkWell(
          borderRadius: BorderRadius.circular(CueRadius.md),
          onTap: () => context.push('/script/${r.script.id}/read/${r.sceneIndex}?p=${r.memo.paragraphId}'),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${r.script.title}, 씬 ${two(r.sceneIndex + 1)}${speaker.isEmpty ? '' : ', $speaker'}', style: cue(13, color: CueColors.cardSource)),
              const SizedBox(height: 13),
              Container(
                padding: const EdgeInsets.only(left: 10),
                decoration: const BoxDecoration(border: Border(left: BorderSide(color: Color(0x7020221F), width: 2))),
                child: Text(r.memo.quote, style: cue(16.5, weight: FontWeight.w500, height: 1.7)),
              ),
              if (r.memo.body.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(r.memo.body, style: cue(14, height: 1.75))),
              const SizedBox(height: 14),
              Row(children: [
                const CueIcon('comment', size: 14, color: CueColors.cardSource),
                const SizedBox(width: 5),
                Text('대본 메모', style: cue(13, color: CueColors.cardSource)),
              ]),
            ]),
          ),
        ),
      ),
    );
  }
}

/// `.vnote`: time chip, note, where it was taken.
class _VideoNoteRow extends StatelessWidget {
  const _VideoNoteRow(this.n);
  final TakeNoteRecord n;
  @override
  Widget build(BuildContext context) => InkWell(
        onTap: () => context.push('/take/${n.take.take.id}?pos=${n.note.positionMs}'),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(0, 12, 0, 18),
          child: Row(children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
              decoration: BoxDecoration(color: const Color(0xFFEFF0EB), borderRadius: BorderRadius.circular(6)),
              child: Text(clockLabel(n.note.positionMs), style: cue(12)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(n.note.body.isEmpty ? '시점 표시' : n.note.body, maxLines: 2, overflow: TextOverflow.ellipsis, style: cue(14.5, weight: FontWeight.w500)),
                const SizedBox(height: 4),
                Text('${n.take.source}, ${n.take.title}', style: cue(13, color: CueColors.muted)),
              ]),
            ),
            const CueIcon('arrow', size: 12),
          ]),
        ),
      );
}

/// `.take-item` in the 테이크 tab.
class _TakeRow extends ConsumerWidget {
  const _TakeRow(this.t);
  final TakeRecord t;
  @override
  Widget build(BuildContext context, WidgetRef ref) => Container(
        padding: const EdgeInsets.symmetric(vertical: 13),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: CueColors.line))),
        child: Row(children: [
          Expanded(
            child: InkWell(
              onTap: () => context.push('/take/${t.take.id}'),
              child: Row(children: [
                TakeThumb(t.take.durationMs),
                const SizedBox(width: 13),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Flexible(child: Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: cue(15, weight: FontWeight.w500))),
                      if (t.take.isBest) ...[const SizedBox(width: 5), const CueIcon('star', size: 15, filled: true)],
                    ]),
                    const SizedBox(height: 5),
                    Text(t.tally.isEmpty ? t.source : '${t.source}, ${t.tally}', maxLines: 1, overflow: TextOverflow.ellipsis, style: cue(13, color: CueColors.muted)),
                  ]),
                ),
              ]),
            ),
          ),
          CueIconButton('share', tooltip: '공유', onPressed: () => shareVideo(context, ref, t.take.mediaUri)),
        ]),
      );
}
