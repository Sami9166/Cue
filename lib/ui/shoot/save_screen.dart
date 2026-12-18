import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:video_player/video_player.dart';

import '../../app/theme.dart';
import '../../data/providers.dart';
import '../../data/queries.dart';
import '../../domain/script.dart';
import '../../media/cue_media.dart';
import '../../shoot/compare_clock.dart';
import '../../shoot/take_names.dart';
import '../../shoot/take_saver.dart';
import '../common/widgets.dart';
import '../script/script_screen.dart' show two;
import 'camera_screen.dart';
import 'common.dart';

/// 테이크 저장 (design 5.5): preview, file name, save to gallery then record.
/// Without a script it saves a free take, and can share it right away.
class SaveScreen extends ConsumerStatefulWidget {
  const SaveScreen({
    super.key,
    this.scriptId,
    this.sceneIndex = 0,
    required this.clip,
  });
  final String? scriptId;
  final int sceneIndex;
  final RecordedClip clip;
  @override
  ConsumerState<SaveScreen> createState() => _SaveScreenState();
}

class _SaveScreenState extends ConsumerState<SaveScreen> {
  final _name = TextEditingController();
  final _description = TextEditingController();
  VideoPlayerController? _video;
  Script? _script;
  int _takeNo = 1;
  bool _ready = false;
  String? _error;
  bool _saving = false;
  SavedVideo? _alreadySaved;

  Scene? get _scene =>
      _script?.scenes[widget.sceneIndex.clamp(0, _script!.scenes.length - 1)];
  bool get _free => widget.scriptId == null;

  @override
  void initState() {
    super.initState();
    _load();
    // Mixing off: the compare screen turns it on for the whole app.
    _video =
        VideoPlayerController.file(
            File(widget.clip.path),
            videoPlayerOptions: VideoPlayerOptions(mixWithOthers: false),
          )
          ..initialize()
              .then((_) {
                if (mounted) setState(() {});
              })
              .catchError((Object _) {})
          ..addListener(() {
            if (mounted) setState(() {});
          });
  }

  @override
  void dispose() {
    _video?.dispose();
    _name.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final takes = ref.read(takeRepositoryProvider);
    if (_free) {
      final now = DateTime.now();
      final today = (await takes.recentTakes(limit: 1 << 30))
          .where((t) => t.isFree && DateUtils.isSameDay(t.createdAt, now))
          .length;
      _takeNo = await takes.nextTakeNo(null);
      if (!mounted) return;
      return setState(() {
        _name.text = freeTakeName(now, today + 1);
        _ready = true;
      });
    }
    final s = await ref
        .read(scriptRepositoryProvider)
        .getScript(widget.scriptId!);
    if (s == null || !mounted) return;
    _script = s;
    _takeNo = await takes.nextTakeNo(_scene!.id);
    if (!mounted) return;
    setState(() {
      _name.text = defaultTakeName(s.title, _scene!.name, _takeNo);
      _ready = true;
    });
  }

  Future<void> _save({bool share = false}) async {
    final name = _name.text.trim();
    final err = takeNameError(name);
    if (err != null) return setState(() => _error = err);
    setState(() {
      _error = null;
      _saving = true;
    });
    final outcome =
        await TakeSaver(
          ref.read(cueMediaProvider),
          ref.read(takeRepositoryProvider),
        ).save(
          SaveRequest(
            tempPath: widget.clip.path,
            name: name,
            description: _description.text,
            scriptId: _script?.id,
            sceneId: _scene?.id,
            takeNo: _takeNo,
            durationMs: widget.clip.durationMs,
            lineIds: [
              if (_scene case final sc?)
                for (final p in _script!.paragraphsOf(sc.id))
                  if (p.picked) p.id,
            ],
          ),
          alreadySaved: _alreadySaved,
        );
    if (!mounted) return;
    switch (outcome) {
      case TakeSaved(:final take):
        _discardTemp();
        refreshData(ref);
        toast(context, '저장했어요.');
        if (share) await shareVideo(context, ref, take.mediaUri);
        if (!mounted) return;
        if (_free || widget.clip.fromList) {
          context.pop();
        } else {
          context.pushReplacement(
            '/script/${widget.scriptId}/takes/${widget.sceneIndex}',
          );
        }
      case FileSaveFailed(:final message):
        setState(() {
          _saving = false;
          _error = '$message 다시 시도해 주세요.';
        });
      case RecordSaveFailed(:final video):
        setState(() {
          _saving = false;
          _alreadySaved = video;
          _error = '영상은 갤러리에 저장됐어요. Cue에 테이크를 저장하지 못했어요.';
        });
    }
  }

