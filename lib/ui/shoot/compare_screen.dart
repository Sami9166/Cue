import 'dart:async';

// Keep this consistent with the app shell and the shared TimeLine widget.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:video_player/video_player.dart';

import '../../media/cue_media.dart';

import '../../app/theme.dart';
import '../../data/providers.dart';
import '../../domain/take.dart';
import '../../shoot/compare_clock.dart';
import '../common/coach_marks.dart';
import '../common/widgets.dart';
import '../script/script_screen.dart' show two;
import 'common.dart';

class _Side {
  _Side(this.take, this.notes, this.video);
  final Take take;
  final List<TakeNote> notes;
  final VideoPlayerController video;
  int? mark;
  int get pos => video.value.position.inMilliseconds;
  int get duration => video.value.duration.inMilliseconds;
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

  /// No B resync before this time (ms since epoch): every seek makes B load,
  /// and seeking again before it settles only makes it fall further behind.
  int _resyncAfter = 0;

  /// Slider drag: the shared time shown while dragging, and the latest one
  /// still to seek to. Seeks run one at a time.
  int? _dragT;
  int? _scrubTarget;
  bool _scrubbing = false;

  AlignedPair? get _pair => _a?.mark != null && _b?.mark != null
      ? AlignedPair(
          alignA: _a!.mark!,
          alignB: _b!.mark!,
          durationA: _a!.duration,
          durationB: _b!.duration,
        )
      : null;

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
    if (p == null || _busy)
      return; // a double tap must not start two sync timers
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
      // Speeds drift a little; pull B back onto A, then let it settle.
      final now = DateTime.now().millisecondsSinceEpoch;
      if (now >= _resyncAfter &&
          p.needsResync(positionA: pa, positionB: pb, toleranceMs: 200)) {
        _resyncAfter = now + 1500;
        _lastPb = -1;
        _stalledB = 0;
        await b.video.seekTo(
          Duration(
            milliseconds: p.positionsAt(p.sharedTimeOf(positionA: pa)).$2,
          ),
        );
      }
    } catch (error, stack) {
      debugPrint('CueCompare: synchronizing playback failed: $error\n$stack');
      await _stopLinked();
      _showSinglePlaybackFallback();
    } finally {
      _seeking = false;
    }
  }

  /// Never throws: it runs from catch blocks and timer callbacks.
  Future<void> _stopLinked() async {
    _gen++;
    _sync?.cancel();
    await _pauseBoth();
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

  @override
  Widget build(BuildContext context) {
    final a = _a, b = _b, p = _pair;
    final screen = Landscape(
      child: Scaffold(
        backgroundColor: CueColors.dark,
        appBar: CueBar(
          title: '테이크 비교',
          dark: true,
          height: 52,
        ),
        body: SafeArea(
          top: false,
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
                        '영상을 불러오는 중이에요',
                        style: cue(14, color: CueColors.onDark),
                      ),
                    ],
                  ),
                )
              : Column(
                  children: [
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(child: _panel('A', a, p != null)),
                            const SizedBox(width: 10),
                            Expanded(child: _panel('B', b, p != null)),
                          ],
                        ),
                      ),
                    ),
                    _foot(a, b, p),
                  ],
                ),
        ),
      ),
    );
    final ready = a != null && b != null && _error == null &&
        !_playing && !_busy && a.mark == null && b.mark == null &&
        !a.video.value.isPlaying && !b.video.value.isPlaying &&
        MediaQuery.orientationOf(context) == Orientation.landscape;
    return CoachMarks(targets: _coach, guide: ready ? CoachGuide.compare : null, child: screen);
  }

  // .cpanel
  Widget _panel(String k, _Side s, bool linked) {
    final v = s.video;
    final soundHere = (k == 'A') == _soundA;
    final playing = v.value.isPlaying;
    final borderColor = linked
        ? (playing ? CueColors.lime : Colors.transparent)
        : playing
        ? CueColors.lime
        : s.mark != null
        ? const Color(0x997FB23B)
        : Colors.transparent;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: GestureDetector(
            onTap: linked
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
                      left: 10,
                      top: 9,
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
                            Text(
                              '$k 테이크 ${two(s.take.takeNo)}${s.take.isBest ? ' ★' : ''}',
                              style: cue(12.5, color: Colors.white),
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
                    if (linked)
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
                            '맞춤점 ${clockLabel(s.mark ?? 0)}, 지금 ${clockLabel(s.pos)}',
                            style: cue(13, color: const Color(0xFFD7E4CA)),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (s.take.description.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Text(
              s.take.description,
              style: cue(13, color: CueColors.onDarkSoft, height: 1.4),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        if (!linked) ...[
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
                Expanded(
                  child: s.notes.isEmpty
                      ? Text(
                          '메모 없음',
                          style: cue(12, color: const Color(0xFF7D8676)),
                        )
                      : ListView(
                          scrollDirection: Axis.horizontal,
                          children: [
                            for (final n in s.notes)
                              Padding(
                                padding: const EdgeInsets.only(right: 5),
                                child: Material(
                                  color: CueColors.darkChip,
                                  borderRadius: BorderRadius.circular(14),
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(14),
                                    onTap: () => _safely(
                                      'seek',
                                      () => v.seekTo(
                                        Duration(milliseconds: n.positionMs),
                                      ),
                                    ),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 9,
                                        vertical: 6,
                                      ),
                                      child: Center(
                                        child: Text(
                                          '${clockLabel(n.positionMs)} ${n.body.isEmpty ? '표시' : n.body}',
                                          style: cue(
                                            12,
                                            color: CueColors.onDarkSoft,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                ),
                const SizedBox(width: 6),
                // .setsync: 48 high to tap, 38 to see.
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _mark(s),
                  child: Center(
                    child: SizedBox(
                      key: _coach[k == 'A' ? CoachPoint.matchA : CoachPoint.matchB],
                      height: 38,
                      child: Material(
                        color: s.mark == null
                            ? Colors.transparent
                            : CueColors.lime,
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
                              s.mark == null
                                  ? '여기 맞추기'
                                  : '✓ ${clockLabel(s.mark!)} 맞춤',
                              style: cue(
                                13,
                                weight: s.mark == null
                                    ? FontWeight.w400
                                    : FontWeight.w600,
                                color: s.mark == null
                                    ? CueColors.lime
                                    : CueColors.onLime,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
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
    final children = <Widget>[];
    if (p == null) {
      final hint = a.mark == null && b.mark == null
          ? '두 영상에서 같은 대사의 시작점을 찾아주세요.'
          : '${a.mark == null ? 'A' : 'B'}도 같은 대사에서 ‘여기 맞추기’를 누르세요.';
      children.addAll([
        Expanded(
          child: SizedBox(
            key: _coach[CoachPoint.hint],
            height: 48,
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(hint, style: cue(13, color: CueColors.onDark, height: 1.5)),
            ),
          ),
        ),
        sound,
      ]);
    } else {
      final t = (_dragT ?? p.sharedTimeOf(positionA: a.pos)).clamp(
        p.minT,
        p.maxT,
      );
      children.addAll([
        _DarkPill(icon: 'restart', label: '다시 맞추기', onTap: _unlink),
        const SizedBox(width: 8),
        Semantics(
          button: true,
          label: _playing ? '같이 멈춤' : '같이 재생',
          child: Material(
            color: CueColors.lime,
            borderRadius: BorderRadius.circular(CueRadius.md),
            child: InkWell(
              borderRadius: BorderRadius.circular(CueRadius.md),
              onTap: _playLinked,
              child: SizedBox(
                width: 52,
                height: 44,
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
        ),
        const SizedBox(width: 8),
        SizedBox(
          width: 64,
          child: Text(
            signedLabel(t),
            textAlign: TextAlign.right,
            style: cue(12.5, color: CueColors.onDarkSoft),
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
        sound,
      ]);
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
      child: Row(children: children),
    );
  }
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
  const _SoundToggle({super.key, required this.soundA, required this.onChanged});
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
                        13,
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
