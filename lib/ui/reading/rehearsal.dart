import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/theme.dart';
import '../../domain/script.dart';
import '../../parse/roles.dart';
import '../common/widgets.dart';
import 'voice_pack.dart';

typedef Turn = ({String id, String name, String text, bool mine});

List<Turn> rehearsalTurns(List<Paragraph> paragraphs, (int, int)? range) {
  final turns = <Turn>[];
  final speakers = resolvedSpeakers(paragraphs);
  // Once lines carry names, an unnamed line is narration unless it is mine.
  final named = speakers.length >= 2;
  for (var i = 0; i < paragraphs.length; i++) {
    final p = paragraphs[i];
    final speaker = speakers[p.id];
    if (speaker == null &&
        (p.isSpeakerLabel || p.isDirection || (named && !p.picked))) {
      continue;
    }
    final name = speaker ?? '상대역';
    if (range != null && (i < range.$1 || i > range.$2)) continue;
    // A line that only looks like a name ("종현아") is said in full.
    final text = p.text
        .substring(p.isSpeakerLabel ? 0 : p.spokenFrom(speaker))
        .replaceAll(RegExp(r'\([^()]*\)'), ' ')
        .trim();
    if (text.isNotEmpty) {
      turns.add((id: p.id, name: name, text: text, mine: p.picked));
    }
  }
  return turns;
}

class VoiceOptions {
  VoiceOptions(this.pack);
  static const delays = [1000, 1500, 3000];
  final VoicePack pack;
  String voiceFor(String name) {
    final selected = choices[name];
    if (selected != null && pack.voices.containsKey(selected)) return selected;
    return pack.voices.keys.first;
  }

  bool automatic = true;
  int delay = 1500;
  bool loop = false;
  final choices = <String, String>{};

  static Future<VoiceOptions> load(
    VoicePack pack,
    String script,
    List<Paragraph> paragraphs, {
    bool persistAssignments = true,
  }) async {
    final options = VoiceOptions(pack);
    try {
      final prefs = await SharedPreferences.getInstance();
      options.automatic = prefs.getBool('voice.auto') ?? true;
      options.loop = prefs.getBool('voice.loop') ?? false;
      final delay = prefs.getInt('voice.delay') ?? 1500;
      options.delay = delays.contains(delay) ? delay : 1500;
      final raw = prefs.getString('voice.cast.$script');
      if (raw != null) {
        options.choices.addAll(
          Map<String, String>.from(jsonDecode(raw) as Map),
        );
      }
    } catch (_) {
      // Defaults still allow a rehearsal without preferences.
    }
    // Allocate across the whole script, so opening a different scene first
    // cannot reshuffle the cast. Explicit choices always take priority.
    final names = rehearsalTurns(
      paragraphs,
      null,
    ).where((t) => !t.mine).map((t) => t.name).toSet();
    final order = pack.voices.keys;
    final counts = {for (final key in order) key: 0};
    for (final name in names) {
      final key = options.choices[name];
      if (key != null && counts.containsKey(key)) {
        counts[key] = counts[key]! + 1;
      }
    }
    var changed = false;
    for (final name in names) {
      if (counts.containsKey(options.choices[name])) continue;
      final key = order.reduce((a, b) => counts[a]! <= counts[b]! ? a : b);
      options.choices[name] = key;
      counts[key] = counts[key]! + 1;
      changed = true;
    }
    if (changed && persistAssignments) {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(
          'voice.cast.$script',
          jsonEncode(options.choices),
        );
      } catch (_) {
        // The current run can still use the deterministic assignment.
      }
    }
    return options;
  }

  Future<void> save(String script, {bool recording = false}) async {
    final prefs = await SharedPreferences.getInstance();
    if (!recording &&
        (!await prefs.setBool('voice.auto', automatic) ||
            !await prefs.setBool('voice.loop', loop))) {
      throw StateError('Voice settings were not saved');
    }
    if (!await prefs.setInt('voice.delay', delay) ||
        !await prefs.setString('voice.cast.$script', jsonEncode(choices))) {
      throw StateError('Voice settings were not saved');
    }
  }
}

