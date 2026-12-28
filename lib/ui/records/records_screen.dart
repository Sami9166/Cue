import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/theme.dart';
import '../../data/records_page.dart';
import '../shoot/take_selection.dart';
import '../../data/trash.dart';
import '../../shoot/compare_clock.dart' show clockLabel;
import '../common/coach_marks.dart';
import '../common/marker.dart';
import '../common/widgets.dart';
import '../common/trash_screen.dart';
import '../shoot/import_gallery_take.dart';
import '../script/script_screen.dart' show two;
import '../shoot/common.dart' show TakeTile, videoAvailabilityProvider;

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
  final _takeSearch = TextEditingController();
  bool _bestOnly = false;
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
        search: _takeSearch.text,
        best: _bestOnly,
        beforeCreatedAt: last?.take.createdAt,
        beforeId: last?.take.id,
        byScript: _byScript,
        beforeSource: last?.source,
        beforeScriptId: last?.groupId,
        beforeSceneSeq: last?.sceneSeq,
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

  void _searchLater(VoidCallback load) {
    setState(() {});
    _searchTimer?.cancel();
    _searchTimer = Timer(const Duration(milliseconds: 250), () {
      if (mounted) load();
    });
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
    if (state == AppLifecycleState.resumed) ref.invalidate(videoAvailabilityProvider);
  }

  @override
  ScrollController get listScroll => _scroll;

  @override
  void dispose() {
    _searchTimer?.cancel();
    _scroll.dispose();
    _search.dispose();
    _takeSearch.dispose();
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

  /// The group already names the script or the day, so a take adds the other.
  List<String> _details(TakeListEntry t, DateTime now) {
    if (_byScript) return [_timeLabel(t.take.createdAt, now), if (t.tally.isNotEmpty) t.tally];
    return [
      // Not after the scene: its name can fill the line.
      [t.source, if (t.tally.isNotEmpty) t.tally].join(', '),
      if (t.sceneIndex >= 0) '씬 ${two(t.sceneIndex + 1)} ${t.sceneName ?? ''}',
    ];
  }

  String _place(NoteListEntry n) => [
    if (!_byScript || n.scriptId.isEmpty) n.source,
    if (n.scriptId.isNotEmpty && n.sceneIndex >= 0) '씬 ${two(n.sceneIndex + 1)}',
    if (n.isMemo && n.speakerName.isNotEmpty) n.speakerName,
  ].join(', ');

  @override
  Widget build(BuildContext context) {
    ref.listen(recordsRevisionProvider, (_, _) {
      if (!mounted) return;
      if (selecting) cancelSelection();
      if (_takesRequested) _loadTakes(reset: true);
      _loadNotes(reset: true);
    });
    final now = DateTime.now();
    final takes = _takePages;
    final notice = _takesTab
        ? (_pageError == null ? null : TextButton(onPressed: () => _loadTakes(reset: _takePages.isEmpty), child: const Text('다시 시도')))
        : (_notesError == null ? null : TextButton(onPressed: () => _loadNotes(reset: _notePages.isEmpty), child: const Text('다시 시도')));
    // Script memos and video time notes share the memo tab (design 5.7).
    final query = (_takesTab ? _takeSearch : _search).text.trim().toLowerCase();
    final items = _takesTab
        ? [
            for (final t in takes)
              _Item(t.groupId, t.source, t.take.createdAt,
                selectionRow(TrashKind.take, t.take.id, TakeTile(t, details: _details(t, now), selecting: selecting), first: t == takes.first),
                scene: !_byScript || t.take.isFree ? null : t.sceneIndex < 0 ? '씬 없음' : '씬 ${two(t.sceneIndex + 1)} ${t.sceneName ?? ''}'),
          ]
        : [
            for (final n in _notePages)
              _Item(n.scriptId, n.source, n.date,
                selectionRow(n.isMemo ? TrashKind.memo : TrashKind.takeNote, n.id,
                  n.isMemo ? _MemoCard(n, place: _place(n)) : _VideoNoteRow(n, place: _place(n)), first: n == _notePages.first)),
          ];
    final groups = <String, List<_Item>>{};
    for (final i in items) {
      (groups[_byScript ? i.scriptId : _dayKey(i.date)] ??= []).add(i);
    }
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
                  return (await store.takeIds(search: _takeSearch.text, best: _bestOnly)).map((id) => (TrashKind.take, id));
                }
                final ids = await store.noteIds(query);
                return ids.map((n) => (n.isMemo ? TrashKind.memo : TrashKind.takeNote, n.id));
              }, total: (_takesTab ? _hasMore : _notesMore) ? null : items.length)
            else
              AppHead(
                title: '노트',
                trailing: _takesTab
                    ? Row(
                        children: [
                          BarTextButton('＋ 올리기', onPressed: _importing ? null : _importTake),
                          if (items.isNotEmpty) BarTextButton('선택', onPressed: startSelection),
                        ],
                      )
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
                        padding: const EdgeInsets.only(top: 12, bottom: 12),
                        child: CueSearchField(
                          key: ValueKey(_takesTab),
                          controller: _takesTab ? _takeSearch : _search,
                          hint: _takesTab ? '테이크 검색' : '대사나 메모 검색',
                          onChanged: (_) => _searchLater(
                            _takesTab ? () => _loadTakes(reset: true) : () => _loadNotes(reset: true),
                          ),
                          trailing: [
                            if (_takesTab)
                              _BestFilter(
                                on: _bestOnly,
                                onChanged: (v) {
                                  _bestOnly = v;
                                  _loadTakes(reset: true);
                                },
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
                    ],
                  )),
                  ?notice,
                  if ((_takesTab && _pageLoading) || (!_takesTab && _notesLoading)) const Center(child: CircularProgressIndicator()),
                  if (items.isEmpty && notice == null && !((_takesTab && _pageLoading) || (!_takesTab && _notesLoading)))
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 40),
                      child: Text(
                        query.isNotEmpty
                            ? '검색 결과가 없어요.'
                            : _takesTab
                            ? (_bestOnly ? '베스트 테이크가 없어요.' : '아직 테이크가 없어요.')
                            : '아직 메모가 없어요.',
                        textAlign: TextAlign.center,
                        style: cue(14, color: CueColors.muted),
                      ),
                    )
                  else if (items.isNotEmpty)
                    for (final (k, g) in groups.values.indexed) ...[
                      Container(
                        margin: EdgeInsets.only(top: k == 0 ? 4 : 26, bottom: _takesTab ? 6 : 0),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(_byScript ? g.first.title : _dayLabel(g.first.date, now), style: cue(16, weight: FontWeight.w600)),
                            ),
                            Text('${g.length}개', style: cue(13.5, color: CueColors.muted)),
                          ],
                        ),
                      ),
                      for (final (j, i) in g.indexed) ...[
                        if (i.scene != null && (j == 0 || g[j - 1].scene != i.scene))
                          Padding(
                            padding: EdgeInsets.only(top: j == 0 ? 0 : 20),
                            child: Text(i.scene!, style: cue(14, weight: FontWeight.w600, color: CueColors.deepGreen)),
                          ),
                        i.child,
                      ],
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

