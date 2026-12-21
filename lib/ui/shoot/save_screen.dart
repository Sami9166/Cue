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

enum _Prep { loading, ready, failed }

class _SaveScreenState extends ConsumerState<SaveScreen> {
  final _name = TextEditingController();
  final _description = TextEditingController();
  VideoPlayerController? _video;
  bool _previewFailed = false;
  Script? _script;
  int _takeNo = 1;
  _Prep _prep = _Prep.loading;

  /// The last name this screen filled in; a different one was typed by the user.
  String _autoName = '';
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
              .catchError((Object _) {
                if (mounted) setState(() => _previewFailed = true);
              })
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

  /// Fills the name unless the user already typed their own.
  void _suggest(String name) {
    if (_name.text.trim().isEmpty || _name.text == _autoName) {
      _name.text = name;
      _autoName = name;
    }
  }

  /// Reads what the take record needs. On failure the video can still go to
  /// the gallery under a name that needs no database.
  Future<void> _load() async {
    if (_prep != _Prep.loading) setState(() => _prep = _Prep.loading);
    final takes = ref.read(takeRepositoryProvider);
    try {
      if (_free) {
        final now = DateTime.now();
        final day = DateTime(now.year, now.month, now.day);
        final today = await takes.countFreeTakes(
          day,
          DateTime(day.year, day.month, day.day + 1),
        );
        final no = await takes.nextTakeNo(null);
        if (!mounted) return;
        return setState(() {
          _takeNo = no;
          _suggest(freeTakeName(now, today + 1));
          _prep = _Prep.ready;
        });
      }
      final s = await ref
          .read(scriptRepositoryProvider)
          .getScript(widget.scriptId!);
      if (s == null || s.scenes.isEmpty) throw StateError('no scene');
      _script = s;
      final no = await takes.nextTakeNo(_scene!.id);
      if (!mounted) return;
      setState(() {
        _takeNo = no;
        _suggest(defaultTakeName(s.title, _scene!.name, no));
        _prep = _Prep.ready;
      });
    } catch (_) {
      if (!mounted) return;
      final t = DateTime.now();
      String two(int n) => n.toString().padLeft(2, '0');
      setState(() {
        _script = null;
        _suggest(
          'Cue_${t.year}${two(t.month)}${two(t.day)}_${two(t.hour)}${two(t.minute)}${two(t.second)}',
        );
        _prep = _Prep.failed;
      });
    }
  }

  /// Gallery only: no Cue record, used when the take info could not be read.
  Future<void> _saveToGallery() async {
    if (_saving) return;
    final name = _name.text.trim();
    final err = takeNameError(name);
    if (err != null) return setState(() => _error = err);
    setState(() {
      _error = null;
      _saving = true;
    });
    try {
      if (_alreadySaved == null) {
        await ref.read(cueMediaProvider).saveVideo(widget.clip.path, name);
      }
      if (!mounted) return;
      _discardTemp();
      toast(context, '갤러리에만 저장했어요.');
      context.pop();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e is MediaException ? e.message : '갤러리에 저장하지 못했어요.';
      });
    }
  }

  Future<void> _save({bool share = false}) async {
    if (_saving) return;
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
        if (_free || share) toast(context, '저장했어요.');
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
          _error = message;
        });
      case RecordSaveFailed(:final video):
        setState(() {
          _saving = false;
          _alreadySaved = video;
          _error = '갤러리에 저장했어요. 테이크에는 추가하지 못했어요.';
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
    body: _alreadySaved != null ? '영상은 갤러리에만 남아요.' : '방금 찍은 영상은 영구 삭제돼요.',
    confirm: '나가기',
    danger: true,
  );

  Future<void> _retake() async {
    final confirmed = await confirmSheet(
      context,
      title: '다시 촬영할까요?',
      body: '방금 찍은 영상은 영구 삭제돼요.',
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
            },
          ).toString();
    _discardTemp();
    context.pushReplacement(location);
  }

  @override
  Widget build(BuildContext context) {
    final v = _video;
    final ready = v != null && v.value.isInitialized;
    final portrait = MediaQuery.orientationOf(context) == Orientation.portrait;
    return Landscape(
      allowPortrait: true,
      showBars: true,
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
            child: LayoutBuilder(builder: (context, bounds) => Flex(
              direction: portrait ? Axis.vertical : Axis.horizontal,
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
                              if (_previewFailed)
                                Center(
                                  child: Padding(
                                    padding: const EdgeInsets.all(16),
                                    child: Text(
                                      '미리보기 없이도 영상을 저장할 수 있어요.',
                                      textAlign: TextAlign.center,
                                      style: cue(
                                        14,
                                        color: const Color(0xFFA8B19F),
                                      ),
                                    ),
                                  ),
                                )
                              else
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
                SizedBox(
                  width: portrait ? null : 290,
                  height: portrait ? bounds.maxHeight * .55 : null,
                  child: Container(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                  decoration: BoxDecoration(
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
                              if (_prep == _Prep.failed) ...[
                                Text(
                                  '촬영 정보를 불러오지 못했어요.',
                                  style: cue(14, weight: FontWeight.w600),
                                ),
                                if (File(widget.clip.path).existsSync())
                                  Text(
                                    '영상은 임시로 보관 중이에요.',
                                    style: cue(13, color: CueColors.muted),
                                  ),
                                const SizedBox(height: 14),
                              ],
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
                                decoration: cueInput(
                                  hint: '예) 마지막 대사 전에 한 박자 쉬기',
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      if (_prep == _Prep.failed)
                        Row(
                          children: [
                            Expanded(
                              child: CueButton(
                                '갤러리에만 저장',
                                height: 44,
                                fontSize: 14,
                                onPressed: _saving ? null : _saveToGallery,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: CueButton.primary(
                                _saving ? '저장 중' : '다시 시도',
                                height: 44,
                                fontSize: 14,
                                onPressed: _saving ? null : _load,
                              ),
                            ),
                          ],
                        )
                      else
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
                                onPressed: _saving || _prep != _Prep.ready
                                    ? null
                                    : _save,
                              ),
                            ),
                          ],
                        ),
                      if (_free && _prep != _Prep.failed) ...[
                        const SizedBox(height: 8),
                        CueButton(
                          '저장하고 보내기',
                          icon: 'share',
                          height: 44,
                          fontSize: 14,
                          kind: CueButtonKind.dark,
                          onPressed: _saving || _prep != _Prep.ready
                              ? null
                              : () => _save(share: true),
                        ),
                      ],
                    ],
                  ),
                  ),
                ),
              ],
            )),
          ),
        ),
      ),
    );
  }
}
