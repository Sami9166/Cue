import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/theme.dart';
import '../../data/records_page.dart';
import '../shoot/take_menu.dart';
import '../shoot/take_selection.dart';
import '../../data/trash.dart';
import '../../shoot/compare_clock.dart' show clockLabel;
import '../common/coach_marks.dart';
import '../common/marker.dart';
import '../common/widgets.dart';
import '../common/trash_screen.dart';
import '../shoot/import_gallery_take.dart';
import '../script/script_screen.dart' show two;
import '../shoot/common.dart' show shareVideo, TakeThumb, videoExistsProvider;

const _modeKey = 'records.byScript';

/// 노트 tab (prototype `records()`): 메모 / 테이크 tabs, grouped by day like a
/// gallery (default) or by script.
class RecordsScreen extends ConsumerStatefulWidget {
  const RecordsScreen({super.key});
  @override
  ConsumerState<RecordsScreen> createState() => _RecordsScreenState();
}

class _RecordsScreenState extends ConsumerState<RecordsScreen> with WidgetsBindingObserver, ItemSelection<RecordsScreen>, TakeSelection<RecordsScreen> {
  bool _byScript = false;
  bool _takesTab = false;
  bool _importing = false;
  final _search = TextEditingController();
  final _scroll = ScrollController();
  final _takePages = <TakeListEntry>[];
  bool _takesRequested = false;
  final _notePages = <NoteListEntry>[];
  bool _notesLoading = false;
  bool _notesMore = true;
  Object? _notesError;
  int _notesGeneration = 0;
  Timer? _searchTimer;