class Rehearsal extends ChangeNotifier {
  static const _channel = MethodChannel('cue/rehearsal');
  static Future<void>? _stopping;
  static int _audioEpoch = 0;
  static int _turnId = 0;
  static bool _handlerInstalled = false;
  static Rehearsal? _owner;
  static Rehearsal? _listening;

  /// Keep the iOS audio session available to the camera during a take.
  static Future<void> setCaptureMode(bool enabled) async {
    if (!Platform.isIOS) return;
    await _channel.invokeMethod<void>('captureMode', {'enabled': enabled});
  }

  /// Serialize global channel stops before starting another audio operation.
  static Future<void> stopAudio() {
    _audioEpoch++;
    final previous = _stopping;
    final stopping = () async {
      if (previous != null) await previous;
      try {
        await _channel.invokeMethod<void>('stop');
      } catch (_) {
        // The platform view may already have stopped audio.
      }
    }();
    _stopping = stopping;
    unawaited(
      stopping.then((_) {
        if (identical(_stopping, stopping)) _stopping = null;
      }),
    );
    return stopping;
  }

  static Future<void> _prepare(VoiceOptions options, Turn turn) async {
    try {
      await options.pack.prepare(turn.text, options.voiceFor(turn.name));
    } catch (_) {
      // Playback can synthesize normally if preparation fails.
    }
  }

  /// Warm the first partner line before a camera take starts.
  static Future<void> prepareFirst(
    VoiceOptions options,
    List<Turn> turns,
  ) async {
    final epoch = _audioEpoch;
    await _stopping;
    if (epoch != _audioEpoch) return;
    for (final turn in turns) {
      if (!turn.mine) {
        await _prepare(
          options,
          turn,
        ).timeout(const Duration(seconds: 4), onTimeout: () {});
        return;
      }
    }
  }

  static void _installHandler() {
    if (_handlerInstalled) return;
    _handlerInstalled = true;
    _channel.setMethodCallHandler((call) async {
      final owner = _listening;
      if (call.method == 'voiceDetected' &&
          call.arguments is Map &&
          owner != null &&
          call.arguments['turnId'] == owner._listeningId &&
          owner.active &&
          !owner.paused &&
          owner.waiting &&
          owner.status != '듣는 중') {
        owner.status = '듣는 중';
        owner.notifyListeners();
      }
      return null;
    });
  }

  int _ticket = 0;
  int? _listeningId;
  int _index = 0;
  int _nextIndex = 0;
  List<Turn> _turns = [];
  Future<VoiceOptions>? _optionsReady;
  bool _optionsLoaded = false;
  bool _manual = false;
  bool _recording = false;
  bool active = false;
  bool paused = false;
  bool waiting = false;
  bool preparing = false;
  String? failure;
  String status = '';
  late VoiceOptions options;

  bool get _automatic => _recording || options.automatic;
  bool get autoListening => waiting && _automatic && !_manual;
  String? get current =>
      active && _index < _turns.length ? _turns[_index].id : null;

  void _endListening([int? id]) {
    if (id != null && _listeningId != id) return;
    _listeningId = null;
    if (identical(_listening, this)) _listening = null;
  }

  void stop({bool notify = true}) {
    _ticket++;
    _endListening();
    if (active && identical(_owner, this)) unawaited(stopAudio());
    if (identical(_owner, this)) _owner = null;
    active = paused = waiting = preparing = false;
    status = '';
    if (notify) notifyListeners();
  }

  Future<void> stopAndWait() async {
    stop();
    await _stopping;
  }

  Future<void> _loadWhilePaused(
    int ticket,
    Future<VoiceOptions> loading,
  ) async {
    final loaded = await loading;
    if (ticket != _ticket || !paused || !active) return;
    options = loaded;
    _optionsLoaded = true;
    preparing = false;
    notifyListeners();
  }

