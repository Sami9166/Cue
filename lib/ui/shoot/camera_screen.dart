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
import '../reading/rehearsal.dart';
import '../reading/voice_download_dialog.dart';
import '../reading/voice_pack.dart';
import '../script/script_screen.dart' show two;
import 'common.dart';

/// A finished recording waiting on the save screen.
class RecordedClip {
  const RecordedClip(this.path, this.durationMs, {this.fromList = false, this.range});
  final String path;
  final int durationMs;

  /// Opened from the take list: saving pops back to it instead of opening it.
  final bool fromList;
  final (int, int)? range;
}

enum _Phase { preparing, denied, failed, ready, countdown, starting, recording, stopping }

/// 촬영 (design 5.5): landscape, front camera, countdown, stop button only.
/// Without a script it is free shooting (no scene, no memos).
class CameraScreen extends ConsumerStatefulWidget {
  const CameraScreen({
    super.key,
    this.scriptId,
    this.sceneIndex = 0,
    this.fromList = false,
    this.range,
  });
  final String? scriptId;
  final int sceneIndex;
  final bool fromList;
  final (int, int)? range;
  @override
  ConsumerState<CameraScreen> createState() => _CameraScreenState();
}

class _CameraScreenState extends ConsumerState<CameraScreen>
    with WidgetsBindingObserver {
  _Phase _phase = _Phase.preparing;
  CameraController? _ctrl;
  List<CameraDescription> _cams = const [];
  int _camIndex = 0;
  int _count = 3;

  /// Seconds before recording starts; the actor picks 0, 3, 5 or 10 (kept on the device).
  int _delay = 3;
  static const _delays = [0, 3, 5, 10];
  static const _delayKey = 'camera.countdown';
  static const _voiceKey = 'voice.shoot';
  Timer? _timer;
  final _clock = Stopwatch();
  Script? _script;
  int _nextNo = 1;
  List<Memo> _reminders = const [];
  bool _scriptFailed = false;
  bool _showReminders = false;
  final _voice = Rehearsal();
  List<Turn> _turns = const [];
  (int, int)? _range;
  VoicePack? _pack;
  VoiceOptions? _voiceOptions;
  bool _voiceEnabled = false;
  bool _preferencesReady = false;
  bool _checkingVoice = false;
  bool _voiceCapture = false;
  bool _reportedVoiceFailure = false;
  bool _foreground = true;
  int _activityEpoch = 0;

  bool get _canUseVoice =>
      _turns.any((t) => t.mine) && _turns.any((t) => !t.mine);
  bool _voiceRequestIsCurrent(int epoch) =>
      mounted &&
      _foreground &&
      epoch == _activityEpoch &&
      _phase == _Phase.ready &&
      ModalRoute.of(context)?.isCurrent == true;

  void _voiceChanged() {
    if (!mounted || _phase != _Phase.recording || _reportedVoiceFailure) return;
    final failure = _voice.failure;
    if (failure != null) {
      _reportedVoiceFailure = true;
      toast(context, failure);
    }
  }

  @override
  void initState() {
    super.initState();
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _foreground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    _voice.addListener(_voiceChanged);
    _loadDelay();
    WidgetsBinding.instance.addObserver(this);
    _load();
    _start();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _voice.dispose();
    unawaited(_releaseVoiceCapture());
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
    if (_scriptFailed) setState(() => _scriptFailed = false);
    final Script? s;
    try {
      s = await ref.read(scriptRepositoryProvider).getScript(id);
    } catch (_) {
      if (mounted) setState(() => _scriptFailed = true);
      return;
    }
    if (!mounted) return;
    if (s == null || s.scenes.isEmpty) return setState(() => _scriptFailed = true);
    final scene = s.scenes[widget.sceneIndex.clamp(0, s.scenes.length - 1)];
    final paragraphs = s.paragraphsOf(scene.id);
    final range = widget.range;
    final validRange =
        range != null &&
            range.$1 >= 0 &&
            range.$1 <= range.$2 &&
            range.$2 < paragraphs.length
        ? range
        : null;
    final order = <String, int>{
      for (var i = 0; i < paragraphs.length; i++)
        if (validRange == null || (i >= validRange.$1 && i <= validRange.$2))
          paragraphs[i].id: i,
    };
    final memos = await ref.read(annotationRepositoryProvider).memosFor(s.id);
    final next = await ref.read(takeRepositoryProvider).nextTakeNo(scene.id);
    if (!mounted) return;
    setState(() {
      _script = s;
      _range = validRange;
      _turns = rehearsalTurns(paragraphs, validRange);
      _nextNo = next;
      _reminders = [
        for (final m in memos)
          if (m.remindBeforeShoot && order.containsKey(m.paragraphId)) m,
      ]..sort((a, b) {
        final paragraph = order[a.paragraphId]!.compareTo(order[b.paragraphId]!);
        return paragraph != 0 ? paragraph : a.start.compareTo(b.start);
      });
    });
  }

  Future<void> _start() async {
    setState(() => _phase = _Phase.preparing);
    if (Platform.isAndroid) {
      final granted = await [
        Permission.camera,
        Permission.microphone,
      ].request();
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
        final front = _cams.indexWhere(
          (c) => c.lensDirection == CameraLensDirection.front,
        );
        _camIndex = front < 0 ? 0 : front;
      }
      if (_cams.isEmpty) throw CameraException('none', '카메라를 찾을 수 없어요.');
      await _ctrl?.dispose();
      _ctrl = null;
      final c = CameraController(
        _cams[_camIndex],
        ResolutionPreset.veryHigh,
        enableAudio: true,
        fps: 30,
      );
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
      final denied =
          error.code.startsWith('CameraAccess') ||
          error.code.startsWith('AudioAccess');
      if (mounted) {
        setState(() => _phase = denied ? _Phase.denied : _Phase.failed);
      }
    } catch (_) {
      if (mounted) setState(() => _phase = _Phase.failed);
    }
  }

  Future<void> _switchCamera() async {
    if (_cams.length < 2 ||
        _phase != _Phase.ready ||
        _checkingVoice ||
        !_foreground)
      return;
    _camIndex = (_camIndex + 1) % _cams.length;
    final old = _ctrl;
    setState(() {
      _phase = _Phase.preparing;
      _ctrl = null;
    });
    try {
      await old?.dispose();
      if (mounted) await _start();
    } catch (_) {
      if (mounted) setState(() => _phase = _Phase.failed);
    }
  }

  Future<void> _loadDelay() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final v = prefs.getInt(_delayKey);
      if (mounted) {
        setState(() {
          if (v != null && _delays.contains(v)) _delay = v;
          _voiceEnabled = prefs.getBool(_voiceKey) ?? false;
        });
      }
    } catch (_) {
      // Keep the defaults if preferences are unavailable.
    } finally {
      if (mounted) setState(() => _preferencesReady = true);
    }
  }

  Future<VoicePack?> _prepareVoice(int epoch) async {
    if (!_voiceRequestIsCurrent(epoch)) return null;
    if (_pack != null) return _pack;
    try {
      final pack = await VoicePack.load();
      if (!mounted) return null;
      if (!_voiceRequestIsCurrent(epoch)) return null;
      if (pack == null) {
        toast(context, '이 기기에서는 상대역 음성을 사용할 수 없어요.');
        return null;
      }
      if (!await downloadVoiceIfNeeded(
            context,
            pack,
            canShow: () => _voiceRequestIsCurrent(epoch),
          ) ||
          !_voiceRequestIsCurrent(epoch)) {
        return null;
      }
      return _pack = pack;
    } catch (_) {
      if (!mounted) return null;
      if (_voiceRequestIsCurrent(epoch)) {
        toast(context, '상대역 음성을 불러오지 못했어요. 다시 시도해 주세요.');
      }
      return null;
    }
  }

  Future<void> _toggleVoice({bool settings = false}) async {
    if (!_preferencesReady ||
        _checkingVoice ||
        !_voiceRequestIsCurrent(_activityEpoch))
      return;
    if (widget.scriptId != null && _script == null) {
      toast(context, '대본을 불러오는 중이에요.');
      return;
    }
    final enabled = _voiceEnabled && _canUseVoice;
    if ((settings || !enabled) && _turns.isEmpty) {
      toast(context, '이 씬에는 읽을 대사가 없어요.');
      return;
    }
    if ((settings || !enabled) && !_turns.any((t) => t.mine)) {
      toast(context, '리딩에서 내 대사를 먼저 골라 주세요.');
      return;
    }
    if ((settings || !enabled) && !_turns.any((t) => !t.mine)) {
      toast(context, '리딩에서 상대역 대사를 한 줄 이상 남겨 주세요.');
      return;
    }
    final epoch = _activityEpoch;
    setState(() => _checkingVoice = true);
    try {
      if (enabled && !settings) {
        setState(() => _voiceEnabled = false);
        try {
          final prefs = await SharedPreferences.getInstance();
          if (!await prefs.setBool(_voiceKey, false))
            throw StateError('Voice preference was not saved');
        } catch (_) {
          if (!mounted) return;
          if (_voiceRequestIsCurrent(epoch)) {
            toast(context, '음성 설정을 저장하지 못했어요. 다시 시도해 주세요.');
          }
        }
        return;
      }
      final pack = await _prepareVoice(epoch);
      if (!mounted) return;
      final script = _script;
      if (pack == null || script == null || !_voiceRequestIsCurrent(epoch))
        return;
      final options = await VoiceOptions.load(
        pack,
        script.id,
        script.paragraphs,
        persistAssignments: false,
      );
      if (!mounted) return;
      if (!_voiceRequestIsCurrent(epoch)) return;
      if (settings) {
        final confirmed = await voiceSheet(
          context,
          options,
          _turns,
          false,
          recording: true,
          editing: true,
        );
        if (!mounted || confirmed != true || !_voiceRequestIsCurrent(epoch))
          return;
        try {
          await options.save(script.id, recording: true);
        } catch (_) {
          if (!mounted) return;
          if (_voiceRequestIsCurrent(epoch)) {
            toast(context, '음성 설정을 저장하지 못했어요. 다시 시도해 주세요.');
          }
          return;
        }
        if (!mounted || !_voiceRequestIsCurrent(epoch)) return;
        setState(() => _voiceOptions = options);
        return;
      }
      try {
        final prefs = await SharedPreferences.getInstance();
        if (!mounted || !_voiceRequestIsCurrent(epoch)) return;
        try {
          if (!await prefs.setBool(_voiceKey, true))
            throw StateError('Voice preference was not saved');
          if (!mounted || !_voiceRequestIsCurrent(epoch)) {
            await prefs.setBool(_voiceKey, false);
            return;
          }
        } catch (_) {
          try {
            await prefs.setBool(_voiceKey, false);
          } catch (_) {}
          rethrow;
        }
      } catch (_) {
        if (!mounted) return;
        if (_voiceRequestIsCurrent(epoch)) {
          toast(context, '음성 설정을 저장하지 못했어요. 다시 시도해 주세요.');
        }
        return;
      }
      setState(() {
        _voiceOptions = options;
        _voiceEnabled = true;
      });
    } catch (_) {
      if (!mounted) return;
      if (_voiceRequestIsCurrent(epoch)) {
        toast(context, '상대역 음성을 불러오지 못했어요. 다시 시도해 주세요.');
      }
    } finally {
      if (mounted) setState(() => _checkingVoice = false);
    }
  }

  Future<void> _releaseVoiceCapture() async {
    if (!_voiceCapture) return;
    _voiceCapture = false;
    try {
      await Rehearsal.setCaptureMode(false);
    } catch (_) {}
  }

  Future<void> _nextDelay() async {
    final v = _delays[(_delays.indexOf(_delay) + 1) % _delays.length];
    setState(() => _delay = v);
    try {
      await (await SharedPreferences.getInstance()).setInt(_delayKey, v);
    } catch (_) {}
  }

  Future<void> _countdown() async {
    if (_phase != _Phase.ready ||
        _ctrl == null ||
        _checkingVoice ||
        !_preferencesReady ||
        !_foreground)
      return;
    if (widget.scriptId != null && _script == null) {
      toast(context, '대본을 불러오는 중이에요.');
      return;
    }
    final epoch = _activityEpoch;
    if (_voiceEnabled && _canUseVoice) {
      setState(() => _checkingVoice = true);
      try {
        final pack = await _prepareVoice(epoch);
        final script = _script;
        if (pack == null || script == null || !_voiceRequestIsCurrent(epoch))
          return;
        final options =
            _voiceOptions ??
            await VoiceOptions.load(
              pack,
              script.id,
              script.paragraphs,
              persistAssignments: false,
            );
        if (!_voiceRequestIsCurrent(epoch)) return;
        _voiceOptions = options;
        try {
          await Rehearsal.prepareFirst(options, _turns);
        } catch (_) {
          // Playback can still prepare the first line if prewarming fails.
        }
      } catch (_) {
        if (!mounted) return;
        if (_voiceRequestIsCurrent(epoch)) {
          toast(context, '상대역 음성을 불러오지 못했어요. 다시 시도해 주세요.');
        }
        return;
      } finally {
        if (mounted) setState(() => _checkingVoice = false);
      }
    }
    if (!_voiceRequestIsCurrent(epoch)) return;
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
    if (!mounted ||
        !_foreground ||
        _ctrl == null ||
        (_phase != _Phase.ready && _phase != _Phase.countdown)) {
      return;
    }
    final epoch = _activityEpoch;
    final controller = _ctrl!;
    setState(
      () => _phase = _Phase.starting,
    ); // nothing to press while the recorder starts
    if (_voiceEnabled && _canUseVoice && _pack != null) {
      try {
        await Rehearsal.setCaptureMode(true);
        _voiceCapture = true;
      } catch (_) {
        if (mounted) {
          toast(context, '촬영 중 상대역 음성을 준비하지 못했어요.');
          setState(() => _phase = _Phase.ready);
        }
        return;
      }
    }
    if (!mounted || !_foreground || epoch != _activityEpoch) {
      await _releaseVoiceCapture();
      if (mounted) setState(() => _phase = _Phase.ready);
      return;
    }
    try {
      await controller.startVideoRecording();
    } catch (_) {
      await _releaseVoiceCapture();
      final c = _ctrl;
      _ctrl = null;
      await c?.dispose();
      if (mounted) setState(() => _phase = _Phase.failed);
      return;
    }
    if (!mounted || !_foreground || epoch != _activityEpoch) {
      var stopped = false;
      try {
        await controller.stopVideoRecording();
        stopped = true;
      } catch (_) {}
      await _releaseVoiceCapture();
      if (mounted) {
        if (stopped) {
          setState(() => _phase = _Phase.ready);
        } else {
          _ctrl = null;
          await controller.dispose();
          if (mounted) setState(() => _phase = _Phase.failed);
        }
      }
      return;
    }
    _clock
      ..reset()
      ..start();
    setState(() => _phase = _Phase.recording);
    if (_voiceCapture && _pack != null && _script != null) {
      _reportedVoiceFailure = false;
      unawaited(
        _voice.start(
          _pack!,
          _script!,
          _turns,
          recording: true,
          preparedOptions: _voiceOptions,
        ),
      );
    }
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
    if (_voiceCapture) await _voice.stopAndWait();
    XFile? file;
    try {
      file = await _ctrl!.stopVideoRecording();
    } catch (_) {}
    await _releaseVoiceCapture();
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
    final clip = RecordedClip(f.path, ms, fromList: widget.fromList, range: _range);
    context.pushReplacement(
      widget.scriptId == null
          ? '/shoot/save'
          : '/script/${widget.scriptId}/shoot/${widget.sceneIndex}/save',
      extra: clip,
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final foreground = state == AppLifecycleState.resumed;
    if (_foreground != foreground) {
      if (!foreground) _activityEpoch++;
      _foreground = foreground;
      if (mounted) setState(() {});
    }
    // Leaving the app (call, home) ends the recording; the file goes to the save screen.
    if (!foreground) {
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
    final scene = s == null
        ? null
        : s.scenes[widget.sceneIndex.clamp(0, s.scenes.length - 1)];
    final recording = _phase == _Phase.recording;
    final routeIsCurrent = ModalRoute.of(context)?.isCurrent == true;
    final front =
        _cams.isNotEmpty &&
        _cams[_camIndex].lensDirection == CameraLensDirection.front;
    return Landscape(
      child: PopScope(
        canPop:
            !recording &&
            _phase != _Phase.starting &&
            _phase != _Phase.stopping,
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
                        if (_ctrl != null && _ctrl!.value.isInitialized)
                          Center(child: CameraPreview(_ctrl!)),
                        const _ThirdsGrid(),
                        const Positioned(
                          left: 0,
                          right: 0,
                          top: 0,
                          height: 110,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [Color(0xCC171917), Color(0x00171917)],
                              ),
                            ),
                          ),
                        ),
                        if (_phase == _Phase.denied)
                          _message('카메라와 마이크 권한이 필요해요.', settings: true),
                        if (_phase == _Phase.failed)
                          _message('카메라를 열지 못했어요.', retry: _start)
                        else if (_scriptFailed)
                          _message('대본을 불러오지 못했어요.', retry: _load),
                        // .cam-meta
                        Positioned(
                          left: 24,
                          top: 22,
                          right: 160,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                s?.title ??
                                    (widget.scriptId == null ? '자유 촬영' : ''),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: cue(
                                  16,
                                  weight: FontWeight.w500,
                                  color: Colors.white,
                                ).copyWith(shadows: _shadow),
                              ),
                              const SizedBox(height: 5),
                              if (scene != null)
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Flexible(
                                      child: Text(
                                        '씬 ${two(widget.sceneIndex + 1)} ${scene.name}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: cue(
                                          14,
                                          color: const Color(0xFFC6CEC0),
                                        ).copyWith(shadows: _shadow),
                                      ),
                                    ),
                                    if (_range != null) ...[
                                      const SizedBox(width: 6),
                                      Text(
                                        '선택 구간',
                                        style: cue(
                                          11,
                                          color: const Color(0xFFC6CEC0),
                                        ).copyWith(shadows: _shadow),
                                      ),
                                    ],
                                  ],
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
                                  decoration: const BoxDecoration(
                                    color: CueColors.rec,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 7),
                              ],
                              Text(
                                recording
                                    ? clockLabel(_clock.elapsedMilliseconds)
                                    : _checkingVoice && routeIsCurrent
                                    ? '음성 준비 중'
                                    : switch (_phase) {
                                        _Phase.preparing => '카메라 준비 중',
                                        _Phase.starting => '촬영 시작 중',
                                        _Phase.stopping => '촬영 끝내는 중',
                                        _Phase.denied || _Phase.failed => '',
                                        _ when _scriptFailed => '',
                                        _ when widget.scriptId != null && s == null => '대본 불러오는 중',
                                        _ => '준비',
                                      },
                                style: cue(
                                  16,
                                  weight: FontWeight.w500,
                                  color: Colors.white,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (_phase == _Phase.ready &&
                            !_showReminders &&
                            widget.scriptId != null &&
                            _reminders.isNotEmpty)
                          Positioned(
                            left: 24,
                            bottom: 50,
                            child: Tooltip(
                              message: '촬영 전 메모 ${_reminders.length}개 보기',
                              child: InkWell(
                                borderRadius: BorderRadius.circular(10),
                                onTap: _checkingVoice || !_foreground
                                    ? null
                                    : () =>
                                          setState(() => _showReminders = true),
                                child: Container(
                                  width: 44,
                                  height: 44,
                                  decoration: BoxDecoration(
                                    border: Border.all(
                                      color: const Color(0xFF697161),
                                    ),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Stack(
                                    clipBehavior: Clip.none,
                                    children: [
                                      const Center(
                                        child: CueIcon('note', color: Colors.white),
                                      ),
                                      Positioned(
                                        right: -6,
                                        top: -6,
                                        child: Container(
                                          constraints: const BoxConstraints(minWidth: 20, minHeight: 20),
                                          padding: const EdgeInsets.symmetric(horizontal: 4),
                                          alignment: Alignment.center,
                                          decoration: BoxDecoration(
                                            color: CueColors.blue,
                                            borderRadius: BorderRadius.all(Radius.circular(10)),
                                          ),
                                          child: Text(
                                            _reminders.length > 99 ? '99+' : '${_reminders.length}',
                                            style: cue(11, color: CueColors.ink, weight: FontWeight.w600),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        if (_showReminders && _phase == _Phase.ready)
                          _reminderCard(),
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

  Widget _message(String text, {bool settings = false, VoidCallback? retry}) =>
      Center(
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
                  if (settings)
                    _DarkButton('설정 열기', primary: true, onTap: openAppSettings),
                  if (retry != null)
                    _DarkButton('다시 시도', primary: true, onTap: retry),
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
            decoration: BoxDecoration(
              color: CueColors.blue,
              borderRadius: BorderRadius.circular(CueRadius.md),
            ),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '촬영 전에 다시 볼 메모 ${_reminders.length}',
                    style: cue(
                      13,
                      weight: FontWeight.w600,
                      color: const Color(0xFF3E4E57),
                    ),
                  ),
                  const SizedBox(height: 6),
                  if (_reminders.isEmpty)
                    Text('촬영 전에 다시 볼 메모가 없어요.', style: cue(15, height: 1.65)),
                  for (final m in _reminders) ...[
                    Text(
                      '“${m.quote}”',
                      style: cue(13, color: CueColors.cardSource),
                    ),
                    const SizedBox(height: 4),
                    if (m.body.isNotEmpty)
                      Text(m.body, style: cue(15, height: 1.65)),
                    const SizedBox(height: 8),
                  ],
                ],
              ),
            ),
          ),
          Positioned(
            right: 2,
            top: 1,
            child: CueIconButton(
              'close',
              tooltip: '메모 닫기',
              size: 16,
              extent: 40,
              onPressed: () => setState(() => _showReminders = false),
            ),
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
          const SizedBox(height: 6),
          Text(
            '$_count',
            style: cue(
              100,
              weight: FontWeight.w500,
              color: CueColors.lime,
              height: 1.2,
            ),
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
    final busy =
        recording || _phase == _Phase.starting || _phase == _Phase.stopping;
    // Red only when a tap starts (or ends) a take.
    final canStart =
        _phase == _Phase.ready &&
        !_checkingVoice &&
        _foreground &&
        (widget.scriptId == null || _script != null);
    return Container(
      width: 100,
      decoration: const BoxDecoration(
        color: CueColors.rail,
        border: Border(left: BorderSide(color: Color(0x0BFFFFFF))),
      ),
      padding: const EdgeInsets.fromLTRB(0, 12, 0, 18),
      child: Stack(
        children: [
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: CueIconButton(
              'close',
              tooltip: '촬영 닫기',
              color: Colors.white,
              onPressed: busy ? null : () => context.pop(),
            ),
          ),
          Positioned.fill(
            child: LayoutBuilder(
              builder: (context, bounds) {
                final center = bounds.maxHeight / 2;
                return Stack(
                  children: [
                    if (!recording)
                      Positioned(
                        top: (center - 122).clamp(44.0, double.infinity),
                        left: 0,
                        right: 0,
                        child: Center(
                          child: Tooltip(
                            message: '카메라 전환',
                            child: Semantics(
                              button: true,
                              enabled:
                                  _phase == _Phase.ready &&
                                  !_checkingVoice &&
                                  _foreground &&
                                  _cams.length > 1,
                              label: '카메라 전환',
                              child: Material(
                                color: Colors.transparent,
                                shape: const CircleBorder(),
                                child: InkWell(
                                  customBorder: const CircleBorder(),
                                  onTap:
                                      _phase == _Phase.ready &&
                                          !_checkingVoice &&
                                          _foreground &&
                                          _cams.length > 1
                                      ? _switchCamera
                                      : null,
                                  child: const SizedBox.square(
                                    dimension: 44,
                                    child: Center(
                                      child: CueIcon(
                                        'cameraSwitch',
                                        size: 27,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    Positioned(
                      top: center - 34,
                      left: 16,
                      right: 16,
                      child: Center(
                        child: Semantics(
                          button: true,
                          enabled: canStart || recording,
                          label: recording ? '촬영 종료' : '촬영 시작',
                          child: GestureDetector(
                            onTap: recording
                                ? _stop
                                : canStart
                                ? _countdown
                                : null,
                            child: Container(
                              width: 68,
                              height: 68,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: Colors.white,
                                  width: 2,
                                ),
                              ),
                              child: Center(
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 180),
                                  curve: Curves.easeOut,
                                  width: recording ? 25 : 52,
                                  height: recording ? 25 : 52,
                                  decoration: BoxDecoration(
                                    color: canStart || recording
                                        ? CueColors.rec
                                        : const Color(0x40FFFFFF),
                                    borderRadius: BorderRadius.circular(
                                      recording ? 6 : 26,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (!recording && widget.scriptId != null)
                      Positioned(
                        top: center + 64,
                        left: 0,
                        right: 0,
                        child: Center(
                          child: Tooltip(
                            message: _voiceEnabled && _canUseVoice
                                ? '상대역 음성 끄기'
                                : '상대역 음성 켜기',
                            triggerMode: TooltipTriggerMode.manual,
                            child: Semantics(
                              label: '상대역 음성',
                              hint: '길게 눌러 촬영 음성 설정',
                              button: true,
                              toggled: _voiceEnabled && _canUseVoice,
                              child: Material(
                                color: Colors.transparent,
                                shape: const CircleBorder(),
                                child: InkWell(
                                  onTap:
                                      _phase == _Phase.ready &&
                                          !_checkingVoice &&
                                          _foreground
                                      ? () => _toggleVoice()
                                      : null,
                                  onLongPress:
                                      _phase == _Phase.ready &&
                                          !_checkingVoice &&
                                          _foreground
                                      ? () => _toggleVoice(settings: true)
                                      : null,
                                  customBorder: const CircleBorder(),
                                  child: SizedBox.square(
                                    dimension: 44,
                                    child: Center(
                                      child: CueIcon(
                                        _voiceEnabled && _canUseVoice
                                            ? 'microphoneOn'
                                            : 'microphoneOff',
                                        size: 23,
                                        color: CueColors.onDark,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    if (recording)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: SizedBox(
                          height: 44,
                          child: Center(
                            child: Text(
                              'TAKE ${two(_nextNo)}',
                              style: cue(13, color: CueColors.onDark),
                            ),
                          ),
                        ),
                      )
                    else
                      Positioned(
                        top: center + 115,
                        left: 0,
                        right: 0,
                        child: Center(
                          child: _RailButton(
                            '$_delay초',
                            icon: 'timer',
                            tooltip: '촬영 타이머',
                            semanticLabel:
                                '촬영 타이머, ${_delay == 0 ? '바로 시작' : '$_delay초 후 시작'}',
                            onTap:
                                _phase == _Phase.ready &&
                                    !_checkingVoice &&
                                    _foreground
                                ? _nextDelay
                                : null,
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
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
  Widget build(BuildContext context) =>
      IgnorePointer(child: CustomPaint(painter: _ThirdsPainter()));
}

class _ThirdsPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = const Color(0x15A5B39A)
      ..strokeWidth = 1;
    for (final f in [1 / 3, 2 / 3]) {
      canvas.drawLine(
        Offset(size.width * f, 0),
        Offset(size.width * f, size.height),
        p,
      );
      canvas.drawLine(
        Offset(0, size.height * f),
        Offset(size.width, size.height * f),
        p,
      );
    }
  }

  @override
  bool shouldRepaint(_ThirdsPainter old) => false;
}

/// Text button on the dark rail, 44px tall.
class _RailButton extends StatelessWidget {
  const _RailButton(
    this.label, {
    required this.tooltip,
    required this.onTap,
    this.icon,
    this.semanticLabel,
  });
  final String label;
  final String tooltip;
  final VoidCallback? onTap;
  final String? icon;
  final String? semanticLabel;
  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    excludeFromSemantics: semanticLabel != null,
    child: Semantics(
      button: true,
      label: semanticLabel,
      excludeSemantics: semanticLabel != null,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(CueRadius.sm),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48, minWidth: 84),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[
                CueIcon(icon!, size: 20, color: CueColors.onDark),
                const SizedBox(height: 2),
              ],
              Text(
                label,
                textAlign: TextAlign.center,
                style: cue(13, color: CueColors.onDark),
              ),
            ],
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
      side: BorderSide(
        color: primary ? CueColors.lime : const Color(0xFF697161),
      ),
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
            style: cue(
              14,
              weight: primary ? FontWeight.w600 : FontWeight.w400,
              color: primary ? CueColors.ink : Colors.white,
            ),
          ),
        ),
      ),
    ),
  );
}
