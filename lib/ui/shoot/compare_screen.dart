import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:video_player/video_player.dart';

import '../../media/cue_media.dart';

import '../../app/theme.dart';
import '../../data/providers.dart';
import '../../data/queries.dart';
import '../../domain/take.dart';
import '../../shoot/compare_clock.dart';
import '../common/coach_marks.dart';
import '../common/widgets.dart';
import '../script/script_screen.dart' show two;
import 'common.dart';

class _Side {
  _Side(this.take, this.notes, this.video);
  final Take take;
  List<TakeNote> notes;
  final VideoPlayerController video;
  int? mark;

  /// The memo list covers the video.
  bool listOpen = false;
  bool addingNote = false;
  int get pos => video.value.position.inMilliseconds;
  int get duration => video.value.duration.inMilliseconds;

  /// The memo for this moment: the last one passed, else the first one ahead.
  /// A seek can land a few ms early, so allow a little slack.
  TakeNote? get currentNote {
    TakeNote? now;
    for (final n in notes) {
      if (now == null || n.positionMs <= pos + 50) now = n;
    }
    return now;
  }
}

/// A·B 비교 (design 5.6). Free play until both marks are set, then one play
/// button and one slider move both from the marks. Marks are not stored.
class CompareScreen extends ConsumerStatefulWidget {
  const CompareScreen({super.key, required this.takeA, required this.takeB});
  final String takeA;
  final String takeB;
  @override
  ConsumerState<CompareScreen> createState() => _CompareScreenState();
}

