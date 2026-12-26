import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../../data/providers.dart';
import '../../domain/take.dart';
import '../common/trash_screen.dart';
import '../common/widgets.dart';
import 'common.dart';

// Select all can include takes beyond the last loaded page.
final _unloadedTake = FutureProvider.autoDispose.family<Take?, String>(
  (ref, id) => ref.watch(takeRepositoryProvider).getTake(id),
);

mixin TakeSelection<T extends ConsumerStatefulWidget>
    on ConsumerState<T>, ItemSelection<T> {
  Widget takeSelectionBar(Iterable<Take> takes) {
    final ids = selectedIds;
    final pair = <Take>[];
    String? hint;
    if (ids.length == 2) {
      for (final id in ids) {
        final loaded = takes.where((t) => t.id == id).firstOrNull;
        final lookup = loaded == null ? ref.watch(_unloadedTake(id)) : null;
        final take = loaded ?? lookup?.value;
        if (take == null) {
          hint = lookup?.isLoading == true ? '불러오는 중…' : '테이크를 찾을 수 없어요.';
        } else if (ref.watch(videoExistsProvider(take.mediaUri)).value ==
            false) {
          hint = '원본 영상이 없어요.';
        } else {
          pair.add(take);
        }
      }
      if (pair.length == 2) {
        final a = pair.first, b = pair.last;
        if (a.isFree != b.isFree) {
          hint = '자유 촬영 영상끼리만 비교할 수 있어요.';
        } else if (!a.isFree && (a.sceneId == null || b.sceneId == null)) {
          hint = '먼저 씬을 연결하세요.';
        } else if (!a.isFree &&
            (a.scriptId != b.scriptId || a.sceneId != b.sceneId)) {
          hint = '같은 씬의 테이크를 고르세요.';
        }
      }
    }
    final enabled = pair.length == 2 && hint == null && !selectionBusy;
    return FootBar(
      note: hint == null
          ? null
          : Text(
              hint,
              textAlign: TextAlign.center,
              style: cue(13, color: CueColors.muted),
            ),
      children: [
        Row(
          children: [
            Expanded(flex: 2, child: deleteAction('테이크', icon: 'trash')),
            // Only two can be compared; more can only be deleted.
            if (ids.length <= 2) ...[
              const SizedBox(width: 12),
              Expanded(
                flex: 4,
                child: CueButton(
                  ids.length < 2 ? '비교하기 ${ids.length}/2' : '비교하기',
                  kind: enabled ? CueButtonKind.primary : CueButtonKind.normal,
                  onPressed: enabled ? () => _compare(pair) : null,
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }

  Future<void> _compare(List<Take> pair) async {
    var ready = false;
    await runSelectionAction(() async {
      for (final take in pair) {
        final missing = await videoMissing(ref, take.mediaUri);
        if (!mounted) return;
        if (missing) {
          toast(context, '원본 영상이 없어요.');
          return;
        }
      }
      ready = true;
    });
    if (!mounted || !ready || !selecting) return;
    cancelSelection();
    context.push(
      '/compare/${Uri.encodeComponent(pair.first.id)}/${Uri.encodeComponent(pair.last.id)}',
    );
  }
}
