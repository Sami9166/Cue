import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../data/queries.dart';
import '../../data/trash.dart';
import '../common/widgets.dart';
import '../common/trash_screen.dart';
import 'import_gallery_take.dart';
import '../script/script_screen.dart' show two;
import 'common.dart';
import 'take_menu.dart';

/// Scene takes, with a visible entry to select two for comparison.
class TakesScreen extends ConsumerStatefulWidget {
  const TakesScreen({
    super.key,
    required this.scriptId,
    required this.sceneIndex,
  });
  final String scriptId;
  final int sceneIndex;
  @override
  ConsumerState<TakesScreen> createState() => _TakesScreenState();
}

class _TakesScreenState extends ConsumerState<TakesScreen>
    with WidgetsBindingObserver, DeleteSelection<TakesScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // The user may have deleted videos in the gallery app meanwhile.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) ref.invalidate(videoExistsProvider);
  }

  final _picked = <String>[];
  bool _selecting = false;
  bool _importing = false;

  void _cancelSelection() => setState(() {
    _selecting = false;
    _picked.clear();
  });

  void _toggle(String id, {bool missing = false}) => setState(() {
    _selecting = true;
    if (_picked.remove(id) || missing) return;
    if (_picked.length == 2) _picked.removeAt(0);
    _picked.add(id);
  });

  Future<void> _compare(List<TakeRecord> takes) async {
    final picked = [..._picked];
    final uris = {for (final r in takes) r.take.id: r.take.mediaUri};
    final gone = [
      for (final id in picked)
        if (uris[id] == null || await videoMissing(ref, uris[id]!)) id,
    ];
    if (!mounted) return;
    if (gone.isNotEmpty) {
      setState(() => _picked.removeWhere(gone.contains));
      return toast(context, '영상 파일이 없는 테이크가 있어요.');
    }
    context.push('/compare/${picked[0]}/${picked[1]}');
  }

  @override
  Widget build(BuildContext context) {
    final scriptState = ref.watch(scriptProvider(widget.scriptId));
    final script = scriptState.value;
    if (script == null)
      return Scaffold(
        appBar: const CueBar(title: ''),
        body:
            asyncNotice(
              scriptState,
              () => ref.invalidate(scriptProvider(widget.scriptId)),
            ) ??
            const SizedBox.shrink(),
      );
    final i = widget.sceneIndex.clamp(0, script.scenes.length - 1);
    final scene = script.scenes[i];
    final takeState = ref.watch(sceneTakesProvider(scene.id));
    final takes = takeState.value ?? const <TakeRecord>[];
    // A video deleted meanwhile leaves the comparison.
    final gone = {
      for (final r in takes)
        if (ref.watch(videoExistsProvider(r.take.mediaUri)).value == false)
          r.take.id,
    };
    if (_picked.any(gone.contains)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _picked.removeWhere(gone.contains));
      });
    }
    final notice = asyncNotice(
      takeState,
      () => ref.invalidate(sceneTakesProvider(scene.id)),
    );
    return PopScope(
      canPop: !_selecting && !deleting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) deleting ? cancelDelete() : _cancelSelection();
      },
      child: Scaffold(
        appBar: CueBar(
          title: deleting ? '테이크 선택' : '씬 ${two(i + 1)} ${scene.name}',
          onBack: deleting ? cancelDelete : _selecting ? _cancelSelection : null,
          actions: [if (!deleting && !_selecting && takes.isNotEmpty) deleteButton('테이크')],
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(22, 16, 22, 24),
          children: [
            if (!deleting) CueButton.primary(
              '새 테이크 촬영',
              icon: 'camera',
              onPressed: () =>
                  context.push('/script/${script.id}/shoot/$i?list=1'),
            ),
            if (!deleting && !_selecting) ...[
              const SizedBox(height: 8),
              CueButton('갤러리에서 올리기', icon: 'plus', onPressed: _importing ? null : () async {
                setState(() => _importing = true);
                try {
                  await importGalleryTake(context, ref, scriptId: script.id, sceneId: scene.id);
                } finally {
                  if (mounted) setState(() => _importing = false);
                }
              }),
            ],
            // .compare-bar
            Padding(
              padding: const EdgeInsets.only(top: 20, bottom: 2),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '테이크 ${takes.length}',
                      style: cue(15, weight: FontWeight.w600),
                    ),
                  ),
                  if (_selecting)
                    Text(
                      '${_picked.length}개 선택',
                      style: cue(13.5, color: CueColors.muted),
                    ),
                  if (!deleting && !_selecting && takes.length - gone.length >= 2)
                    BarTextButton(
                      '비교하기',
                      onPressed: () => setState(() => _selecting = true),
                    ),
                ],
              ),
            ),
            if (notice != null)
              notice
            else if (takes.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Text(
                  '아직 테이크가 없어요.',
                  style: cue(13.5, color: CueColors.muted, height: 1.8),
                ),
              ),
            if (_selecting)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Text(
                  '비교할 테이크 두 개를 고르세요.',
                  style: cue(13.5, color: CueColors.muted),
                ),
              ),
            for (final t in takes) deleteRow(TrashKind.take, t.take.id, _row(t)),
          ],
        ),
        bottomNavigationBar: deleting ? deleteBar('테이크') : _selecting
            ? FootBar(
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: CueButton('취소', onPressed: _cancelSelection),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: CueButton(
                          '비교하기',
                          kind: CueButtonKind.dark,
                          onPressed: _picked.length == 2
                              ? () => _compare(takes)
                              : null,
                        ),
                      ),
                    ],
                  ),
                ],
              )
            : null,
      ),
    );
  }

  // .take-item
  Widget _row(TakeRecord r) {
    final t = r.take;
    final exists = ref.watch(videoExistsProvider(t.mediaUri)).value != false;
    final label = r.title;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 13),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: CueColors.line)),
      ),
      child: Row(
        children: [
          if (_selecting)
            Padding(
              padding: const EdgeInsets.only(right: 10),
              child: SizedBox(
                width: 22,
                height: 22,
                child: Checkbox(
                  value: _picked.contains(t.id),
                  onChanged: exists ? (_) => _toggle(t.id) : null,
                  activeColor: CueColors.ink,
                  checkColor: CueColors.lime,
                  side: BorderSide(color: CueColors.border, width: 1.5),
                  semanticLabel: '$label 선택',
                ),
              ),
            ),
          Expanded(
            child: InkWell(
              onTap: _selecting
                  ? () => _toggle(t.id, missing: !exists)
                  : () => context.push('/take/${t.id}'),
              onLongPress: () => _toggle(t.id, missing: !exists),
              child: Row(
                children: [
                  TakeThumb(t.durationMs),
                  const SizedBox(width: 13),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                label,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: cue(15, weight: FontWeight.w500),
                              ),
                            ),
                            if (t.isBest) ...[
                              const SizedBox(width: 5),
                              const CueIcon('star', size: 15, filled: true),
                            ],
                          ],
                        ),
                        if (t.description.isNotEmpty) ...[
                          const SizedBox(height: 5),
                          Text(
                            t.description,
                            style: cue(14, height: 1.5),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                        if (!exists || r.tally.isNotEmpty) ...[
                          const SizedBox(height: 5),
                          Text(
                            [
                              if (!exists) '영상 파일 없음',
                              if (r.tally.isNotEmpty) r.tally,
                            ].join(', '),
                            style: cue(
                              13,
                              color: exists ? CueColors.muted : CueColors.error,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (!deleting && !_selecting && exists)
            CueIconButton(
              'share',
              tooltip: '$label 공유',
              onPressed: () => shareVideo(context, ref, t.mediaUri),
            ),
          if (!deleting && !_selecting)
            CueIconButton('more', tooltip: '더보기', onPressed: () => showTakeMenu(context, ref, r.take)),
        ],
      ),
    );
  }
}