class _CompareScreenState extends ConsumerState<CompareScreen>
    with WidgetsBindingObserver {
  _Side? _a, _b;
  final _coach = CoachTargets();
  String? _error;
  bool _soundA = true;
  bool _playing = false;
  bool _busy = false;
  bool _seeking = false;
  int _lastPa = -1;
  int _lastPb = -1;
  int _stalledA = 0;
  int _stalledB = 0;
  Timer? _sync;
  final _controllers = <VideoPlayerController>[];

  /// Bumped whenever linked play stops or the marks change, so a start that
  /// is still awaiting the players knows it is stale.
  int _gen = 0;

  /// No resync seek before this time (ms since epoch): every seek makes the
  /// video load, and seeking again before it settles only widens the gap.
  int _resyncAfter = 0;

  /// Slider drag: the shared time shown while dragging, and the latest one
  /// still to seek to. Seeks run one at a time.
  int? _dragT;
  int? _scrubTarget;
  bool _scrubbing = false;

  /// The memo being written, and the one just added (lit for a moment).
  (_Side, TakeNote)? _editing;
  final _editText = TextEditingController();
  bool _savingNote = false;
  String? _freshNote;
  Timer? _freshTimer;

  AlignedPair? get _pair => _a?.mark != null && _b?.mark != null
      ? AlignedPair(
          alignA: _a!.mark!,
          alignB: _b!.mark!,
          durationA: _a!.duration,
          durationB: _b!.duration,
        )
      : null;

  /// The taller of the two shapes, so both videos get boxes of one height.
  double get _narrowest {
    final a = _a!.video.value.aspectRatio, b = _b!.video.value.aspectRatio;
    return a < b ? a : b;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _open();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      if (_playing) _stopLinked();
    } else if (state == AppLifecycleState.resumed &&
        _pair != null &&
        !_playing) {
      // video_player restarts each player that was playing when the app left.
      // Linked play was stopped then, so keep both still; the microtask runs
      // after every observer has had its turn.
      scheduleMicrotask(_pauseBoth);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _gen++;
    _sync?.cancel();
    _freshTimer?.cancel();
    _editText.dispose();
    // Every controller ever created, including ones whose initialize failed.
    for (final c in _controllers) {
      c.dispose();
    }
    super.dispose();
  }

  Future<_Side> _side(String id) async {
    final repo = ref.read(takeRepositoryProvider);
    final t = await repo.getTake(id) ?? (throw StateError('테이크를 찾을 수 없어요.'));
    if (!mounted) throw StateError('Comparison closed');
    // Both players must keep playing when the other starts. Muting B alone
    // does not stop Android from letting B take audio focus away from A.
    final v = await ref
        .read(cueMediaProvider)
        .player(t.mediaUri, mixWithOthers: true);
    if (!mounted) {
      await v.dispose();
      throw StateError('Comparison closed');
    }
    _controllers.add(v);
    final side = _Side(t, await repo.notesFor(id), v);
    if (!mounted) throw StateError('Comparison closed');
    await v.initialize();
    v.addListener(() {
      if (mounted) setState(() {});
    });
    return side;
  }

  Future<void> _open() async {
    try {
      final r = await Future.wait([_side(widget.takeA), _side(widget.takeB)]);
      if (!mounted) return;
      setState(() {
        _a = r[0];
        _b = r[1];
      });
      await _safely('volume', _applySound);
    } catch (error, stack) {
      debugPrint('CueCompare: opening videos failed: $error\n$stack');
      _showSinglePlaybackFallback();
    }
  }

  Future<void> _applySound() async {
    await Future.wait([
      if (_a case final a?) a.video.setVolume(_soundA ? 1 : 0),
      if (_b case final b?) b.video.setVolume(_soundA ? 0 : 1),
    ]);
  }

  void _showSinglePlaybackFallback() {
    if (!mounted || _error != null) return;
    _sync?.cancel();
    _gen++;
    setState(() {
      _playing = false;
      _a = _b = null;
      _editing = null;
      _error = '두 영상을 동시에 재생할 수 없어요.';
    });
    // Free both decoders before opening a single take.
    _releasePlayers = Future.wait([
      for (final c in _controllers) _safely('dispose', c.dispose),
    ]);
    _controllers.clear();
  }

  Future<void>? _releasePlayers;

  Future<void> _viewTake(String id) async {
    if (_openingTake) return;
    _openingTake = true;
    try {
      await _releasePlayers;
      if (mounted) await context.push<void>('/take/$id');
    } finally {
      _openingTake = false;
    }
  }

  bool _openingTake = false;

  Future<void> _seekLinked(AlignedPair p, int t) async {
    final (pa, pb) = p.positionsAt(t);
    await Future.wait([
      _a!.video.seekTo(Duration(milliseconds: pa)),
      _b!.video.seekTo(Duration(milliseconds: pb)),
    ]);
  }

  /// Slider drag: seeks both to the latest dragged time, one seek at a time.
  Future<void> _scrubTo(AlignedPair p, int t) async {
    _scrubTarget = t;
    if (_scrubbing) return;
    _scrubbing = true;
    try {
      while (_scrubTarget != null && mounted) {
        final next = _scrubTarget!;
        _scrubTarget = null;
        await _seekLinked(p, next);
      }
    } catch (error, stack) {
      debugPrint('CueCompare: seeking failed: $error\n$stack');
    } finally {
      _scrubbing = false;
    }
  }

  /// Runs one player command; a failure is logged, never thrown.
  Future<void> _safely(String what, Future<void> Function() command) async {
    try {
      await command();
    } catch (error, stack) {
      debugPrint('CueCompare: $what failed: $error\n$stack');
    }
  }

  Future<void> _pauseBoth() async {
    if (!mounted) return; // the players are disposed with the screen
    await Future.wait([
      for (final s in [_a, _b])
        if (s != null) _safely('pause', s.video.pause),
    ]);
  }

  Future<void> _playLinked() async {
    final p = _pair;
    if (p == null || _busy) return;
    if (_playing) return _stopLinked();
    _busy = true;
    final gen = ++_gen;
    try {
      _sync?.cancel();
      var t = p.sharedTimeOf(
        positionA: (await _a!.video.position)?.inMilliseconds ?? _a!.pos,
      );
      if (t >= p.maxT) t = p.minT;
      await _seekLinked(p, t);
      await _applySound();
      if (gen != _gen || !mounted) return;
      await Future.wait([_a!.video.play(), _b!.video.play()]);
      if (gen != _gen || !mounted) {
        // Stopped or re-marked while starting: do not leave them running.
        await _pauseBoth();
        return;
      }
      setState(() => _playing = true);
      _lastPa = -1;
      _lastPb = -1;
      _stalledA = 0;
      _stalledB = 0;
      _resyncAfter = 0;
      _sync = Timer.periodic(
        const Duration(milliseconds: 300),
        (_) => _tick(p, gen),
      );
    } catch (error, stack) {
      debugPrint('CueCompare: starting playback failed: $error\n$stack');
      await _stopLinked();
      _showSinglePlaybackFallback();
    } finally {
      _busy = false;
    }
  }

  Future<void> _tick(AlignedPair p, int gen) async {
    if (_seeking || !mounted || gen != _gen) return;
    _seeking = true;
    try {
      final a = _a!, b = _b!;
      final pa = (await a.video.position)?.inMilliseconds ?? a.pos;
      final pb = (await b.video.position)?.inMilliseconds ?? b.pos;
      if (!mounted || !_playing || gen != _gen) return;
      if (p.sharedTimeOf(positionA: pa) >= p.maxT) {
        await _stopLinked();
        return;
      }
      if (!a.video.value.hasError &&
          !b.video.value.hasError &&
          (a.video.value.isBuffering || b.video.value.isBuffering)) {
        // Loading is not evidence that the device cannot decode two videos.
        _lastPa = -1;
        _lastPb = -1;
        _stalledA = 0;
        _stalledB = 0;
        return;
      }
      _stalledA = _lastPa >= 0 && (pa - _lastPa).abs() < 30 ? _stalledA + 1 : 0;
      _stalledB = _lastPb >= 0 && (pb - _lastPb).abs() < 30 ? _stalledB + 1 : 0;
      _lastPa = pa;
      _lastPb = pb;
      if (_stalledA >= 20 ||
          _stalledB >= 20 ||
          a.video.value.hasError ||
          b.video.value.hasError) {
        debugPrint(
          'CueCompare: playback stopped; A=$pa playing=${a.video.value.isPlaying} error=${a.video.value.errorDescription}; B=$pb playing=${b.video.value.isPlaying} error=${b.video.value.errorDescription}',
        );
        await _stopLinked();
        _showSinglePlaybackFallback();
        return;
      }
      // Only the muted video is corrected, so the sound never breaks up.
      final drift = p.driftMs(positionA: pa, positionB: pb);
      final (heard, muted, mutedAt, ahead) = _soundA
          ? (a.video, b.video, pb, drift)
          : (b.video, a.video, pa, -drift);
      await _setSpeed(heard, 1);
      if (!mounted || gen != _gen) return;
      final now = DateTime.now().millisecondsSinceEpoch;
      if (ahead.abs() > 2000 && now >= _resyncAfter) {
        _resyncAfter = now + 1500;
        _lastPa = _lastPb = -1;
        _stalledA = _stalledB = 0;
        await muted.seekTo(Duration(milliseconds: mutedAt - ahead));
        return;
      }
      // A seek takes longer to load than a small gap is worth and leaves the
      // video behind again, so close the gap with speed instead.
      // Near the end go slower, or the video overshoots.
      final gap = ahead.abs();
      final correcting = muted.value.playbackSpeed != 1;
      final change = gap <= (correcting ? 40 : 100)
          ? 0.0
          : gap <= 300
          ? .1
          : .25;
      await _setSpeed(muted, ahead > 0 ? 1 - change : 1 + change);
    } catch (error, stack) {
      debugPrint('CueCompare: synchronizing playback failed: $error\n$stack');
      await _stopLinked();
      _showSinglePlaybackFallback();
    } finally {
      _seeking = false;
    }
  }

  Future<void> _setSpeed(VideoPlayerController v, double speed) async {
    if (v.value.playbackSpeed != speed) await v.setPlaybackSpeed(speed);
  }

  /// Never throws: it runs from catch blocks and timer callbacks.
  Future<void> _stopLinked() async {
    _gen++;
    _sync?.cancel();
    await _pauseBoth();
    if (!mounted) return;
    await Future.wait([
      for (final s in [_a, _b])
        if (s != null) _safely('speed', () => _setSpeed(s.video, 1)),
    ]);
    if (mounted) setState(() => _playing = false);
  }

  void _unlink() {
    _stopLinked();
    setState(() {
      _a!.mark = null;
      _b!.mark = null;
    });
  }

  /// Marks [s] where it is. Once both are marked, both stop so linked play
  /// starts together from the marks.
  Future<void> _mark(_Side s) async {
    await _safely('pause', s.video.pause);
    final ms = (await s.video.position)?.inMilliseconds ?? s.pos;
    if (!mounted) return;
    setState(() => s.mark = ms);
    if (_pair != null) {
      _gen++;
      await _pauseBoth();
    }
  }

  Future<void> _reloadNotes(_Side s) async {
    final notes = await ref.read(takeRepositoryProvider).notesFor(s.take.id);
    if (!mounted) return;
    refreshData(ref);
    setState(() => s.notes = notes);
  }

  /// Marks this moment without stopping playback; the text can come later.
  Future<void> _addNote(_Side s) async {
    if (s.addingNote) return;
    s.addingNote = true;
    try {
      // value.position lags while playing; ask the player directly.
      final ms = (await s.video.position)?.inMilliseconds ?? s.pos;
      if (!mounted) return;
      // Marking the same moment twice brings back the empty memo there.
      final note =
          s.notes
              .where((n) => n.body.isEmpty && (n.positionMs - ms).abs() < 1000)
              .firstOrNull ??
          await ref.read(takeRepositoryProvider).addNote(s.take.id, ms);
      if (!mounted) return;
      s.listOpen = false;
      _freshNote = note.id;
      _freshTimer?.cancel();
      _freshTimer = Timer(const Duration(seconds: 3), () {
        if (mounted) setState(() => _freshNote = null);
      });
      await _reloadNotes(s);
    } catch (error, stack) {
      debugPrint('CueCompare: adding a memo failed: $error\n$stack');
      if (mounted) toast(context, '메모를 저장하지 못했어요.');
    } finally {
      s.addingNote = false;
    }
  }

  /// Goes to the memo; one without text opens for writing.
  Future<void> _openNote(_Side s, TakeNote n) async {
    _freshNote = null;
    setState(() => s.listOpen = false);
    final p = _pair;
    if (n.body.isEmpty) {
      await (_playing ? _stopLinked() : _pauseBoth());
      if (!mounted) return;
      setState(() {
        _editText.clear();
        _editing = (s, n);
      });
    }
    if (p == null) {
      await _safely(
        'seek',
        () => s.video.seekTo(Duration(milliseconds: n.positionMs)),
      );
      return;
    }
    // Both players jump: that is not a stall or a drift to correct.
    _lastPa = _lastPb = -1;
    _resyncAfter = DateTime.now().millisecondsSinceEpoch + 1500;
    await _scrubTo(p, (n.positionMs - s.mark!).clamp(p.minT, p.maxT));
  }

  Future<void> _closeEditor() async {
    if (_editText.text.trim().isNotEmpty && !await confirmDiscard(context)) {
      return;
    }
    if (mounted) setState(() => _editing = null);
  }

  Future<void> _saveNote() async {
    final (s, n) = _editing!;
    if (_savingNote) return;
    final body = _editText.text.trim();
    if (body.isEmpty) return setState(() => _editing = null);
    _savingNote = true;
    try {
      await ref.read(takeRepositoryProvider).updateNote(n.copyWith(body: body));
      if (!mounted) return;
      setState(() => _editing = null);
      await _reloadNotes(s);
    } catch (error, stack) {
      debugPrint('CueCompare: saving a memo failed: $error\n$stack');
      if (mounted) toast(context, '메모를 저장하지 못했어요.');
    } finally {
      _savingNote = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final a = _a, b = _b, p = _pair;
    final writing = _editing != null;
    final portrait = MediaQuery.orientationOf(context) == Orientation.portrait;
    final stacked =
        portrait &&
        (writing ||
            (a != null &&
                b != null &&
                a.video.value.aspectRatio > 1 &&
                b.video.value.aspectRatio > 1));
    Widget side(String k, _Side s) => Expanded(
      child: writing && _editing!.$1 != s
          ? _editor()
          : !portrait || stacked
          ? _panel(k, s, p != null)
          // Side by side, a box is only as tall as the videos need. The rest
          // of the screen goes to the controls, which keep at least 170.
          : LayoutBuilder(
              builder: (context, box) => _panel(
                k,
                s,
                p != null,
                videoHeight: min(
                  box.maxWidth / _narrowest,
                  max(0, box.maxHeight - 170),
                ),
              ),
            ),
    );
    final screen = Landscape(
      allowPortrait: true,
      child: Scaffold(
        backgroundColor: CueColors.dark,
        // The keyboard takes half the screen: leave the rest to the video.
        appBar: writing
            ? null
            : const CueBar(title: '테이크 비교', dark: true, height: 52),
        body: SafeArea(
          top: writing,
          child: _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _error!,
                          textAlign: TextAlign.center,
                          style: cue(14, color: Colors.white, height: 1.6),
                        ),
                        const SizedBox(height: 18),
                        Row(
                          children: [
                            Expanded(
                              child: CueButton(
                                'A 영상 보기',
                                height: 44,
                                fontSize: 14,
                                onPressed: () => _viewTake(widget.takeA),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: CueButton(
                                'B 영상 보기',
                                height: 44,
                                fontSize: 14,
                                onPressed: () => _viewTake(widget.takeB),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                )
              : a == null || b == null
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: 28,
                        height: 28,
                        child: CircularProgressIndicator(
                          color: CueColors.lime,
                          strokeWidth: 3,
                        ),
                      ),
                      const SizedBox(height: 14),
                      Text(
                        '영상 불러오는 중',
                        style: cue(14, color: CueColors.onDark),
                      ),
                    ],
                  ),
                )
              : Column(
                  children: [
                    Expanded(
                      child: Padding(
                        padding: portrait && !stacked
                            ? const EdgeInsets.fromLTRB(8, 4, 8, 4)
                            : const EdgeInsets.fromLTRB(12, 10, 12, 4),
                        child: Flex(
                          direction: stacked ? Axis.vertical : Axis.horizontal,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            side('A', a),
                            const SizedBox(width: 10, height: 10),
                            side('B', b),
                          ],
                        ),
                      ),
                    ),
                    if (stacked && !writing) ...[
                      _portraitControls('A', a, p != null),
                      _portraitControls('B', b, p != null),
                    ],
                    if (writing) const SizedBox(height: 6) else _foot(a, b, p),
                  ],
                ),
        ),
      ),
    );
    final ready =
        a != null &&
        b != null &&
        _error == null &&
        !_playing &&
        !_busy &&
        a.mark == null &&
        b.mark == null &&
        !a.video.value.isPlaying &&
        !b.video.value.isPlaying &&
        MediaQuery.orientationOf(context) == Orientation.landscape;
    return PopScope(
      canPop: !writing,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _closeEditor();
      },
      child: CoachMarks(
        targets: _coach,
        guide: ready ? CoachGuide.compare : null,
        child: screen,
      ),
    );
  }

  // .cpanel
  Widget _panel(String k, _Side s, bool linked, {double? videoHeight}) {
    final columns = videoHeight != null;
    final portrait = MediaQuery.orientationOf(context) == Orientation.portrait;
    final v = s.video;
    final soundHere = (k == 'A') == _soundA;
    final playing = v.value.isPlaying;
    final writing = _editing != null;
    final borderColor = writing
        ? Colors.transparent
        : linked
        ? (playing ? CueColors.lime : Colors.transparent)
        : playing
        ? CueColors.lime
        : s.mark != null
        ? const Color(0x997FB23B)
        : Colors.transparent;
    Widget fit(Widget video) => videoHeight == null
        ? Expanded(child: video)
        : SizedBox(height: videoHeight, child: video);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        fit(
          GestureDetector(
            onTap: writing
                ? null
                : linked
                ? _playLinked
                : () => _safely(
                    playing ? 'pause' : 'play',
                    playing ? v.pause : v.play,
                  ),
            child: Container(
              decoration: BoxDecoration(
                color: CueColors.darkPanel,
                borderRadius: BorderRadius.circular(CueRadius.sm),
                border: Border.all(color: borderColor, width: 2),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(CueRadius.sm - 2),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Center(
                      child: AspectRatio(
                        aspectRatio: v.value.aspectRatio,
                        child: VideoPlayer(v),
                      ),
                    ),
                    if (!writing)
                      Center(
                        child: AnimatedOpacity(
                          opacity: playing ? 0 : 1,
                          duration: const Duration(milliseconds: 160),
                          child: Semantics(
                            label: '$k ${playing ? '멈춤' : '재생'}',
                            button: true,
                            child: const PlayDisc(playing: false),
                          ),
                        ),
                      ),
                    // .ctag
                    Positioned(
                      left: 8,
                      right: 8,
                      top: 8,
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0x66000000),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Flexible(
                                child: Text(
                                  '$k 테이크 ${two(s.take.takeNo)}${s.take.isBest ? ' ★' : ''}',
                                  style: cue(14, color: Colors.white),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (soundHere) ...[
                                const SizedBox(width: 5),
                                const CueIcon(
                                  'sound',
                                  size: 13,
                                  color: Colors.white,
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                    if (linked && !writing)
                      Positioned(
                        left: 12,
                        bottom: 10,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0x66000000),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            portrait
                                ? clockLabel(s.pos)
                                : '시작 ${clockLabel(s.mark ?? 0)} / 현재 ${clockLabel(s.pos)}',
                            style: cue(14, color: const Color(0xFFD7E4CA)),
                          ),
                        ),
                      ),
                    if (s.listOpen && !writing && !columns)
                      Positioned.fill(
                        child: _NoteList(
                          notes: s.notes,
                          current: s.currentNote,
                          onTap: (n) => _openNote(s, n),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (columns && !linked) ...[
          if (_a!.take.description.isNotEmpty ||
              _b!.take.description.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                s.take.description,
                style: cue(14, color: CueColors.onDarkSoft, height: 1.4),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  clockLabel(s.pos),
                  style: cue(13, color: CueColors.onDark),
                ),
                Text(
                  clockLabel(s.duration),
                  style: cue(13, color: CueColors.onDarkSoft),
                ),
              ],
            ),
          ),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 3,
              activeTrackColor: CueColors.lime,
              inactiveTrackColor: const Color(0x44FFFFFF),
              thumbColor: CueColors.lime,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
              overlayShape: SliderComponentShape.noOverlay,
            ),
            child: SizedBox(
              height: 42,
              child: Slider(
                padding: const EdgeInsets.symmetric(horizontal: 7),
                semanticFormatterCallback: (ms) =>
                    '$k ${clockLabel(ms.round())}',
                min: 0,
                max: s.duration <= 0 ? 1 : s.duration.toDouble(),
                value: s.pos.clamp(0, s.duration).toDouble(),
                onChanged: (ms) => _safely(
                  'seek',
                  () => v.seekTo(Duration(milliseconds: ms.round())),
                ),
              ),
            ),
          ),
          SizedBox(height: 48, child: _markButton(k, s)),
        ],
        if (columns) ...[
          if (linked)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: _NotePill(
                icon: 'edit',
                label: '메모',
                semanticLabel: '$k 메모 남기기',
                outlined: true,
                wide: true,
                onTap: () => _addNote(s),
              ),
            ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 6),
              child: s.notes.isEmpty
                  ? null
                  : ClipRRect(
                      borderRadius: BorderRadius.circular(CueRadius.sm),
                      child: _NoteList(
                        notes: s.notes,
                        current: s.currentNote,
                        inline: true,
                        onTap: (n) => _openNote(s, n),
                      ),
                    ),
            ),
          ),
        ],
        if (portrait &&
            !columns &&
            !writing &&
            !linked &&
            (_a!.notes.isNotEmpty || _b!.notes.isNotEmpty))
          SizedBox(
            height: 44,
            child: Row(children: _noteRow(k, s, compact: true)),
          ),
        // Linked play gives this line to the memos.
        if (!linked &&
            !writing &&
            !columns &&
            (portrait
                ? (_a!.take.description.isNotEmpty ||
                      _b!.take.description.isNotEmpty)
                : s.take.description.isNotEmpty))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Text(
              s.take.description,
              style: cue(14, color: CueColors.onDarkSoft, height: 1.4),
              maxLines: portrait ? 1 : 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        if (linked && !writing && !portrait)
          SizedBox(height: 46, child: Row(children: _noteRow(k, s, add: true))),
        if (!linked && !writing && !portrait) ...[
          // .ctl
          SizedBox(
            height: 34,
            child: TimeLine(
              positionMs: s.pos,
              durationMs: s.duration,
              dark: true,
              onSeek: (ms) =>
                  _safely('seek', () => v.seekTo(Duration(milliseconds: ms))),
            ),
          ),
          // .sync-row
          SizedBox(
            height: 48,
            child: Row(
              children: [
                ..._noteRow(k, s),
                const SizedBox(width: 6),
                _markButton(k, s),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _markButton(String k, _Side s) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: () => _mark(s),
    child: Center(
      child: SizedBox(
        key: _coach[k == 'A' ? CoachPoint.matchA : CoachPoint.matchB],
        height: 38,
        child: Material(
          color: s.mark == null ? Colors.transparent : CueColors.lime,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(color: CueColors.lime),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => _mark(s),
            child: Container(
              constraints: const BoxConstraints(minHeight: 34),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              alignment: Alignment.center,
              child: Text(
                s.mark == null ? '시작점 지정' : '✓ ${clockLabel(s.mark!)}',
                style: cue(
                  14,
                  weight: s.mark == null ? FontWeight.w400 : FontWeight.w600,
                  color: s.mark == null ? CueColors.lime : CueColors.onLime,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  Widget _portraitControls(String k, _Side s, bool linked) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: SizedBox(
        height: 48,
        child: Row(
          children: [
            SizedBox(
              width: 24,
              child: Text(
                k,
                style: cue(
                  16,
                  weight: FontWeight.w700,
                  color: CueColors.onDark,
                ),
              ),
            ),
            if (linked)
              ..._noteRow(
                k,
                s,
                add: true,
                compact: MediaQuery.sizeOf(context).width < 360,
              )
            else ...[
              Expanded(
                child: TimeLine(
                  positionMs: s.pos,
                  durationMs: s.duration,
                  dark: true,
                  onSeek: (ms) => _safely(
                    'seek',
                    () => s.video.seekTo(Duration(milliseconds: ms)),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              _markButton(k, s),
            ],
          ],
        ),
      ),
    );
  }

  /// One line however many memos there are: the current one, and how many
  /// there are in all (opens the list over the video).
  List<Widget> _noteRow(
    String k,
    _Side s, {
    bool add = false,
    bool compact = false,
  }) {
    // A memo just marked holds its place, so the next one can't slide in
    // under the finger about to tap it.
    final n =
        s.notes.where((n) => n.id == _freshNote).firstOrNull ?? s.currentNote;
    return [
      Expanded(
        child: n == null
            ? Text('메모 없음', style: cue(14, color: const Color(0xFF7D8676)))
            : Align(
                alignment: Alignment.centerLeft,
                child: _NotePill(
                  time: compact ? null : clockLabel(n.positionMs),
                  label: n.body.isEmpty ? '메모 쓰기' : n.body,
                  outlined: n.body.isEmpty,
                  color: n.id == _freshNote ? CueColors.lime : null,
                  onTap: () => _openNote(s, n),
                ),
              ),
      ),
      if (n != null) ...[
        const SizedBox(width: 6),
        _NotePill(
          icon: 'note',
          label: '${s.notes.length}',
          semanticLabel: '$k 메모 ${s.notes.length}개',
          color: s.listOpen ? CueColors.onDarkSoft : null,
          onTap: () => setState(() => s.listOpen = !s.listOpen),
        ),
      ],
      if (add) ...[
        const SizedBox(width: 6),
        _NotePill(
          icon: 'edit',
          label: '메모',
          semanticLabel: '$k 메모 남기기',
          outlined: true,
          onTap: () => _addNote(s),
        ),
      ],
    ];
  }

  Widget _editor() {
    final (s, n) = _editing!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '${s == _a ? 'A' : 'B'} ${clockLabel(n.positionMs)} 메모',
                style: cue(14, weight: FontWeight.w600, color: CueColors.lime),
              ),
            ),
            CueIconButton(
              'close',
              tooltip: '닫기',
              size: 20,
              extent: 44,
              color: CueColors.onDarkSoft,
              onPressed: _closeEditor,
            ),
            const SizedBox(width: 4),
            CueButton.primary(
              '저장',
              height: 38,
              fontSize: 14,
              onPressed: _saveNote,
            ),
          ],
        ),
        const SizedBox(height: 4),
        Expanded(
          child: TextField(
            controller: _editText,
            autofocus: true,
            // Wraps like a note, but the keyboard's done key saves it.
            expands: true,
            maxLines: null,
            keyboardType: TextInputType.text,
            textInputAction: TextInputAction.done,
            // Keep the keyboard until the memo is saved.
            onEditingComplete: _saveNote,
            textAlignVertical: TextAlignVertical.top,
            cursorColor: CueColors.lime,
            style: cue(15, height: 1.5, color: Colors.white),
            decoration: cueInput(hint: '메모를 입력하세요', dark: true),
          ),
        ),
      ],
    );
  }

  // .cmp-foot
  Widget _foot(_Side a, _Side b, AlignedPair? p) {
    final sound = _SoundToggle(
      key: _coach[CoachPoint.sound],
      soundA: _soundA,
      onChanged: (v) {
        setState(() => _soundA = v);
        _safely('volume', _applySound);
      },
    );
    final portrait = MediaQuery.orientationOf(context) == Orientation.portrait;
    final children = <Widget>[];
    if (p == null) {
      final hint = a.mark == null && b.mark == null
          ? '같은 대사에 재생 위치를 맞추세요.'
          : '${a.mark == null ? 'A' : 'B'}도 같은 대사에 맞추세요.';
      children.addAll([
        Expanded(
          child: SizedBox(
            key: _coach[CoachPoint.hint],
            height: 48,
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                hint,
                style: cue(14, color: CueColors.onDark, height: 1.5),
              ),
            ),
          ),
        ),
        sound,
      ]);
    } else {
      final reset = _DarkPill(
        icon: 'restart',
        label: '시작점 초기화',
        onTap: _unlink,
      );
      final t = (_dragT ?? p.sharedTimeOf(positionA: a.pos)).clamp(
        p.minT,
        p.maxT,
      );
      final play = Semantics(
        button: true,
        label: _playing ? '일시정지' : '같이 재생',
        child: Material(
          color: CueColors.lime,
          borderRadius: BorderRadius.circular(CueRadius.md),
          child: InkWell(
            borderRadius: BorderRadius.circular(CueRadius.md),
            onTap: _playLinked,
            child: SizedBox(
              width: portrait ? 76 : 52,
              height: portrait ? 48 : 44,
              child: Center(
                child: CueIcon(
                  _playing ? 'pause' : 'play',
                  size: 17,
                  filled: true,
                  color: CueColors.onLime,
                ),
              ),
            ),
          ),
        ),
      );
      final timeline = [
        SizedBox(
          width: 74,
          child: Text(
            signedLabel(t),
            textAlign: TextAlign.right,
            style: cue(14, color: CueColors.onDarkSoft),
          ),
        ),
        Expanded(
          child: SliderTheme(
            data: SliderThemeData(
              trackHeight: 3,
              activeTrackColor: CueColors.lime,
              inactiveTrackColor: Color(0x44FFFFFF),
              thumbColor: CueColors.lime,
              // The slider is off while both play; keep it looking the same.
              disabledActiveTrackColor: CueColors.lime,
              disabledInactiveTrackColor: Color(0x44FFFFFF),
              disabledThumbColor: CueColors.lime,
              overlayShape: RoundSliderOverlayShape(overlayRadius: 0),
              thumbShape: RoundSliderThumbShape(enabledThumbRadius: 7),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Slider(
                value: t.toDouble(),
                min: p.minT.toDouble(),
                max: p.maxT <= p.minT ? p.minT + 1.0 : p.maxT.toDouble(),
                onChanged: _playing
                    ? null
                    : (x) {
                        setState(() => _dragT = x.round());
                        _scrubTo(p, x.round());
                      },
                onChangeEnd: (_) => setState(() => _dragT = null),
              ),
            ),
          ),
        ),
      ];
      if (portrait) {
        Widget end(Alignment at, Widget child) => Expanded(
          child: Align(
            alignment: at,
            child: FittedBox(fit: BoxFit.scaleDown, child: child),
          ),
        );
        return Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
          child: Column(
            children: [
              SizedBox(height: 44, child: Row(children: timeline)),
              const SizedBox(height: 4),
              Row(
                children: [
                  end(Alignment.centerLeft, reset),
                  const SizedBox(width: 8),
                  play,
                  const SizedBox(width: 8),
                  end(Alignment.centerRight, sound),
                ],
              ),
            ],
          ),
        );
      }
      children.addAll([
        reset,
        const SizedBox(width: 8),
        play,
        const SizedBox(width: 8),
        ...timeline,
        sound,
      ]);
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
      child: Row(children: children),
    );
  }
}

/// Small dark control in the memo line: 34 high to see, 44 to tap.
class _NotePill extends StatelessWidget {
  const _NotePill({
    required this.label,
    required this.onTap,
    this.icon,
    this.time,
    this.semanticLabel,
    this.color,
    this.outlined = false,
    this.wide = false,
  });
  final String label;
  final VoidCallback onTap;
  final String? icon;
  final String? time;
  final String? semanticLabel;

  /// A light fill; the text turns dark on it.
  final Color? color;
  final bool outlined;

  /// Fills the width given, with the label in the middle.
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final fg = color != null
        ? CueColors.onLime
        : outlined
        ? CueColors.lime
        : CueColors.onDarkSoft;
    return Semantics(
      button: true,
      label: semanticLabel,
      excludeSemantics: semanticLabel != null,
      onTap: semanticLabel == null ? null : onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 250),
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color:
                  color ?? (outlined ? Colors.transparent : CueColors.darkChip),
              borderRadius: BorderRadius.circular(CueRadius.md),
              border: outlined && color == null
                  ? Border.all(color: CueColors.lime)
                  : null,
            ),
            child: Row(
              mainAxisSize: wide ? MainAxisSize.max : MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (icon != null) ...[
                  CueIcon(icon!, size: 15, color: fg),
                  const SizedBox(width: 5),
                ],
                if (time != null) ...[
                  Text(
                    time!,
                    style: cue(
                      14,
                      color: color != null || outlined ? fg : CueColors.onDark,
                    ),
                  ),
                  const SizedBox(width: 7),
                ],
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: cue(14, color: fg),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// All memos of one take. Opens at the current one: over the video, or
/// [inline] under it, where it also follows playback.
class _NoteList extends StatefulWidget {
  const _NoteList({
    required this.notes,
    required this.current,
    required this.onTap,
    this.inline = false,
  });
  final bool inline;
  final List<TakeNote> notes;
  final TakeNote? current;
  final ValueChanged<TakeNote> onTap;
  @override
  State<_NoteList> createState() => _NoteListState();
}

class _NoteListState extends State<_NoteList> {
  final _current = GlobalKey();

  @override
  void initState() {
    super.initState();
    _showCurrent();
  }

  @override
  void didUpdateWidget(_NoteList old) {
    super.didUpdateWidget(old);
    if (widget.inline && widget.current?.id != old.current?.id) _showCurrent();
  }

  void _showCurrent() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (_current.currentContext case final c?) {
      Scrollable.ensureVisible(c, alignment: .3);
    }
  });

  @override
  Widget build(BuildContext context) => GestureDetector(
    // Taps between rows must not reach the video.
    onTap: () {},
    child: Material(
      color: const Color(0xFF202320),
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(
          children: [
            for (final n in widget.notes)
              InkWell(
                key: n.id == widget.current?.id ? _current : null,
                onTap: () => widget.onTap(n),
                child: Container(
                  constraints: const BoxConstraints(minHeight: 44),
                  padding: EdgeInsets.symmetric(
                    horizontal: widget.inline ? 10 : 16,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: n.id == widget.current?.id
                        ? const Color(0xFF2F372A)
                        : null,
                    border: const Border(
                      bottom: BorderSide(color: Color(0x12FFFFFF)),
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 44,
                        child: Text(
                          clockLabel(n.positionMs),
                          style: cue(
                            14,
                            height: 1.68,
                            color: n.id == widget.current?.id
                                ? CueColors.lime
                                : CueColors.onDark,
                          ),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          n.body.isEmpty ? '메모 쓰기' : n.body,
                          style: cue(
                            14,
                            height: 1.5,
                            color: n.body.isEmpty
                                ? CueColors.lime
                                : Colors.white,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

/// `.cbtn`: dark rounded control with an icon.
class _DarkPill extends StatelessWidget {
  const _DarkPill({
    required this.icon,
    required this.label,
    required this.onTap,
  });
  final String icon;
  final String label;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Material(
    color: CueColors.darkChip,
    borderRadius: BorderRadius.circular(CueRadius.md),
    child: InkWell(
      borderRadius: BorderRadius.circular(CueRadius.md),
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 44),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            CueIcon(icon, size: 17, color: const Color(0xFFE1E8DC)),
            const SizedBox(width: 6),
            Text(label, style: cue(14, color: const Color(0xFFE1E8DC))),
          ],
        ),
      ),
    ),
  );
}

/// `.sound`: A / B audio source.
class _SoundToggle extends StatelessWidget {
  const _SoundToggle({
    super.key,
    required this.soundA,
    required this.onChanged,
  });
  final bool soundA;
  final ValueChanged<bool> onChanged;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(3),
    decoration: BoxDecoration(
      color: CueColors.darkChip,
      borderRadius: BorderRadius.circular(10),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (v, label) in [(true, 'A'), (false, 'B')])
          Semantics(
            selected: soundA == v,
            button: true,
            label: '소리 $label',
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => onChanged(v),
              child: Container(
                constraints: const BoxConstraints(minHeight: 42),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: soundA == v ? CueColors.lime : Colors.transparent,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CueIcon(
                      'sound',
                      size: 15,
                      color: soundA == v ? CueColors.onLime : CueColors.onDark,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      label,
                      style: cue(
                        14,
                        weight: soundA == v ? FontWeight.w600 : FontWeight.w400,
                        color: soundA == v
                            ? CueColors.onLime
                            : CueColors.onDark,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    ),
  );
}
