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
        } else {
          final status = ref.watch(videoAvailabilityProvider(take.mediaUri)).value;
          if (status == VideoAvailability.available) {
            pair.add(take);
          } else {
            hint = status?.label ?? '영상 확인 중…';
          }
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
        final status = await recheckVideoAvailability(ref, take.mediaUri);
        if (!mounted) return;
        if (status != VideoAvailability.available) {
          toast(context, status.label);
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
