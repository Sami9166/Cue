import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../data/queries.dart';
import '../../shoot/compare_clock.dart';
import '../common/widgets.dart';
import '../script/script_screen.dart' show two;
import 'common.dart';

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
    with WidgetsBindingObserver {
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

  void _cancelSelection() => setState(() {
    _selecting = false;
    _picked.clear();
  });

  void _toggle(String id) => setState(() {
    _selecting = true;
    if (_picked.remove(id)) return;
    if (_picked.length == 2) _picked.removeAt(0);
    _picked.add(id);
  });

  @override
  Widget build(BuildContext context) {
    final script = ref.watch(scriptProvider(widget.scriptId)).value;
    if (script == null)
      return const Scaffold(
        appBar: CueBar(title: ''),
        body: SizedBox.shrink(),
      );
    final i = widget.sceneIndex.clamp(0, script.scenes.length - 1);
    final scene = script.scenes[i];
    final takes =
        ref.watch(sceneTakesProvider(scene.id)).value ?? const <TakeRecord>[];
    return PopScope(
      canPop: !_selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _cancelSelection();
      },
      child: Scaffold(
        appBar: CueBar(title: '씬 ${two(i + 1)} ${scene.name}'),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(22, 16, 22, 24),
          children: [
            CueButton.primary(
              '새 테이크 촬영',
              icon: 'camera',
              onPressed: () =>
                  context.push('/script/${script.id}/shoot/$i?list=1'),
            ),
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
                  if (!_selecting && takes.length >= 2)
                    BarTextButton(
                      '비교하기',
                      onPressed: () => setState(() => _selecting = true),
                    ),
                ],
              ),
            ),
            if (takes.isEmpty)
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
                  '비교할 테이크 두 개를 선택해 주세요.',
                  style: cue(13.5, color: CueColors.muted),
                ),
              ),
            for (final t in takes) _row(t),
          ],
        ),
        bottomNavigationBar: _selecting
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
                              ? () => context.push(
                                  '/compare/${_picked[0]}/${_picked[1]}',
                                )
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
    final exists = ref.watch(videoExistsProvider(t.mediaUri)).value ?? true;
    final label = '테이크 ${two(t.takeNo)}';
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 13),
      decoration: const BoxDecoration(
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
                  onChanged: (_) => _toggle(t.id),
                  activeColor: CueColors.ink,
                  checkColor: CueColors.lime,
                  side: const BorderSide(color: CueColors.border, width: 1.5),
                  semanticLabel: '$label 선택',
                ),
              ),
            ),
          Expanded(
            child: InkWell(
              onTap: _selecting
                  ? () => _toggle(t.id)
                  : () => context.push('/take/${t.id}'),
              onLongPress: () => _toggle(t.id),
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
                            Text(
                              label,
                              style: cue(15, weight: FontWeight.w500),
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
                        const SizedBox(height: 5),
                        Text(
                          exists
                              ? (r.tally.isEmpty
                                    ? clockLabel(t.durationMs)
                                    : r.tally)
                              : [
                                  '영상 파일 없음',
                                  if (r.tally.isNotEmpty) r.tally,
                                ].join(', '),
                          style: cue(
                            13,
                            color: exists ? CueColors.muted : CueColors.error,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (!_selecting && exists)
            CueIconButton(
              'share',
              tooltip: '$label 공유',
              onPressed: () => shareVideo(context, ref, t.mediaUri),
            ),
        ],
      ),
    );
  }
}
