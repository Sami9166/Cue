import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';

import '../../app/theme.dart';
import '../../data/providers.dart';
import '../../domain/take.dart';
import '../../shoot/compare_clock.dart';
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

class _CompareScreenState extends ConsumerState<CompareScreen> {
  _Side? _a, _b;
  String? _error;
  bool _soundA = true;
  bool _playing = false;
  bool _busy = false;
  bool _seeking = false;
  int _lastPa = -1;
  int _stalledTicks = 0;
  Timer? _sync;
  final _controllers = <VideoPlayerController>[];

  AlignedPair? get _pair => _a?.mark != null && _b?.mark != null ? AlignedPair(alignA: _a!.mark!, alignB: _b!.mark!, durationA: _a!.duration, durationB: _b!.duration) : null;

  @override
  void initState() {
    super.initState();
    _open();
  }

  @override
  void dispose() {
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
    final v = VideoPlayerController.contentUri(Uri.parse(t.mediaUri));
    _controllers.add(v);
    final side = _Side(t, await repo.notesFor(id), v);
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
      _applySound();
    } catch (_) {
      // Never look like it worked (design 5.6).
      if (mounted) setState(() => _error = '두 영상을 동시에 열 수 없어요. 영상이 갤러리에 있는지 확인하거나, 하나씩 봐 주세요.');
    }
  }

  void _applySound() {
    _a?.video.setVolume(_soundA ? 1 : 0);
    _b?.video.setVolume(_soundA ? 0 : 1);
  }

  Future<void> _seekLinked(int t) async {
    final (pa, pb) = _pair!.positionsAt(t);
    await Future.wait([_a!.video.seekTo(Duration(milliseconds: pa)), _b!.video.seekTo(Duration(milliseconds: pb))]);
  }

  Future<void> _playLinked() async {
    if (_busy) return; // a double tap must not start two sync timers
    _busy = true;
    try {
      final p = _pair!;
      _sync?.cancel();
      if (_playing) {
        await Future.wait([_a!.video.pause(), _b!.video.pause()]);
        if (mounted) setState(() => _playing = false);
        return;
      }
      var t = p.sharedTimeOf(positionA: (await _a!.video.position)?.inMilliseconds ?? _a!.pos);
      if (t >= p.maxT) t = p.minT;
      await _seekLinked(t);
      await Future.wait([_a!.video.play(), _b!.video.play()]);
      if (!mounted) return;
      setState(() => _playing = true);
      _lastPa = -1;
      _stalledTicks = 0;
      _sync = Timer.periodic(const Duration(milliseconds: 300), (_) => _tick(p));
    } finally {
      _busy = false;
    }
  }

  Future<void> _tick(AlignedPair p) async {
    if (_seeking || !mounted) return;
    final a = _a!, b = _b!;
    final pa = (await a.video.position)?.inMilliseconds ?? a.pos;
    final pb = (await b.video.position)?.inMilliseconds ?? b.pos;
    if (!mounted || !_playing) return;
    if (p.sharedTimeOf(positionA: pa) >= p.maxT) return _stopLinked();
    // Some devices cannot decode two videos at once; they just stop moving.
    // Say so instead of looking like a pause (design 5.6).
    _stalledTicks = (pa - _lastPa).abs() < 30 ? _stalledTicks + 1 : 0;
    _lastPa = pa;
    if (_stalledTicks >= 7) {
      await _stopLinked();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('이 기기에서는 두 영상을 같이 재생하지 못해요. 하나씩 봐 주세요.')));
      }
      return;
    }
    // Speeds drift a little; pull B back onto A.
    if (p.needsResync(positionA: pa, positionB: pb, toleranceMs: 150)) {
      _seeking = true;
      await b.video.seekTo(Duration(milliseconds: p.positionsAt(p.sharedTimeOf(positionA: pa)).$2));
      _seeking = false;
    }
  }

  Future<void> _stopLinked() async {
    _sync?.cancel();
    await Future.wait([_a!.video.pause(), _b!.video.pause()]);
    if (mounted) setState(() => _playing = false);
  }

  void _unlink() {
    _sync?.cancel();
    _a!.video.pause();
    _b!.video.pause();
    setState(() {
      _playing = false;
      _a!.mark = null;
      _b!.mark = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final a = _a, b = _b, p = _pair;
    return Landscape(
      child: Scaffold(
        backgroundColor: CueColors.dark,
        appBar: CueBar(title: '테이크 비교', sub: p == null ? '맞출 지점 찾기' : null, dark: true, height: 52),
        body: SafeArea(
          top: false,
          child: _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      _error!,
                      textAlign: TextAlign.center,
                      style: cue(14, color: Colors.white, height: 1.6),
                    ),
                  ),
                )
              : a == null || b == null
              ? const SizedBox.shrink()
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
            onTap: linked ? _playLinked : () => playing ? v.pause() : v.play(),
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
                      child: AspectRatio(aspectRatio: v.value.aspectRatio, child: VideoPlayer(v)),
                    ),
                    Center(
                      child: AnimatedOpacity(
                        opacity: playing ? 0 : 1,
                        duration: const Duration(milliseconds: 160),
                        child: Semantics(label: '$k ${playing ? '멈춤' : '재생'}', button: true, child: const PlayDisc(playing: false)),
                      ),
                    ),
                    // .ctag
                    Positioned(
                      left: 10,
                      top: 9,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(color: const Color(0x66000000), borderRadius: BorderRadius.circular(6)),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text('$k 테이크 ${two(s.take.takeNo)}${s.take.isBest ? ' ★' : ''}', style: cue(12.5, color: Colors.white)),
                            if (soundHere) ...[const SizedBox(width: 5), const CueIcon('sound', size: 13, color: Colors.white)],
                          ],
                        ),
                      ),
                    ),
                    if (linked)
                      Positioned(
                        left: 12,
                        bottom: 10,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(color: const Color(0x66000000), borderRadius: BorderRadius.circular(6)),
                          child: Text('맞춤점 ${clockLabel(s.mark ?? 0)}, 지금 ${clockLabel(s.pos)}', style: cue(13, color: const Color(0xFFD7E4CA))),
                        ),
                      ),
                  ],
                ),
              ),
            ),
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
              onSeek: (ms) => v.seekTo(Duration(milliseconds: ms)),
            ),
          ),
          // .sync-row
          SizedBox(
            height: 38,
            child: Row(
              children: [
                Expanded(
                  child: s.notes.isEmpty
                      ? Text('시점 메모 없음', style: cue(12, color: const Color(0xFF7D8676)))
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
                                    onTap: () => v.seekTo(Duration(milliseconds: n.positionMs)),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                                      child: Center(
                                        child: Text('${clockLabel(n.positionMs)} ${n.body.isEmpty ? '표시' : n.body}', style: cue(12, color: CueColors.onDarkSoft)),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                ),
                const SizedBox(width: 6),
                // .setsync
                Material(
                  color: s.mark == null ? Colors.transparent : CueColors.lime,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                    side: const BorderSide(color: CueColors.lime),
                  ),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () async {
                      await v.pause();
                      final ms = (await v.position)?.inMilliseconds ?? s.pos;
                      if (mounted) setState(() => s.mark = ms);
                    },
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 34),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      alignment: Alignment.center,
                      child: Text(
                        s.mark == null ? '여기 맞추기' : '✓ ${clockLabel(s.mark!)} 맞춤',
                        style: cue(13, weight: s.mark == null ? FontWeight.w400 : FontWeight.w600, color: s.mark == null ? CueColors.lime : CueColors.ink),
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
      soundA: _soundA,
      onChanged: (v) {
        setState(() => _soundA = v);
        _applySound();
      },
    );
    final children = <Widget>[];
    if (p == null) {
      final hint = a.mark == null && b.mark == null ? '두 영상을 같은 대사 앞에 맞춰 주세요.' : '${a.mark == null ? 'A' : 'B'}에서도 같은 지점을 찾아 맞춰 주세요.';
      children.addAll([
        Expanded(
          child: Text(hint, style: cue(13, color: CueColors.onDark, height: 1.5)),
        ),
        sound,
      ]);
    } else {
      final t = p.sharedTimeOf(positionA: a.pos).clamp(p.minT, p.maxT);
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
                child: Center(child: CueIcon(_playing ? 'pause' : 'play', size: 17, filled: true, color: CueColors.ink)),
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
            data: const SliderThemeData(
              trackHeight: 3,
              activeTrackColor: CueColors.lime,
              inactiveTrackColor: Color(0x44FFFFFF),
              thumbColor: CueColors.lime,
              overlayShape: RoundSliderOverlayShape(overlayRadius: 0),
              thumbShape: RoundSliderThumbShape(enabledThumbRadius: 7),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Slider(value: t.toDouble(), min: p.minT.toDouble(), max: p.maxT <= p.minT ? p.minT + 1.0 : p.maxT.toDouble(), onChanged: _playing ? null : (x) => _seekLinked(x.round())),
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
  const _DarkPill({required this.icon, required this.label, required this.onTap});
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
  const _SoundToggle({required this.soundA, required this.onChanged});
  final bool soundA;
  final ValueChanged<bool> onChanged;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(3),
    decoration: BoxDecoration(color: CueColors.darkChip, borderRadius: BorderRadius.circular(10)),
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
                constraints: const BoxConstraints(minHeight: 38),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(color: soundA == v ? CueColors.lime : Colors.transparent, borderRadius: BorderRadius.circular(8)),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CueIcon('sound', size: 15, color: soundA == v ? CueColors.ink : CueColors.onDark),
                    const SizedBox(width: 5),
                    Text(
                      label,
                      style: cue(13, weight: soundA == v ? FontWeight.w600 : FontWeight.w400, color: soundA == v ? CueColors.ink : CueColors.onDark),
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