  Future<void> _loadNotes({bool reset = false}) async {
    if (reset) {
      _notesGeneration++;
      _notePages.clear();
      _notesMore = true;
      _notesLoading = false;
      _notesError = null;
    }
    if (_notesLoading || !_notesMore) return;
    final generation = _notesGeneration;
    setState(() { _notesLoading = true; _notesError = null; });
    try {
      final last = _notePages.lastOrNull;
      final page = await ref.read(recordsPageStoreProvider).notes(
        search: _search.text,
        beforeDate: last?.date,
        beforeId: last?.cursorId,
        byScript: _byScript,
        beforeSource: last?.source,
        beforeScriptId: last?.scriptId,
      );
      if (!mounted || generation != _notesGeneration) return;
      setState(() {
        _notePages.addAll(page);
        _notesMore = page.length == 30;
      });
    } catch (e) {
      if (mounted && generation == _notesGeneration) setState(() => _notesError = e);
    } finally {
      if (mounted && generation == _notesGeneration) {
        setState(() => _notesLoading = false);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _onScroll();
        });
      }
    }
  }
  bool _pageLoading = false;
  bool _hasMore = true;
  Object? _pageError;
  int _pageGeneration = 0;

  Future<void> _loadTakes({bool reset = false}) async {
    _takesRequested = true;
    if (reset) {
      _pageGeneration++;
      _takePages.clear();
      _hasMore = true;
      _pageLoading = false;
      _pageError = null;
    }
    if (_pageLoading || !_hasMore) return;
    final generation = _pageGeneration;
    setState(() { _pageLoading = true; _pageError = null; });
    try {
      final store = ref.read(recordsPageStoreProvider);
      final last = _takePages.lastOrNull;
      final page = await store.takes(
        beforeCreatedAt: last?.take.createdAt,
        beforeId: last?.take.id,
        byScript: _byScript,
        beforeSource: last?.source,
        beforeScriptId: last?.groupId,
      );
      if (!mounted || generation != _pageGeneration) return;
      setState(() {
        _takePages.addAll(page);
        _hasMore = page.length == 30;
      });
    } catch (e) {
      if (mounted && generation == _pageGeneration) setState(() => _pageError = e);
    } finally {
      if (mounted && generation == _pageGeneration) {
        setState(() => _pageLoading = false);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _onScroll();
        });
      }
    }
  }

  void _onScroll() {
    if (_pageError == null && _takesTab && _scroll.hasClients && _scroll.position.extentAfter < 500) {
      _loadTakes();
    } else if (!_takesTab && _notesError == null && _scroll.hasClients && _scroll.position.extentAfter < 500) {
      _loadNotes();
    }
  }

  Future<void> _importTake() async {
    if (_importing) return;
    setState(() => _importing = true);
    try {
      await importGalleryTake(context, ref);
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  // The user may have deleted videos in the gallery app meanwhile.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) ref.invalidate(videoExistsProvider);
  }

  @override
  ScrollController get listScroll => _scroll;

  @override
  void dispose() {
    _searchTimer?.cancel();
    _scroll.dispose();
    _search.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scroll.addListener(_onScroll);
    _loadMode();
    WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) _loadNotes(reset: true); });
  }

  // A light preference, not data (design 6). Missing storage keeps the default.
  Future<void> _loadMode() async {
    try {
      final v = (await SharedPreferences.getInstance()).getBool(_modeKey) ?? false;
      if (mounted && _byScript != v) {
        setState(() => _byScript = v);
        if (_takesRequested) _loadTakes(reset: true);
        _loadNotes(reset: true);
      }
    } catch (_) {}
  }

  Future<void> _setMode(bool v) async {
    setState(() => _byScript = v);
    if (_scroll.hasClients) _scroll.jumpTo(0);
    if (_takesRequested) _loadTakes(reset: true);
    _loadNotes(reset: true);
    try {
      await (await SharedPreferences.getInstance()).setBool(_modeKey, v);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(recordsRevisionProvider, (_, _) {
      if (!mounted) return;
      if (selecting) cancelSelection();
      if (_takesRequested) _loadTakes(reset: true);
      _loadNotes(reset: true);
    });
    final takes = _takePages;
    final notice = _takesTab
        ? (_pageError == null ? null : TextButton(onPressed: () => _loadTakes(reset: _takePages.isEmpty), child: const Text('다시 시도')))
        : (_notesError == null ? null : TextButton(onPressed: () => _loadNotes(reset: _notePages.isEmpty), child: const Text('다시 시도')));
    // Script memos and video time notes share the memo tab (design 5.7).
    final query = _search.text.trim().toLowerCase();
    final items = _takesTab
        ? [
            for (final t in takes)
              _Item(t.groupId, t.source, t.take.createdAt,
                selectionRow(TrashKind.take, t.take.id, _TakeRow(t, selecting: selecting), first: t == takes.first)),
          ]
        : [
            for (final n in _notePages)
              _Item(n.scriptId, n.source, n.date,
                selectionRow(n.isMemo ? TrashKind.memo : TrashKind.takeNote, n.id,
                  n.isMemo ? _MemoCard(n) : _VideoNoteRow(n), first: n == _notePages.first)),
          ];
    final groups = <String, List<_Item>>{};
    for (final i in items) {
      (groups[_byScript ? i.scriptId : _dayKey(i.date)] ??= []).add(i);
    }
    final now = DateTime.now();
    return CoachMarks(
      targets: selectionCoach,
      guide: selecting || items.isEmpty ? null : _takesTab ? CoachGuide.takes : CoachGuide.selection,
      onBack: selecting ? cancelSelection : null,
      child: Scaffold(
        bottomNavigationBar: !selecting
            ? null
            : _takesTab
            ? takeSelectionBar(takes.map((r) => r.take))
            : FootBar(children: [deleteAction('메모')]),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (selecting)
              selectionHeader(() async {
                final store = ref.read(recordsPageStoreProvider);
                if (_takesTab) {
                  return (await store.takeIds()).map((id) => (TrashKind.take, id));
                }
                final ids = await store.noteIds(query);
                return ids.map((n) => (n.isMemo ? TrashKind.memo : TrashKind.takeNote, n.id));
              }, total: (_takesTab ? _hasMore : _notesMore) ? null : items.length)
            else
              AppHead(
                title: '노트',
                trailing: _takesTab && items.isNotEmpty
                    ? BarTextButton('선택', onPressed: startSelection)
                    : null,
              ),
            listControl(Container(
                height: 44,
                padding: const EdgeInsets.symmetric(horizontal: 22),
                decoration: BoxDecoration(
                  border: Border(bottom: BorderSide(color: CueColors.line)),
                ),
                child: Row(
                  children: [
                    CueTab('메모', selected: !_takesTab, onTap: () {
                      setState(() => _takesTab = false);
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (mounted) _onScroll();
                      });
                    }),
                    const SizedBox(width: 24),
                    CueTab('테이크', selected: _takesTab, onTap: () {
                      setState(() => _takesTab = true);
                      if (!_takesRequested) _loadTakes(reset: true);
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (mounted) _onScroll();
                      });
                    }),
                  ],
                ),
              )),
            Expanded(
              child: Builder(builder: (context) {
                final children = <Widget>[
                  hideWhileSelecting(Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 12, bottom: 8),
                        child: Row(
                          children: [
                            if (!_takesTab) ...[
                              Expanded(
                                child: CueSearchField(
                                  controller: _search,
                                  hint: '대사나 메모 검색',
                                  onChanged: (_) {
                                    setState(() {});
                                    _searchTimer?.cancel();
                                    _searchTimer = Timer(const Duration(milliseconds: 250), () {
                                      if (mounted) _loadNotes(reset: true);
                                    });
                                  },
                                ),
                              ),
                              const SizedBox(width: 14),
                            ] else
                              const Spacer(),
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
                      if (_takesTab)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: CueButton('갤러리에서 올리기', icon: 'plus', onPressed: _importing ? null : _importTake),
                        ),
                    ],
                  )),
                  ?notice,
                  if ((_takesTab && _pageLoading) || (!_takesTab && _notesLoading)) const Center(child: CircularProgressIndicator()),
                  if (items.isEmpty && notice == null && !((_takesTab && _pageLoading) || (!_takesTab && _notesLoading)))
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 40),
                      child: Text(
                        _takesTab
                            ? '아직 테이크가 없어요.'
                            : query.isNotEmpty
                            ? '검색 결과가 없어요.'
                            : '아직 메모가 없어요.',
                        textAlign: TextAlign.center,
                        style: cue(14, color: CueColors.muted),
                      ),
                    )
                  else if (items.isNotEmpty)
                    for (final (k, g) in groups.values.indexed) ...[
                      Container(
                        margin: EdgeInsets.only(top: k == 0 ? 4 : 16, bottom: 12),
                        padding: EdgeInsets.only(top: k == 0 ? 0 : 14),
                        decoration: k == 0 || !_takesTab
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
                ];
                return ListView.builder(
                  keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.fromLTRB(22, 0, 22, 24),
                  controller: _scroll,
                  itemCount: children.length,
                  itemBuilder: (context, index) => children[index],
                );
              }),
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

