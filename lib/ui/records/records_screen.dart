import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/theme.dart';
import '../../data/records_page.dart';
import '../shoot/take_menu.dart';
import '../../data/trash.dart';
import '../../shoot/compare_clock.dart' show clockLabel;
import '../common/marker.dart';
import '../common/widgets.dart';
import '../common/trash_screen.dart';
import '../shoot/import_gallery_take.dart';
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

class _RecordsScreenState extends ConsumerState<RecordsScreen> with WidgetsBindingObserver, DeleteSelection<RecordsScreen> {
  bool _byScript = false;
  bool _takesTab = false;
  bool _selectingTakes = false;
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
  Map<(String?, String?), int> _groupCounts = {};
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
      _cancelComparison();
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
      final groups = reset ? await store.comparisonGroups() : _groupCounts;
      if (!mounted || generation != _pageGeneration) return;
      setState(() {
        _takePages.addAll(page);
        _groupCounts = groups;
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
  final _pickedTakes = <String>[];

  void _cancelComparison() {
    _selectingTakes = false;
    _pickedTakes.clear();
  }

  // Free takes form one group; scripted takes must share both IDs. A take
  // without a scene cannot establish a scripted comparison group.
  (String?, String?)? _comparisonGroup(TakeListEntry record) {
    final take = record.take;
    if (take.isFree) return (null, null);
    return take.sceneId == null ? null : (take.scriptId, take.sceneId);
  }

  List<TakeListEntry> _selectedRecords(List<TakeListEntry> takes) {
    final byId = {for (final record in takes) record.take.id: record};
    final selected = <TakeListEntry>[];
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

  void _toggleTake(TakeListEntry record, List<TakeListEntry> takes) {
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
    ref.listen(recordsRevisionProvider, (_, __) { if (mounted) { if (_takesRequested) _loadTakes(reset: true); _loadNotes(reset: true); } });
    final takes = _takePages;
    final notice = _takesTab
        ? (_pageError == null ? null : TextButton(onPressed: () => _loadTakes(reset: _takePages.isEmpty), child: const Text('다시 시도')))
        : (_notesError == null ? null : TextButton(onPressed: () => _loadNotes(reset: _notePages.isEmpty), child: const Text('다시 시도')));
    final pickedRecords = _selectedRecords(takes);
    final picked = pickedRecords.map((record) => record.take.id).toList();
    final comparisonGroups = _groupCounts;
    final canCompare = comparisonGroups.values.any((count) => count >= 2);
    bool canSelect(TakeListEntry record) => ((comparisonGroups[_comparisonGroup(record)] ?? 0) >= 2 || picked.contains(record.take.id)) &&
        (pickedRecords.isEmpty || _comparisonGroup(record) == _comparisonGroup(pickedRecords.first)) &&
        (picked.length < 2 || picked.contains(record.take.id));
    // Script memos and video time notes share the memo tab (design 5.7).
    final query = _search.text.trim().toLowerCase();
    final items = _takesTab
        ? [for (final t in takes) _Item(t.groupId, t.source, t.take.createdAt, deleteRow(TrashKind.take, t.take.id, _TakeRow(t, deleting: deleting, selecting: _selectingTakes, selected: picked.contains(t.take.id), enabled: !_selectingTakes || canSelect(t), onSelect: _selectingTakes ? () => _toggleTake(t, takes) : null, onLongPress: _selectingTakes ? null : () {
          setState(() => _selectingTakes = true);
          if (canSelect(t) && ref.read(videoExistsProvider(t.take.mediaUri)).value != false) _toggleTake(t, takes);
        })))]
        : [
            for (final n in _notePages)
              _Item(n.scriptId, n.source, n.date,
                deleteRow(n.isMemo ? TrashKind.memo : TrashKind.takeNote, n.id,
                  n.isMemo ? _MemoCard(n) : _VideoNoteRow(n))),
          ];
    final groups = <String, List<_Item>>{};
    for (final i in items) {
      (groups[_byScript ? i.scriptId : _dayKey(i.date)] ??= []).add(i);
    }
    final now = DateTime.now();
    return PopScope(
      canPop: !_selectingTakes && !deleting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && deleting) cancelDelete();
        if (!didPop && _selectingTakes) setState(_cancelComparison);
      },
      child: Scaffold(
        bottomNavigationBar: deleting ? deleteBar(_takesTab ? '테이크' : '메모') : _selectingTakes
            ? FootBar(
                children: [
                  CueButton('취소', onPressed: () => setState(_cancelComparison)),
                  CueButton(
                    '비교하기',
                    kind: CueButtonKind.primary,
                    onPressed: picked.length == 2
                        ? () async {
                            final current = _selectedRecords(_takePages);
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
              title: deleting ? (_takesTab ? '테이크 선택' : '메모 선택') : _selectingTakes ? '테이크 선택' : '노트',
              trailing: deleting || _selectingTakes ? null : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_takesTab && canCompare)
                    TextButton(
                      style: TextButton.styleFrom(minimumSize: const Size(48, 48), foregroundColor: CueColors.ink),
                      onPressed: () => setState(() => _selectingTakes = true),
                      child: Text('비교하기', style: cue(14, weight: FontWeight.w600)),
                    ),
                  if (items.isNotEmpty) deleteButton(_takesTab ? '테이크' : '메모'),
                ],
              ),
            ),
            if (!_selectingTakes && !deleting)
              Container(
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
              ),
            Expanded(
              child: Builder(builder: (context) {
                final children = <Widget>[
                  Padding(
                    padding: const EdgeInsets.only(top: 12, bottom: 8),
                    child: Row(
                      children: [
                        if (!_takesTab && !deleting) ...[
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
                  if (_takesTab && !_selectingTakes && !deleting)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: CueButton('갤러리에서 올리기', icon: 'plus', onPressed: _importing ? null : _importTake),
                    ),
                  ?notice,
                  if ((_takesTab && _pageLoading) || (!_takesTab && _notesLoading)) const Center(child: CircularProgressIndicator()),
                  if (items.isEmpty && notice == null && !((_takesTab && _pageLoading) || (!_takesTab && _notesLoading)))
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 40),
                      child: Text(
                        _selectingTakes
                            ? '비교할 테이크가 없어요.'
                            : _takesTab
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
  const _TakeRow(this.t, {required this.deleting, this.selecting = false, this.selected = false, this.enabled = true, this.onSelect, this.onLongPress});
  final TakeListEntry t;
  final bool deleting;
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
          if (selecting)
            Checkbox(
              value: selected,
              onChanged: enabled ? (_) => onSelect?.call() : null,
              activeColor: CueColors.ink,
              checkColor: CueColors.lime,
              side: BorderSide(color: CueColors.border, width: 1.5),
              semanticLabel: '${t.title} 선택',
            )
          else if (!deleting) ...[
            if (exists) CueIconButton('share', tooltip: '공유', onPressed: () => shareVideo(context, ref, t.take.mediaUri)),
            CueIconButton('more', tooltip: '더보기', onPressed: () => showTakeMenu(context, ref, t.take)),
          ],
        ],
      ),
    ),
  );
  }
}
