import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:video_player/video_player.dart';

import '../../app/theme.dart';
import '../../data/providers.dart';
import '../../data/queries.dart';
import '../../data/trash.dart';
import '../../domain/script.dart';
import '../../domain/take.dart';
import '../../media/cue_media.dart';
import '../../shoot/compare_clock.dart';
import '../common/line_text.dart';
import '../../shoot/take_names.dart';
import '../common/widgets.dart';
import '../common/trash_screen.dart';
import '../script/script_screen.dart' show two;
import 'common.dart';
import 'description_sheet.dart';

/// 테이크 보기 (design 5.6): play, the lines picked for this take, time notes,
/// best, share, delete. Free takes have no script and no lines.
class ReviewScreen extends ConsumerStatefulWidget {
  const ReviewScreen({super.key, required this.takeId, this.initialPositionMs});
  final String takeId;
  final int? initialPositionMs;
  @override
  ConsumerState<ReviewScreen> createState() => _ReviewScreenState();
}

class _ReviewScreenState extends ConsumerState<ReviewScreen> {
  Take? _take;
  Script? _script;
  List<TakeNote> _notes = const [];
  VideoPlayerController? _video;
  VideoAvailability? _availability;
  bool _loaded = false;
  bool _notesTab = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _editText.dispose();
    _video?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final takes = ref.read(takeRepositoryProvider);
    final t = await takes.getTake(widget.takeId);
    if (t == null) {
      if (mounted) setState(() => _loaded = true);
      return;
    }
    final s = t.scriptId == null
        ? null
        : await ref.read(scriptRepositoryProvider).getScript(t.scriptId!);
    final notes = await takes.notesFor(t.id);
    if (!mounted) return;
    final status = await recheckVideoAvailability(ref, t.mediaUri);
    if (!mounted) return;
    setState(() {
      _take = t;
      _script = s;
      _notesTab = t.lineIds.isEmpty;
      _notes = notes;
      _availability = status;
      _loaded = true;
    });
    if (status == VideoAvailability.available) _openVideo(t);
  }

  Future<void> _openVideo(Take t) async {
    final VideoPlayerController v;
    try {
      // Android keeps the last player's audio mixing for the whole app; the
      // compare screen turns it on, so turn it off again here.
      v = await ref
          .read(cueMediaProvider)
          .player(t.mediaUri, mixWithOthers: false);
    } catch (_) {
      if (mounted) setState(() => _availability = VideoAvailability.unavailable);
      return;
    }
    if (!mounted) {
      await v.dispose();
      return;
    }
    _video = v;
    v.addListener(() {
      if (mounted) setState(() {});
    });
    v
        .initialize()
        .then((_) async {
          if (widget.initialPositionMs != null)
            await v.seekTo(Duration(milliseconds: widget.initialPositionMs!));
          if (mounted) setState(() {});
        })
        .catchError((Object _) {
          if (mounted) setState(() => _availability = VideoAvailability.unavailable);
        });
  }

  int get _pos => _video?.value.position.inMilliseconds ?? 0;

  Future<void> _reloadNotes() async {
    final n = await ref.read(takeRepositoryProvider).notesFor(widget.takeId);
    refreshData(ref);
    if (mounted) setState(() => _notes = n);
  }

  Future<void> _addNote() async {
    final v = _video;
    await v?.pause();
    // value.position lags up to ~0.5 s while playing; ask the player directly.
    final ms = (await v?.position)?.inMilliseconds ?? _pos;
    final note = await ref
        .read(takeRepositoryProvider)
        .addNote(widget.takeId, ms);
    await _reloadNotes();
    if (mounted) await _editNote(note);
  }

  // .editor: the note being written, over the side panel.
  TakeNote? _editing;
  final _editText = TextEditingController();

  Future<void> _editNote(TakeNote n) async {
    final v = _video;
    if (_availability == VideoAvailability.available && v != null && v.value.isInitialized) {
      try {
        await v.seekTo(Duration(milliseconds: n.positionMs));
      } catch (_) {
        if (mounted) setState(() => _availability = VideoAvailability.unavailable);
      }
    }
    if (!mounted) return;
    setState(() {
      _editing = n;
      _editText.text = n.body;
    });
  }

  Future<void> _saveEdit() async {
    final n = _editing!;
    final body = _editText.text.trim();
    setState(() => _editing = null);
    if (body != n.body) {
      await ref.read(takeRepositoryProvider).updateNote(n.copyWith(body: body));
      await _reloadNotes();
    }
  }

  Future<void> _deleteNote(TakeNote n) async {
    if (await moveToTrash(context, ref, TrashKind.takeNote, n.id) && mounted) await _reloadNotes();
  }

  Future<void> _toggleBest() async {
    final t = _take!;
    try {
      await ref.read(takeRepositoryProvider).setBest(t.id, !t.isBest);
    } catch (_) {
      if (mounted) toast(context, '베스트 설정을 저장하지 못했어요.');
      return;
    }
    if (!mounted) return;
    refreshData(ref);
    setState(() => _take = t.copyWith(isBest: !t.isBest));
  }

  Future<void> _editDescription() async {
    final t = _take!;
    final v = _video;
    if (v != null && v.value.isInitialized && !v.value.hasError) await v.pause();
    if (!mounted) return;
    final value = await editTakeDescription(
      context,
      initial: t.description,
      onSave: (text) =>
          ref.read(takeRepositoryProvider).updateDescription(t.id, text),
    );
    if (value == null || !mounted) return;
    setState(() => _take = _take!.copyWith(description: value));
    refreshData(ref);
  }

  Future<void> _delete() async {
    final t = _take!;
    if (await moveToTrash(context, ref, TrashKind.take, t.id) && mounted) {
      context.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = _take, s = _script;
    if (t == null) {
      return Landscape(
        allowPortrait: true,
        showBars: true,
        child: Scaffold(
          appBar: const CueBar(title: '테이크 보기', height: 52),
          body: Center(
            child: _loaded
                ? Text('테이크를 찾을 수 없어요.', style: cue(14, color: CueColors.muted))
                : const SizedBox.shrink(),
          ),
        ),
      );
    }
    final i = s?.scenes.indexWhere((x) => x.id == t.sceneId) ?? -1;
    final v = _video;
    final ready = _availability == VideoAvailability.available && v != null && v.value.isInitialized && !v.value.hasError;
    return Landscape(
      allowPortrait: true,
      showBars: true,
      child: Scaffold(
        resizeToAvoidBottomInset: false,
        appBar: CueBar(
          title: takeLabel(
            fileName: t.fileName,
            takeNo: t.takeNo,
            scriptTitle: s?.title,
            sceneName: i < 0 ? null : s?.scenes[i].name,
          ),
          sub: s == null
              ? '자유 촬영'
              : i < 0
              ? null
              : '씬 ${two(i + 1)} ${s.scenes[i].name}',
          height: 52,
          actions: [
            if (ready)
              CueIconButton(
                'share',
                tooltip: '공유',
                onPressed: () => shareVideo(context, ref, t.mediaUri),
              ),
            CueIconButton(
              'star',
              tooltip: t.isBest ? '베스트 해제' : '베스트로 선택',
              semanticLabel: '베스트 테이크',
              selected: t.isBest,
              filled: t.isBest,
              background: t.isBest ? CueColors.green : null,
              onPressed: _toggleBest,
            ),
            CueIconButton('trash', tooltip: '테이크 삭제', onPressed: _delete),
          ],
        ),
        body: SafeArea(
          top: false,
          child: Flex(
            direction: MediaQuery.orientationOf(context) == Orientation.portrait ? Axis.vertical : Axis.horizontal,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // .vpanel
              Expanded(
                child: Container(
                  color: CueColors.panel,
                  padding: const EdgeInsets.fromLTRB(14, 14, 14, 4),
                  child: Column(
                    children: [
                      Expanded(
                        child: GestureDetector(
                          onTap: ready
                              ? () => v.value.isPlaying ? v.pause() : v.play()
                              : null,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(CueRadius.sm),
                            child: ColoredBox(
                              color: CueColors.preview,
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  if (ready)
                                    Center(
                                      child: AspectRatio(
                                        aspectRatio: v.value.aspectRatio,
                                        child: VideoPlayer(v),
                                      ),
                                    ),
                                  if (_availability != VideoAvailability.available || v?.value.hasError == true)
                                    Center(
                                      child: Text(
                                        _availability == VideoAvailability.missing ? VideoAvailability.missing.label : VideoAvailability.unavailable.label,
                                        style: cue(
                                          14,
                                          color: const Color(0xFFA8B19F),
                                        ),
                                      ),
                                    )
                                  else if (ready)
                                    Center(
                                      child: AnimatedOpacity(
                                        opacity: ready && v.value.isPlaying
                                            ? 0
                                            : 1,
                                        duration: const Duration(
                                          milliseconds: 160,
                                        ),
                                        child: Semantics(
                                          label: ready && v.value.isPlaying
                                              ? '일시정지'
                                              : '재생',
                                          button: true,
                                          child: PlayDisc(
                                            playing: ready && v.value.isPlaying,
                                          ),
                                        ),
                                      ),
                                    ),
                                  Positioned(
                                    left: 12,
                                    bottom: 10,
                                    child: Text(
                                      '${t.fileName}.mp4',
                                      style: cue(
                                        13,
                                        color: const Color(0xFFA8B19F),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      TimeLine(
                        positionMs: _pos,
                        durationMs: ready
                            ? v.value.duration.inMilliseconds
                            : t.durationMs,
                        onSeek: ready
                            ? (ms) => v.seekTo(Duration(milliseconds: ms))
                            : null,
                      ),
                    ],
                  ),
                ),
              ),
              // .side (+ .editor over it)
              SizedBox(
                width: MediaQuery.orientationOf(context) == Orientation.portrait ? null : 290,
                height: MediaQuery.orientationOf(context) == Orientation.portrait ? MediaQuery.sizeOf(context).height * 0.43 : null,
                child: _editing == null ? _side(s, i) : _editor(),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _side(Script? s, int i) {
    final lines = [
      for (final id in _take!.lineIds)
        if (s?.paragraphs.where((p) => p.id == id).firstOrNull case final p?) p,
    ];
    final notesTab = _notesTab || lines.isEmpty;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 14),
      decoration: BoxDecoration(
        border: Border(left: BorderSide(color: CueColors.line)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: _editDescription,
            borderRadius: BorderRadius.circular(CueRadius.sm),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _take!.description.isEmpty ? '설명 추가' : _take!.description,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: cue(
                        14,
                        color: _take!.description.isEmpty
                            ? CueColors.muted
                            : CueColors.ink,
                        height: 1.5,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  const CueIcon('edit', size: 18),
                ],
              ),
            ),
          ),
          Row(
            children: [
              if (lines.isNotEmpty) ...[
                CueTab(
                  '대사 ${lines.length}',
                  selected: !notesTab,
                  onTap: () => setState(() => _notesTab = false),
                ),
                const SizedBox(width: 16),
              ],
              CueTab(
                '영상 메모 ${_notes.length}',
                selected: notesTab,
                onTap: () => setState(() => _notesTab = true),
              ),
              const Spacer(),
              if (notesTab)
                InkWell(
                  borderRadius: BorderRadius.circular(CueRadius.sm),
                  onTap: _availability == VideoAvailability.available && _video?.value.isInitialized == true && _video?.value.hasError != true ? _addNote : null,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 44),
                    child: Center(
                      child: Text(
                        '+ 메모',
                        style: cue(
                          14,
                          color: _availability == VideoAvailability.available && _video?.value.isInitialized == true && _video?.value.hasError != true ? CueColors.ink : CueColors.muted,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Expanded(
            child: !notesTab
                ? ListView.separated(
                    itemCount: lines.length,
                    separatorBuilder: (_, _) =>
                        Divider(height: 1, color: CueColors.line),
                    itemBuilder: (_, k) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: LineText(lines[k], underline: false, size: 14),
                    ),
                  )
                : _notes.isEmpty
                ? const SizedBox.shrink()
                : ListView.separated(
                    itemCount: _notes.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 7),
                    itemBuilder: (_, k) {
                      final n = _notes[k];
                      return Material(
                        color: CueColors.green,
                        borderRadius: BorderRadius.circular(CueRadius.sm),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(CueRadius.sm),
                          onTap: () => _editNote(n),
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(10, 10, 4, 10),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Text(
                                    clockLabel(n.positionMs),
                                    style: cue(
                                      12,
                                      color: const Color(0xFF48543B),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 9),
                                Expanded(
                                  child: Text(
                                    n.body.isEmpty ? '메모 쓰기' : n.body,
                                    style: cue(
                                      14,
                                      height: 1.7,
                                      color: n.body.isEmpty
                                          ? CueColors.muted
                                          : CueColors.ink,
                                    ),
                                  ),
                                ),
                                CueIconButton(
                                  'close',
                                  tooltip: '영상 메모 삭제',
                                  size: 14,
                                  extent: 48,
                                  color: CueColors.muted,
                                  onPressed: () => _deleteNote(n),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: CueButton(
                  '테이크 목록',
                  height: 44,
                  fontSize: 14,
                  onPressed: () => context.canPop()
                      ? context.pop()
                      : context.go(
                          s == null ? '/records' : '/script/${s.id}/takes/$i',
                        ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: CueButton.primary(
                  '다시 촬영',
                  height: 44,
                  fontSize: 14,
                  onPressed: () => context.pushReplacement(
                    s == null ? '/shoot' : '/script/${s.id}/shoot/$i',
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _editor() => Container(
    padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
    decoration: BoxDecoration(
      color: Colors.white,
      border: Border(left: BorderSide(color: CueColors.line)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '${clockLabel(_editing!.positionMs)} 메모',
          style: cue(14, weight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: TextField(
            controller: _editText,
            autofocus: true,
            expands: true,
            maxLines: null,
            textAlignVertical: TextAlignVertical.top,
            style: cue(15, height: 1.8),
            decoration: cueInput(hint: '메모를 입력하세요'),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: CueButton(
                '닫기',
                height: 42,
                fontSize: 14,
                onPressed: () => setState(() => _editing = null),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: CueButton.primary(
                '저장',
                height: 42,
                fontSize: 14,
                onPressed: _saveEdit,
              ),
            ),
          ],
        ),
      ],
    ),
  );
}