class _MemoCard extends StatelessWidget {
  const _MemoCard(this.r);
  final NoteListEntry r;

  Widget _content(BuildContext context, {bool preview = false}) {
    final quote = TextSpan(
      text: '“${r.quote}”',
      style: cue(15.5, weight: FontWeight.w600, height: 1.6, color: CueColors.ink),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (r.quote.isNotEmpty)
          MarkedText(
            text: quote,
            from: 0,
            child: RichText(text: quote, textScaler: MediaQuery.textScalerOf(context)),
          ),
        if (r.body.isNotEmpty) ...[
          if (r.quote.isNotEmpty) const SizedBox(height: 6),
          Text(
            r.body,
            style: cue(14.5, height: 1.6),
            maxLines: preview ? 3 : null,
            overflow: preview ? TextOverflow.ellipsis : TextOverflow.visible,
          ),
        ],
      ],
    );
  }

  Future<void> _open(BuildContext context) async {
    FocusScope.of(context).unfocus();
    final speaker = r.speakerName;
    final read = await showCueSheet<bool>(
      context,
      (sheet) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${r.source}, 씬 ${two(r.sceneIndex + 1)}${speaker.isEmpty ? '' : ', $speaker'}',
                  style: cue(13, color: CueColors.muted, height: 1.5),
                ),
              ),
              CueIconButton('close', tooltip: '닫기', onPressed: () => Navigator.pop(sheet)),
            ],
          ),
          const SizedBox(height: 8),
          _content(sheet),
          if (r.remindBeforeShoot) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                CueIcon('camera', size: 15, color: CueColors.muted),
                const SizedBox(width: 6),
                Text('촬영 전 메모', style: cue(13, color: CueColors.muted)),
              ],
            ),
          ],
          const SizedBox(height: 24),
          CueButton.primary('대본에서 보기', onPressed: () => Navigator.pop(sheet, true)),
        ],
      ),
    );
    if (read == true && context.mounted) {
      context.push('/script/${r.scriptId}/read/${r.sceneIndex}?p=${r.paragraphId}');
    }
  }

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: () => _open(context),
    child: Container(
      padding: const EdgeInsets.fromLTRB(2, 13, 2, 17),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: CueColors.line))),
      child: _content(context, preview: true),
    ),
  );
}

/// `.vnote`: time chip, note, where it was taken.
class _VideoNoteRow extends StatelessWidget {
  const _VideoNoteRow(this.n);
  final NoteListEntry n;
  @override
  Widget build(BuildContext context) => InkWell(
    onTap: () => context.push('/take/${n.takeId}?pos=${n.positionMs}'),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(0, 12, 0, 18),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
            decoration: BoxDecoration(color: CueColors.flip(const Color(0xFFEFF0EB)), borderRadius: BorderRadius.circular(6)),
            child: Text(clockLabel(n.positionMs), style: cue(12)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  n.body.isEmpty ? '시점 표시' : n.body,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: cue(14.5, weight: FontWeight.w500),
                ),
                const SizedBox(height: 4),
                Text('${n.source}, ${n.takeTitle}', style: cue(13, color: CueColors.muted)),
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
  const _TakeRow(this.t, {required this.selecting});
  final TakeListEntry t;
  final bool selecting;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final exists = ref.watch(videoExistsProvider(t.take.mediaUri)).value != false;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 13),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: CueColors.line)),
      ),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              onTap: () => context.push('/take/${t.take.id}'),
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
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: cue(15, weight: FontWeight.w500),
                              ),
                            ),
                            if (t.take.isBest) ...[const SizedBox(width: 5), const CueIcon('star', size: 15, filled: true)],
                          ],
                        ),
                        const SizedBox(height: 5),
                        Text(
                          [if (!exists) '영상 파일 없음', if (t.sceneIndex >= 0) '씬 ${two(t.sceneIndex + 1)}', t.source, if (t.tally.isNotEmpty) t.tally].join(', '),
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
          if (selecting && exists) const SizedBox(width: 48),
          if (!selecting) ...[
            if (exists) CueIconButton('share', tooltip: '공유', onPressed: () => shareVideo(context, ref, t.take.mediaUri)),
            CueIconButton('more', tooltip: '더보기', onPressed: () => showTakeMenu(context, ref, t.take)),
          ],
        ],
      ),
    );
  }
}