/// Star beside the search: an outline, filled with lime while only best takes show.
class _BestFilter extends StatelessWidget {
  const _BestFilter({required this.on, required this.onChanged});
  final bool on;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => Transform.translate(
    // Hangul sits a little below the middle of its line.
    offset: const Offset(0, 1.2),
    child: Stack(
      alignment: Alignment.center,
      children: [
        if (on) CueIcon('star', size: _size, filled: true, color: CueColors.lime),
        CueIconButton('star', tooltip: '베스트만 보기', selected: on, size: _size, extent: 44, onPressed: () => onChanged(!on)),
      ],
    ),
  );

  /// As tall as the 14pt label beside it.
  static const _size = 19.0;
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

/// 12월 26일 오후 3:20, with the year once it is over.
String _timeLabel(DateTime d, DateTime now) =>
    '${d.year == now.year ? '' : '${d.year}년 '}${d.month}월 ${d.day}일 '
    '${d.hour < 12 ? '오전' : '오후'} ${d.hour % 12 == 0 ? 12 : d.hour % 12}:${two(d.minute)}';

class _Item {
  const _Item(this.scriptId, this.title, this.date, this.child, {this.scene});
  final String scriptId;
  final String title;
  final DateTime date;
  final Widget child;

  /// Heading over the takes of one scene, in the by-script order.
  final String? scene;
}

class _MemoCard extends StatelessWidget {
  const _MemoCard(this.r, {required this.place});
  final NoteListEntry r;
  final String place;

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
        if (preview) _Place(place),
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
      padding: const EdgeInsets.symmetric(vertical: 14),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: CueColors.line))),
      child: _content(context, preview: true),
    ),
  );
}

/// Where a memo was left: the last line of both kinds.
class _Place extends StatelessWidget {
  const _Place(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => text.isEmpty
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: cue(13, color: CueColors.muted)),
        );
}

/// `.vnote`: laid out like a script memo, with the marked time for the line.
class _VideoNoteRow extends StatelessWidget {
  const _VideoNoteRow(this.n, {required this.place});
  final NoteListEntry n;
  final String place;
  @override
  Widget build(BuildContext context) => InkWell(
    onTap: () => context.push('/take/${n.takeId}?pos=${n.positionMs}'),
    child: Container(
      padding: const EdgeInsets.symmetric(vertical: 14),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: CueColors.line))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              MarkedLine(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CueIcon('play', size: 11, filled: true, color: CueColors.ink),
                    const SizedBox(width: 5),
                    Text(clockLabel(n.positionMs), style: cue(15.5, weight: FontWeight.w600, height: 1.6)),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(n.takeTitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: cue(15.5, weight: FontWeight.w500, height: 1.6)),
              ),
            ],
          ),
          if (n.body.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(n.body, maxLines: 3, overflow: TextOverflow.ellipsis, style: cue(14.5, height: 1.6)),
          ],
          _Place(place),
        ],
      ),
    ),
  );
}
