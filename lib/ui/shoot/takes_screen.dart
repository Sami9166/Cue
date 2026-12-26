import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../data/list_pages.dart';
import '../../data/records_page.dart';
import '../common/paged_list.dart';
import '../../data/trash.dart';
import '../common/widgets.dart';
import '../common/coach_marks.dart';
import 'take_selection.dart';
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
    with
        WidgetsBindingObserver,
        ItemSelection<TakesScreen>,
        TakeSelection<TakesScreen> {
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

  bool _importing = false;

  @override
  Widget build(BuildContext context) {
    final provider = sceneInfoProvider((widget.scriptId, widget.sceneIndex));
    final state = ref.watch(provider);
    final scene = state.value;
    if (scene == null) {
      return Scaffold(
        appBar: const CueBar(title: ''),
        body: Center(
          child:
              asyncNotice(state, () => ref.invalidate(provider)) ??
              (state.isLoading
                  ? const CircularProgressIndicator()
                  : const Text('씬을 찾을 수 없어요.')),
        ),
      );
    }
    final i = scene.index;
    final store = ref.watch(recordsPageStoreProvider);
    final revision = ref.watch(listsProvider);
    return CoachMarks(
      targets: selectionCoach,
      guide: !selecting && scene.takes > 0 ? CoachGuide.takes : null,
      onBack: selecting ? cancelSelection : null,
      child: Scaffold(
        appBar: selecting
            ? PreferredSize(
                preferredSize: const Size.fromHeight(72),
                child: SafeArea(
                  bottom: false,
                  child: selectionHeader(
                    () async =>
                        (await store.sceneIds(scene.id))
                            .map((id) => (TrashKind.take, id)),
                    total: scene.takes,
                  ),
                ),
              )
            : CueBar(
                title: '씬 ${two(i + 1)} ${scene.name}',
                height: 72,
                actions: [
                  if (scene.takes > 0)
                    BarTextButton('선택', onPressed: startSelection),
                ],
              ),
        body: PagedList<TakeListEntry>(
          controller: listScroll,
          revision: (revision, scene.id),
          count: scene.takes,
          load: (offset) => store.sceneTakes(scene.id, offset),
          row: (t, index) => selectionRow(
            TrashKind.take,
            t.take.id,
            Consumer(builder: (_, ref, _) => _row(t, ref)),
            first: index == 0,
          ),
          padding: const EdgeInsets.fromLTRB(22, 16, 22, 24),
          header: [
            hideWhileSelecting(
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  CueButton.primary(
                    '새 테이크 촬영',
                    icon: 'camera',
                    onPressed: () => context.push(
                      '/script/${widget.scriptId}/shoot/$i?list=1',
                    ),
                  ),
                  const SizedBox(height: 8),
                  CueButton(
                    '갤러리에서 올리기',
                    icon: 'plus',
                    onPressed: _importing
                        ? null
                        : () async {
                            setState(() => _importing = true);
                            try {
                              await importGalleryTake(
                                context,
                                ref,
                                scriptId: widget.scriptId,
                                sceneId: scene.id,
                              );
                            } finally {
                              if (mounted) setState(() => _importing = false);
                            }
                          },
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 20, bottom: 2),
              child: Text(
                '테이크 ${scene.takes}',
                style: cue(15, weight: FontWeight.w600),
              ),
            ),
            if (scene.takes == 0)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Text(
                  '아직 테이크가 없어요.',
                  style: cue(13.5, color: CueColors.muted, height: 1.8),
                ),
              ),
          ],
        ),
        bottomNavigationBar: selecting ? takeSelectionBar(const []) : null,
      ),
    );
  }

  // .take-item
  Widget _row(TakeListEntry r, WidgetRef ref) {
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
          Expanded(
            child: InkWell(
              onTap: () => context.push('/take/${t.id}'),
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
          if (selecting && exists) const SizedBox(width: 48),
          if (!selecting && exists)
            CueIconButton(
              'share',
              tooltip: '$label 공유',
              onPressed: () => shareVideo(context, ref, t.mediaUri),
            ),
          if (!selecting)
            CueIconButton(
              'more',
              tooltip: '더보기',
              onPressed: () => showTakeMenu(context, ref, r.take),
            ),
        ],
      ),
    );
  }
}