  void pause() {
    if (!active || paused) return;
    final ticket = ++_ticket;
    _endListening();
    paused = true;
    waiting = false;
    status = '일시정지';
    unawaited(stopAudio());
    if (!_optionsLoaded && _optionsReady != null) {
      unawaited(_loadWhilePaused(ticket, _optionsReady!));
    } else {
      preparing = false;
    }
    notifyListeners();
  }

  /// Stop native playback and listening before opening voice settings.
  Future<void> pauseForSettings() async {
    pause();
    if (active && paused && !_optionsLoaded && _optionsReady != null) {
      await _optionsReady;
    }
    await _stopping;
  }

  void resume() {
    if (!active || !paused) return;
    paused = false;
    preparing = true;
    _manual = false;
    status = '음성 준비 중';
    final ticket = ++_ticket;
    notifyListeners();
    unawaited(_resume(ticket));
  }

  Future<void> _resume(int ticket) async {
    if (!_optionsLoaded && _optionsReady != null) {
      final loaded = await _optionsReady!;
      if (ticket != _ticket) return;
      options = loaded;
      _optionsLoaded = true;
    }
    await _begin(ticket);
  }

  void next() {
    if (!waiting || paused) return;
    waiting = false;
    _endListening();
    _index = _nextIndex;
    final ticket = ++_ticket;
    unawaited(stopAudio().then((_) => _play(ticket)));
  }

  Future<void> start(
    VoicePack pack,
    Script script,
    List<Turn> turns, {
    bool recording = false,
    VoiceOptions? preparedOptions,
  }) async {
    if (_owner != null && !identical(_owner, this)) _owner!.stop();
    stop(notify: false);
    _owner = this;
    final ticket = _ticket;
    _turns = List.of(turns);
    _index = 0;
    _manual = false;
    _recording = recording;
    _optionsLoaded = false;
    _optionsReady = preparedOptions != null
        ? Future.value(preparedOptions)
        : VoiceOptions.load(pack, script.id, script.paragraphs);
    options = preparedOptions ?? VoiceOptions(pack);
    failure = null;
    active = preparing = true;
    status = '음성 준비 중';
    notifyListeners();
    final loaded = await _optionsReady!;
    if (ticket != _ticket) return;
    options = loaded;
    _optionsLoaded = true;
    await _begin(ticket);
  }

  Future<void> _begin(int ticket) async {
    await _stopping;
    if (ticket != _ticket || !active || paused) return;
    if (!_recording && options.automatic && Platform.isAndroid) {
      try {
        final permission = await Permission.microphone.request();
        if (ticket != _ticket) return;
        _manual = !permission.isGranted;
      } catch (_) {
        if (ticket != _ticket) return;
        _manual = true;
      }
    }
    preparing = false;
    await _play(ticket);
  }

  void _finish(String message, {bool failed = false}) {
    stop(notify: false);
    status = message;
    if (failed) failure = message;
    notifyListeners();
  }

  int _endOfMine(int index) {
    var end = index + 1;
    if (_automatic && !_manual) {
      while (end < _turns.length && _turns[end].mine) {
        end++;
      }
    }
    return end;
  }

  Future<void> _prepareFollowing(int index) async {
    for (var i = index; i < _turns.length; i++) {
      if (!_turns[i].mine) {
        await _prepare(options, _turns[i]);
        return;
      }
    }
    if (!_recording && options.loop) {
      for (var i = 0; i < index && i < _turns.length; i++) {
        if (!_turns[i].mine) {
          await _prepare(options, _turns[i]);
          return;
        }
      }
    }
  }

