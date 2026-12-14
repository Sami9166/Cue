import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/theme.dart';
import '../../data/providers.dart';
import '../../domain/annotation.dart';
import '../../domain/script.dart';
import '../../media/cue_media.dart';
import '../../shoot/compare_clock.dart';
import '../common/widgets.dart';
import '../script/script_screen.dart' show two;
import 'common.dart';

/// A finished recording waiting on the save screen.
class RecordedClip {
  const RecordedClip(this.path, this.durationMs, {this.fromList = false});
  final String path;
  final int durationMs;

  /// Opened from the take list: saving pops back to it instead of opening it.
  final bool fromList;
}

enum _Phase { preparing, denied, failed, ready, countdown, recording, stopping }

/// 촬영 (design 5.5): landscape, front camera, countdown, stop button only.
/// Without a script it is free shooting (no scene, no memos).
class CameraScreen extends ConsumerStatefulWidget {
  const CameraScreen({super.key, this.scriptId, this.sceneIndex = 0, this.fromList = false});
  final String? scriptId;
  final int sceneIndex;
  final bool fromList;
  @override
  ConsumerState<CameraScreen> createState() => _CameraScreenState();
}

class _CameraScreenState extends ConsumerState<CameraScreen> with WidgetsBindingObserver {
  _Phase _phase = _Phase.preparing;
  CameraController? _ctrl;
  List<CameraDescription> _cams = const [];
  int _camIndex = 0;
  int _count = 3;

  /// Seconds before recording starts; the actor picks 0, 3, 5 or 10 (kept on the device).
  int _delay = 3;
  static const _delays = [0, 3, 5, 10];
  static const _delayKey = 'camera.countdown';
  Timer? _timer;
  final _clock = Stopwatch();
  Script? _script;
  int _nextNo = 1;
  List<Memo> _reminders = const [];
  bool _showReminders = false;

  @override
  void initState() {
    super.initState();
    _loadDelay();
    WidgetsBinding.instance.addObserver(this);
    _load();
    _start();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _ctrl?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final id = widget.scriptId;
    if (id == null) {
      final next = await ref.read(takeRepositoryProvider).nextTakeNo(null);
      if (mounted) setState(() => _nextNo = next);
      return;
    }
    final s = await ref.read(scriptRepositoryProvider).getScript(id);
    if (s == null || !mounted) return;
    final scene = s.scenes[widget.sceneIndex.clamp(0, s.scenes.length - 1)];
    final ids = {for (final p in s.paragraphsOf(scene.id)) p.id};
    final memos = await ref.read(annotationRepositoryProvider).memosFor(s.id);
    final next = await ref.read(takeRepositoryProvider).nextTakeNo(scene.id);
    if (!mounted) return;
    setState(() {
      _script = s;
      _nextNo = next;
      _reminders = [
        for (final m in memos)
          if (m.remindBeforeShoot && ids.contains(m.paragraphId)) m,
      ]..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    });
  }

  Future<void> _start() async {
    setState(() => _phase = _Phase.preparing);
    if (Platform.isAndroid) {
      final granted = await [Permission.camera, Permission.microphone].request();
      // Android 9 and below also need storage to write into Movies/Cue.
      await Permission.storage.request();
      if (!mounted) return;
      if (granted.values.any((s) => !s.isGranted)) {
        setState(() => _phase = _Phase.denied);
        return;
      }
    }
    try {
      if (_cams.isEmpty) {
        _cams = await availableCameras();
        final front = _cams.indexWhere((c) => c.lensDirection == CameraLensDirection.front);
        _camIndex = front < 0 ? 0 : front;
      }
      if (_cams.isEmpty) throw CameraException('none', '카메라를 찾을 수 없어요.');
      await _ctrl?.dispose();
      _ctrl = null;
      final c = CameraController(_cams[_camIndex], ResolutionPreset.veryHigh, enableAudio: true, fps: 30);
      try {
        await c.initialize();
        await c.prepareForVideoRecording();
      } catch (_) {
        await c.dispose();
        rethrow;
      }
      if (!mounted) return await c.dispose();
      setState(() {
        _ctrl = c;
        _phase = _Phase.ready;
      });
    } on CameraException catch (error) {
      // On iOS the camera plugin requests both permissions during initialization.
      final denied = error.code.startsWith('CameraAccess') ||
          error.code.startsWith('AudioAccess');
      if (mounted) {
        setState(() => _phase = denied ? _Phase.denied : _Phase.failed);
      }
    } catch (_) {
      if (mounted) setState(() => _phase = _Phase.failed);
    }
  }