  void _discardTemp() {
    try {
      File(widget.clip.path).deleteSync();
    } catch (_) {}
  }

  Future<bool> _confirmLeave() => confirmSheet(
    context,
    title: _alreadySaved != null ? '테이크를 저장하지 않고 나갈까요?' : '저장하지 않고 나갈까요?',
    body: _alreadySaved != null
        ? '지금 나가면 영상은 갤러리에만 남아요.'
        : '방금 촬영한 영상이 사라져요.',
    confirm: '나가기',
    danger: true,
  );

  Future<void> _retake() async {
    final confirmed = await confirmSheet(
      context,
      title: '다시 촬영할까요?',
      body: '방금 촬영한 영상이 삭제돼요.',
      confirm: '다시 촬영',
      danger: true,
    );
    if (!confirmed || !mounted || _saving) return;
    final range = widget.clip.range;
    final location = _free
        ? '/shoot'
        : Uri(
            path: '/script/${widget.scriptId}/shoot/${widget.sceneIndex}',
            queryParameters: {
              if (widget.clip.fromList) 'list': '1',
              if (range != null) ...{
                'start': '${range.$1}',
                'end': '${range.$2}',
              },
              'retake': '1',
            },
          ).toString();
    _discardTemp();
    context.pushReplacement(location);
  }

  @override
  Widget build(BuildContext context) {
    final v = _video;
    final ready = v != null && v.value.isInitialized;
    return Landscape(
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) async {
          if (didPop || _saving) return;
          if (await _confirmLeave()) {
            _discardTemp();
            if (context.mounted) context.pop();
          }
        },
        child: Scaffold(
          appBar: CueBar(
            title: '테이크 저장',
            sub: _free
                ? '자유 촬영'
                : _script == null
                ? null
                : '씬 ${two(widget.sceneIndex + 1)} 테이크 ${two(_takeNo)}',
            height: 52,
            onBack: () => Navigator.of(context).maybePop(),
          ),
          resizeToAvoidBottomInset: true,
          body: SafeArea(
            top: false,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // .vpanel
                Expanded(
                  child: Container(
                    color: CueColors.panel,
                    padding: const EdgeInsets.all(14),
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
                              Center(
                                child: PlayDisc(
                                  playing: ready && v.value.isPlaying,
                                ),
                              ),
                              Positioned(
                                left: 12,
                                bottom: 10,
                                child: Text(
                                  '촬영 미리보기 ${clockLabel(widget.clip.durationMs)}',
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
                ),
                // .side
                Container(
                  width: 290,
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                  decoration: const BoxDecoration(
                    border: Border(left: BorderSide(color: CueColors.line)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: SingleChildScrollView(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                '파일 이름 *',
                                style: cue(13, color: CueColors.muted),
                              ),
                              const SizedBox(height: 7),
                              TextField(
                                controller: _name,
                                enabled: !_saving && _alreadySaved == null,
                                style: cue(15),
                                decoration: cueInput(suffix: '.mp4'),
                              ),
                              if (_error != null)
                                Padding(
                                  padding: const EdgeInsets.only(top: 6),
                                  child: Text(
                                    _error!,
                                    style: cue(
                                      13,
                                      color: CueColors.error,
                                      height: 1.5,
                                    ),
                                  ),
                                ),
                              const SizedBox(height: 16),
                              Text(
                                '설명 (선택)',
                                style: cue(13, color: CueColors.muted),
                              ),
                              const SizedBox(height: 7),
                              TextField(
                                controller: _description,
                                enabled: !_saving,
                                minLines: 2,
                                maxLines: 4,
                                style: cue(15, height: 1.6),
                                decoration: cueInput(hint: '예) 마지막 대사 전에 한 박자 쉬기'),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: CueButton(
                              '다시 촬영',
                              height: 44,
                              fontSize: 14,
                              onPressed: _saving || _alreadySaved != null
                                  ? null
                                  : _retake,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: CueButton.primary(
                              _saving
                                  ? '저장 중'
                                  : _alreadySaved != null
                                  ? '테이크 다시 저장'
                                  : '저장',
                              height: 44,
                              fontSize: 14,
                              onPressed: _saving || !_ready ? null : _save,
                            ),
                          ),
                        ],
                      ),
                      if (_free) ...[
                        const SizedBox(height: 8),
                        CueButton(
                          '저장하고 보내기',
                          icon: 'share',
                          height: 44,
                          fontSize: 14,
                          kind: CueButtonKind.dark,
                          onPressed: _saving || !_ready
                              ? null
                              : () => _save(share: true),
                        ),
                      ],
                    ],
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