  Future<void> _play(int ticket) async {
    await _stopping;
    while (ticket == _ticket && active && !paused) {
      if (_index >= _turns.length) {
        if (_turns.isEmpty || _recording || !options.loop) {
          _finish('재생이 끝났어요.');
          return;
        }
        _index = 0;
      }
      final turn = _turns[_index];
      if (turn.mine) {
        _nextIndex = _endOfMine(_index);
        waiting = true;
        status = _manual ? '마이크를 쓸 수 없어요.' : '내 차례';
        notifyListeners();
        if (ticket != _ticket || !autoListening) return;
        _installHandler();
        final id = ++_turnId;
        _listening = this;
        _listeningId = id;
        final listening = _channel.invokeMethod<void>('listen', {
          'silenceMs': options.delay,
          'turnId': id,
        });
        unawaited(_prepareFollowing(_nextIndex));
        try {
          await listening;
        } catch (_) {
          if (ticket != _ticket) return;
          if (_recording) {
            _finish('마이크 연결이 끊겨 상대역 음성을 멈췄어요.', failed: true);
            return;
          }
          _manual = true;
          _nextIndex = _index + 1;
          status = '마이크를 쓸 수 없어요.';
          notifyListeners();
          return;
        } finally {
          _endListening(id);
        }
        if (ticket != _ticket) return;
        waiting = false;
        _index = _nextIndex;
      } else {
        waiting = false;
        status = '${turn.name} 대사';
        notifyListeners();
        if (ticket != _ticket) return;
        try {
          await options.pack.speak(turn.text, options.voiceFor(turn.name));
        } catch (_) {
          if (ticket == _ticket) {
            _finish('상대역 음성을 재생하지 못했어요.', failed: true);
          }
          return;
        }
        if (ticket != _ticket) return;
        _index++;
      }
    }
  }

  @override
  void dispose() {
    stop(notify: false);
    super.dispose();
  }
}

class VoicePanel extends StatelessWidget {
  const VoicePanel(this.session, {super.key});
  final Rehearsal session;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 22),
    child: Row(
      children: [
        Expanded(
          child: Text(session.status, style: cue(14, weight: FontWeight.w600)),
        ),
        if (session.waiting)
          TextButton(
            onPressed: session.next,
            child: Text(
              session.autoListening ? '건너뛰기' : '다음 대사',
              style: cue(14),
            ),
          ),
        if (session.active && !session.preparing)
          CueIconButton(
            session.paused ? 'rehearsalPlay' : 'rehearsalPause',
            tooltip: session.paused ? '다시 재생' : '일시정지',
            onPressed: session.paused ? session.resume : session.pause,
          )
        else
          CueIconButton('close', tooltip: '닫기', onPressed: session.stop),
      ],
    ),
  );
}

class _VoicePreview extends ChangeNotifier {
  _VoicePreview(this.pack, {required this.recording});

  final VoicePack pack;
  final bool recording;
  String? playing;
  String? error;
  int _ticket = 0;
  bool _speaking = false;
  bool _capture = false;
  bool _disposed = false;
  Future<void> _operations = Future.value();

  Future<void> _queue(Future<void> Function() operation) =>
      _operations = _operations.then((_) => operation());

  Future<void> _release() async {
    if (_speaking) {
      _speaking = false;
      try {
        await Rehearsal.stopAudio();
      } catch (_) {
        // The native player may already have stopped.
      }
    }
    if (_capture) {
      _capture = false;
      try {
        await Rehearsal.setCaptureMode(false);
      } catch (_) {
        // The camera may already have released its audio session.
      }
    }
  }

  Future<void> stop() {
    _ticket++;
    playing = null;
    error = null;
    if (!_disposed) notifyListeners();
    return _queue(_release);
  }

  void toggle(String voice, String line) {
    if (_disposed) return;
    if (playing == voice) {
      unawaited(stop());
      return;
    }
    final ticket = ++_ticket;
    playing = voice;
    error = null;
    notifyListeners();
    unawaited(
      _queue(() async {
        await _release();
        if (_disposed || ticket != _ticket) return;
        try {
          if (recording) {
            await Rehearsal.setCaptureMode(true);
            _capture = true;
          }
          if (_disposed || ticket != _ticket) {
            await _release();
            return;
          }
          _speaking = true;
          unawaited(_play(ticket, voice, line));
        } catch (_) {
          await _release();
          if (!_disposed && ticket == _ticket) {
            playing = null;
            error = '목소리를 재생하지 못했어요.';
            notifyListeners();
          }
        }
      }),
    );
  }