  Future<void> _switchCamera() async {
    if (_cams.length < 2 || _phase != _Phase.ready) return;
    _camIndex = (_camIndex + 1) % _cams.length;
    final old = _ctrl;
    setState(() => _ctrl = null);
    await old?.dispose();
    await _start();
  }

  Future<void> _loadDelay() async {
    try {
      final v = (await SharedPreferences.getInstance()).getInt(_delayKey);
      if (v != null && _delays.contains(v) && mounted) setState(() => _delay = v);
    } catch (_) {}
  }

  Future<void> _nextDelay() async {
    final v = _delays[(_delays.indexOf(_delay) + 1) % _delays.length];
    setState(() => _delay = v);
    try {
      await (await SharedPreferences.getInstance()).setInt(_delayKey, v);
    } catch (_) {}
  }

  void _countdown() {
    if (_delay == 0) {
      setState(() => _showReminders = false);
      _record();
      return;
    }
    setState(() {
      _phase = _Phase.countdown;
      _count = _delay;
      _showReminders = false;
    });
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (_count > 1) return setState(() => _count--);
      t.cancel();
      _record();
    });
  }

  void _cancelCountdown() {
    _timer?.cancel();
    setState(() => _phase = _Phase.ready);
  }

  Future<void> _record() async {
    setState(() => _phase = _Phase.stopping); // nothing to press while the recorder starts
    try {
      await _ctrl!.startVideoRecording();
    } catch (_) {
      final c = _ctrl;
      _ctrl = null;
      await c?.dispose();
      if (mounted) setState(() => _phase = _Phase.failed);
      return;
    }
    if (!mounted) return;
    _clock
      ..reset()
      ..start();
    setState(() => _phase = _Phase.recording);
    _timer = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (mounted) setState(() {});
    });
  }

  /// Ends the recording and moves to the save screen when there is a usable file.
  Future<void> _stop() async {
    if (_phase != _Phase.recording) return;
    setState(() => _phase = _Phase.stopping);
    _timer?.cancel();
    _clock.stop();
    XFile? file;
    try {
      file = await _ctrl!.stopVideoRecording();
    } catch (_) {}
    if (!mounted) return;
    final f = file == null ? null : File(file.path);
    if (f == null || !f.existsSync() || f.lengthSync() == 0) {
      toast(context, '저장할 영상이 없어요.');
      return setState(() => _phase = _Phase.ready);
    }
    var ms = _clock.elapsedMilliseconds;
    try {
      ms = await ref.read(cueMediaProvider).durationMs(f.path);
    } catch (_) {}
    if (!mounted) return;
    final clip = RecordedClip(f.path, ms, fromList: widget.fromList);
    context.pushReplacement(widget.scriptId == null ? '/shoot/save' : '/script/${widget.scriptId}/shoot/${widget.sceneIndex}/save', extra: clip);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Leaving the app (call, home) ends the recording; the file goes to the save screen.
    if (state == AppLifecycleState.inactive || state == AppLifecycleState.paused) {
      if (_phase == _Phase.recording) {
        _stop();
      } else if (_phase == _Phase.countdown) {
        _cancelCountdown();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _script;
    final scene = s == null ? null : s.scenes[widget.sceneIndex.clamp(0, s.scenes.length - 1)];
    final recording = _phase == _Phase.recording;
    final front = _cams.isNotEmpty && _cams[_camIndex].lensDirection == CameraLensDirection.front;
    return Landscape(
      child: PopScope(
        canPop: !recording && _phase != _Phase.stopping,
        child: Scaffold(
          backgroundColor: CueColors.preview,
          body: Stack(
            children: [
              Row(
                children: [
                  // .vf
                  Expanded(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        const ColoredBox(color: CueColors.preview),
                        if (_ctrl != null && _ctrl!.value.isInitialized) Center(child: CameraPreview(_ctrl!)),
                        const _ThirdsGrid(),
                        const Positioned(
                          left: 0,
                          right: 0,
                          top: 0,
                          height: 110,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xCC171917), Color(0x00171917)]),
                            ),
                          ),
                        ),
                        if (_phase == _Phase.denied) _message('카메라와 마이크 권한이 필요해요.', settings: true),
                        if (_phase == _Phase.failed) _message('카메라를 열지 못했어요.', retry: true),
                        // .cam-meta
                        Positioned(
                          left: 24,
                          top: 22,
                          right: 160,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                s?.title ?? (widget.scriptId == null ? '자유 촬영' : ''),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: cue(16, weight: FontWeight.w500, color: Colors.white).copyWith(shadows: _shadow),
                              ),
                              const SizedBox(height: 5),
                              if (scene != null)
                                Text(
                                  '씬 ${two(widget.sceneIndex + 1)} ${scene.name}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: cue(14, color: const Color(0xFFC6CEC0)).copyWith(shadows: _shadow),
                                ),
                            ],
                          ),
                        ),
                        // .cam-time
                        Positioned(
                          top: 24,
                          left: 0,
                          right: 0,
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              if (recording) ...[
                                Container(
                                  width: 7,
                                  height: 7,
                                  decoration: const BoxDecoration(color: CueColors.rec, shape: BoxShape.circle),
                                ),
                                const SizedBox(width: 7),
                              ],
                              Text(
                                recording ? clockLabel(_clock.elapsedMilliseconds) : '준비',
                                style: cue(16, weight: FontWeight.w500, color: Colors.white),
                              ),
                            ],
                          ),
                        ),
                        if (_phase == _Phase.ready && !_showReminders && widget.scriptId != null)
                          Positioned(
                            left: 24,
                            bottom: 50,
                            child: Tooltip(
                              message: '이전 메모 보기',
                              child: InkWell(
                                borderRadius: BorderRadius.circular(10),
                                onTap: () => setState(() => _showReminders = true),
                                child: Container(
                                  width: 44,
                                  height: 44,
                                  decoration: BoxDecoration(
                                    border: Border.all(color: const Color(0xFF697161)),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: const Center(child: CueIcon('note', color: Color(0xFFD7E4CA))),
                                ),
                              ),
                            ),
                          ),
                        if (_showReminders && _phase == _Phase.ready) _reminderCard(),
                      ],
                    ),
                  ),
                  _rail(front),
                ],
              ),
              if (_phase == _Phase.countdown) _countdownOverlay(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _message(String text, {bool settings = false, bool retry = false}) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            text,
            textAlign: TextAlign.center,
            style: cue(16, color: Colors.white, height: 1.6),
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _DarkButton('돌아가기', onTap: () => context.pop()),
              const SizedBox(width: 8),
              if (settings) _DarkButton('설정 열기', primary: true, onTap: openAppSettings),
              if (retry) _DarkButton('다시 시도', primary: true, onTap: _start),
            ],
          ),
        ],
      ),
    ),
  );

  // .reminder
  Widget _reminderCard() => Positioned(
    left: 24,
    bottom: 50,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 360, maxHeight: 220),
      child: Stack(
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(16, 14, 44, 12),
            decoration: BoxDecoration(color: CueColors.blue, borderRadius: BorderRadius.circular(CueRadius.md)),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '촬영 전에 다시 볼 메모 ${_reminders.length}',
                    style: cue(13, weight: FontWeight.w600, color: const Color(0xFF3E4E57)),
                  ),
                  const SizedBox(height: 6),
                  if (_reminders.isEmpty) Text('이 씬에 표시한 메모가 없어요.', style: cue(15, height: 1.65)),
                  for (final m in _reminders) ...[
                    Text('“${m.quote}”', style: cue(13, color: CueColors.cardSource)),
                    const SizedBox(height: 4),
                    if (m.body.isNotEmpty) Text(m.body, style: cue(15, height: 1.65)),
                    const SizedBox(height: 8),
                  ],
                  InkWell(
                    onTap: () => setState(() => _showReminders = false),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 28),
                      child: Text('이번에는 건너뛰기', style: cue(13, decoration: TextDecoration.underline)),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Positioned(
            right: 2,
            top: 1,
            child: CueIconButton('close', tooltip: '메모 닫기', size: 16, extent: 40, onPressed: () => setState(() => _showReminders = false)),
          ),
        ],
      ),
    ),
  );

  // .countdown
  Widget _countdownOverlay() => Positioned.fill(
    child: ColoredBox(
      color: const Color(0xED171917),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text('폰을 세워 두고 자리로 가세요', style: cue(14, color: const Color(0xFFBDC8B3))),
          const SizedBox(height: 6),
          Text(
            '$_count',
            style: cue(100, weight: FontWeight.w500, color: CueColors.lime, height: 1.2),
          ),
          const SizedBox(height: 22),
          _DarkButton('취소', onTap: _cancelCountdown),
        ],
      ),
    ),
  );

  // .rail
  Widget _rail(bool front) {
    final recording = _phase == _Phase.recording;
    final busy = recording || _phase == _Phase.stopping;
    return Container(
      width: 100,
      decoration: const BoxDecoration(
        color: CueColors.rail,
        border: Border(left: BorderSide(color: Color(0x0BFFFFFF))),
      ),
      padding: const EdgeInsets.fromLTRB(0, 12, 0, 18),
      child: Column(
        children: [
          CueIconButton('close', tooltip: '촬영 닫기', color: Colors.white, onPressed: busy ? null : () => context.pop()),
          const Spacer(),
          Semantics(
            button: true,
            label: recording ? '촬영 종료' : '촬영 시작',
            child: GestureDetector(
              onTap: switch (_phase) {
                _Phase.ready => _countdown,
                _Phase.recording => _stop,
                _ => null,
              },
              child: Container(
                width: 68,
                height: 68,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 2),
                ),
                child: Center(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOut,
                    width: recording ? 25 : 52,
                    height: recording ? 25 : 52,
                    decoration: BoxDecoration(color: CueColors.rec, borderRadius: BorderRadius.circular(recording ? 6 : 26)),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text(recording ? '종료' : '촬영', style: cue(14, color: const Color(0xFFE1E8DC))),
          const Spacer(),
          _RailButton(front ? '전면' : '후면', tooltip: '카메라 바꾸기', onTap: _phase == _Phase.ready && _cams.length > 1 ? _switchCamera : null),
          if (recording)
            SizedBox(
              height: 44,
              child: Center(
                child: Text('TAKE ${two(_nextNo)}', style: cue(13, color: CueColors.onDark)),
              ),
            )
          else
            _RailButton(_delay == 0 ? '바로 시작' : '$_delay초 후 시작', tooltip: '시작 전 기다릴 시간', onTap: _phase == _Phase.ready ? _nextDelay : null),
        ],
      ),
    );
  }
}

const _shadow = [Shadow(color: Color(0x99000000), blurRadius: 6)];

/// Faint rule-of-thirds lines on the viewfinder.
class _ThirdsGrid extends StatelessWidget {
  const _ThirdsGrid();
  @override
  Widget build(BuildContext context) => IgnorePointer(child: CustomPaint(painter: _ThirdsPainter()));
}

class _ThirdsPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = const Color(0x15A5B39A)
      ..strokeWidth = 1;
    for (final f in [1 / 3, 2 / 3]) {
      canvas.drawLine(Offset(size.width * f, 0), Offset(size.width * f, size.height), p);
      canvas.drawLine(Offset(0, size.height * f), Offset(size.width, size.height * f), p);
    }
  }

  @override
  bool shouldRepaint(_ThirdsPainter old) => false;
}

/// Text button on the dark rail, 44px tall.
class _RailButton extends StatelessWidget {
  const _RailButton(this.label, {required this.tooltip, required this.onTap});
  final String label;
  final String tooltip;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(CueRadius.sm),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44, minWidth: 84),
        child: Center(
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: cue(13, color: CueColors.onDark),
          ),
        ),
      ),
    ),
  );
}

/// Outlined button on dark camera surfaces (`.countdown button`).
class _DarkButton extends StatelessWidget {
  const _DarkButton(this.label, {required this.onTap, this.primary = false});
  final String label;
  final VoidCallback onTap;
  final bool primary;
  @override
  Widget build(BuildContext context) => Material(
    color: primary ? CueColors.lime : Colors.transparent,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(CueRadius.sm),
      side: BorderSide(color: primary ? CueColors.lime : const Color(0xFF697161)),
    ),
    child: InkWell(
      borderRadius: BorderRadius.circular(CueRadius.sm),
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minWidth: 90, minHeight: 44),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: Text(
            label,
            style: cue(14, weight: primary ? FontWeight.w600 : FontWeight.w400, color: primary ? CueColors.ink : Colors.white),
          ),
        ),
      ),
    ),
  );
}