  Future<void> _play(int ticket, String voice, String line) async {
    var failed = false;
    try {
      await pack.speak(line, voice);
    } catch (_) {
      failed = true;
    }
    if (_disposed || ticket != _ticket) return;
    await _queue(_release);
    if (_disposed || ticket != _ticket) return;
    playing = null;
    error = failed ? '목소리를 재생하지 못했어요.' : null;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _ticket++;
    unawaited(_queue(_release));
    super.dispose();
  }
}

String _voiceExcerpt(List<Turn> turns, String name) {
  for (final turn in turns) {
    if (turn.mine || turn.name != name) continue;
    final line = turn.text.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (line.isNotEmpty) {
      return String.fromCharCodes(line.runes.take(72)).trim();
    }
  }
  return '안녕하세요. 만나서 반가워요.';
}

Future<String?> _pickVoice(
  BuildContext context,
  _VoicePreview preview,
  String selected,
  String line,
) async {
  var closing = false;
  try {
    return await showDialog<String>(
      context: context,
      barrierColor: CueColors.night ? const Color(0x99000000) : const Color(0x5920221F),
      builder: (dialogContext) {
        Future<void> close(String? value) async {
          if (closing) return;
          closing = true;
          await preview.stop();
          if (dialogContext.mounted) Navigator.of(dialogContext).pop(value);
        }

        return PopScope<String>(
          canPop: false,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) unawaited(close(null));
          },
          child: Dialog(
            backgroundColor: CueColors.paper,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(CueRadius.lg),
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 380),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 8, 18, 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '상대역 목소리',
                            style: cue(17, weight: FontWeight.w600),
                          ),
                        ),
                        CueIconButton(
                          'close',
                          tooltip: '닫기',
                          size: 18,
                          onPressed: () => unawaited(close(null)),
                        ),
                      ],
                    ),
                    AnimatedBuilder(
                      animation: preview,
                      builder: (context, _) => preview.error == null
                          ? const SizedBox.shrink()
                          : Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: Text(
                                preview.error!,
                                style: cue(13, color: CueColors.error),
                              ),
                            ),
                    ),
                    Flexible(
                      child: AnimatedBuilder(
                        animation: preview,
                        builder: (context, _) => SingleChildScrollView(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (final voice in preview.pack.voices.entries)
                                Row(
                                  children: [
                                    Expanded(
                                      child: Semantics(
                                        selected: selected == voice.key,
                                        child: InkWell(
                                          onTap: () =>
                                              unawaited(close(voice.key)),
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(
                                              vertical: 13,
                                            ),
                                            child: Row(
                                              children: [
                                                Expanded(
                                                  child: Text(
                                                    voice.value,
                                                    style: cue(15),
                                                  ),
                                                ),
                                                if (selected == voice.key)
                                                  Icon(
                                                    Icons.check,
                                                    size: 18,
                                                    color: CueColors.deepGreen,
                                                  ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                    IconButton(
                                      tooltip: preview.playing == voice.key
                                          ? '미리 듣기 중지'
                                          : '미리 듣기',
                                      onPressed: () =>
                                          preview.toggle(voice.key, line),
                                      icon: Icon(
                                        preview.playing == voice.key
                                            ? Icons.stop_circle_outlined
                                            : Icons.play_circle_outline,
                                        size: 22,
                                      ),
                                      color: CueColors.muted,
                                    ),
                                  ],
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  } finally {
    await preview.stop();
  }
}

Future<bool?> voiceSheet(
  BuildContext context,
  VoiceOptions options,
  List<Turn> turns,
  bool hidden, {
  bool recording = false,
  bool editing = false,
}) async {
  final cast = turns.where((t) => !t.mine).map((t) => t.name).toSet();
  final choices = Map<String, String>.of(options.choices);
  var automatic = options.automatic;
  var delay = options.delay;
  var hideLines = hidden;
  var loop = options.loop;
  final preview = _VoicePreview(options.pack, recording: recording);
  String voiceFor(String name) {
    final voice = choices[name];
    return voice != null && options.pack.voices.containsKey(voice)
        ? voice
        : options.pack.voices.keys.first;
  }

  try {
    return await showCueSheet<bool>(
      context,
      (c) => StatefulBuilder(
        builder: (c, set) {
          Widget row(String label, Widget control) => ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    style: cue(15),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 8),
                control,
              ],
            ),
          );
          Widget toggle(
            String label,
            bool value,
            ValueChanged<bool> onChanged,
          ) => SwitchListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: Text(label, style: cue(15)),
            value: value,
            onChanged: onChanged,
            activeThumbColor: CueColors.switchThumb(true),
            inactiveThumbColor: CueColors.switchThumb(false),
            activeTrackColor: Theme.of(c).colorScheme.surfaceContainerHighest,
            trackOutlineColor: WidgetStatePropertyAll(Theme.of(c).colorScheme.outline),
          );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      recording ? '촬영 음성 설정' : '음성 설정',
                      style: cue(18, weight: FontWeight.w600),
                    ),
                  ),
                  CueIconButton(
                    'close',
                    tooltip: '닫기',
                    size: 18,
                    onPressed: () => Navigator.pop(c),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                '상대역 목소리',
                style: cue(13, weight: FontWeight.w600, color: CueColors.muted),
              ),
              for (final name in cast)
                row(
                  name,
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 168),
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: CueColors.ink,
                        side: BorderSide(color: CueColors.border),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(CueRadius.md),
                        ),
                        minimumSize: const Size(0, 36),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: () async {
                        final value = await _pickVoice(
                          c,
                          preview,
                          voiceFor(name),
                          _voiceExcerpt(turns, name),
                        );
                        if (c.mounted && value != null) {
                          set(() => choices[name] = value);
                        }
                      },
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              options.pack.voices[voiceFor(name)]!,
                              style: cue(14),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          Icon(
                            Icons.keyboard_arrow_down,
                            size: 18,
                            color: CueColors.muted,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              Divider(height: 20, color: CueColors.line),
              if (!recording)
                toggle('대사 자동 넘기기', automatic, (v) => set(() => automatic = v)),
              if (recording || automatic)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text('내 대사 후 대기 시간', style: cue(15)),
                      const SizedBox(height: 8),
                      SegmentedButton<int>(
                        showSelectedIcon: false,
                        style: SegmentedButton.styleFrom(
                          minimumSize: const Size(0, 48),
                          selectedBackgroundColor: CueColors.lime,
                          selectedForegroundColor: CueColors.onLime,
                          foregroundColor: CueColors.ink,
                          side: BorderSide(color: CueColors.border),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(CueRadius.md)),
                          textStyle: cue(14, weight: FontWeight.w600),
                        ),
                        segments: [
                          for (final ms in VoiceOptions.delays)
                            ButtonSegment(value: ms, label: Text(ms == 1500 ? '1.5초' : '${ms ~/ 1000}초')),
                        ],
                        selected: {delay},
                        onSelectionChanged: (v) => set(() => delay = v.single),
                      ),
                    ],
                  ),
                ),
              if (!recording) ...[
                Divider(height: 20, color: CueColors.line),
                toggle('내 대사 가리기', hideLines, (v) => set(() => hideLines = v)),
                toggle('씬 반복', loop, (v) => set(() => loop = v)),
              ],
              const SizedBox(height: 12),
              CueButton.primary(
                editing ? '적용하기' : '음성 켜기',
                onPressed: () {
                  options.choices
                    ..clear()
                    ..addAll(choices);
                  options.automatic = automatic;
                  options.delay = delay;
                  options.loop = loop;
                  Navigator.pop(c, recording ? true : hideLines);
                },
              ),
            ],
          );
        },
      ),
    );
  } finally {
    await preview.stop();
    preview.dispose();
  }
}
