import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../data/providers.dart';
import '../../data/queries.dart';
import '../../data/trash.dart';
import '../../domain/schedule.dart' show hhmm;
import '../../schedule/dday_reminders.dart';
import 'coach_marks.dart';
import 'paged_list.dart';
import '../../data/list_pages.dart';
import 'widgets.dart';

const _takeTrashNotice = '메모도 함께 옮겨요.\n영상은 갤러리에 남아요.';

Future<bool> confirmTrashMove(
  BuildContext context,
  TrashKind kind, {
  String? details,
}) {
  final object = switch (kind) {
    TrashKind.script => '대본을',
    TrashKind.take => '테이크를',
    TrashKind.memo || TrashKind.takeNote => '메모를',
    TrashKind.event || TrashKind.phoneEvent => '일정을',
    TrashKind.todo => '할 일을',
  };
  return confirmSheet(
    context,
    title: '$object 휴지통으로 옮길까요?',
    body: details ?? (kind == TrashKind.take ? _takeTrashNotice : ''),
    confirm: '옮기기',
    danger: true,
  );
}

Future<bool> moveToTrash(
  BuildContext context,
  WidgetRef ref,
  TrashKind kind,
  String id, {
  String? details,
}) async {
  if (!await confirmTrashMove(context, kind, details: details) ||
      !context.mounted) {
    return false;
  }
  try {
    await ref.read(trashProvider).move(kind, id);
    if (!context.mounted) return false;
    refreshData(ref);
    toast(context, '휴지통으로 옮겼어요.');
    return true;
  } catch (_) {
    if (context.mounted) toast(context, '휴지통으로 옮기지 못했어요.');
    return false;
  }
}

mixin ItemSelection<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  final selectionCoach = CoachTargets();
  final _targets = <TrashTarget>{};
  int? _total;
  bool _selecting = false;
  bool _busy = false;
  Iterable<String> get selectedIds => _targets.map((target) => target.$2);
  bool get selectionBusy => _busy;

  Future<void> runSelectionAction(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool get selecting => _selecting;

  /// The list under selection. Screens with their own controller override it.
  final _listScroll = ScrollController();
  ScrollController get listScroll => _listScroll;
  final _controls = GlobalKey();
  double _controlsHeight = 0;

  @override
  void dispose() {
    _listScroll.dispose();
    super.dispose();
  }

  /// Controls at the top of the list, gone while selecting.
  Widget hideWhileSelecting(Widget child) =>
      SizedBox(key: _controls, child: selecting ? null : child);

  /// Keeps the rows where they are when [hideWhileSelecting] comes and goes.
  void _setSelecting(bool on) {
    if (_selecting == on) return;
    _selecting = on;
    if (!listScroll.hasClients) return;
    final at = listScroll.offset;
    if (on) {
      // Scrolled well past, the controls are not laid out and nothing moves.
      _controlsHeight = _controls.currentContext?.size?.height ?? 0;
      if (at > 0) listScroll.jumpTo(max(0, at - _controlsHeight));
    } else if (at > 0 && _controls.currentContext != null) {
      listScroll.jumpTo(at + _controlsHeight);
    }
  }

  bool isSelected(TrashKind kind, String id) => _targets.contains((kind, id));

  void cancelSelection() {
    if (!_busy) setState(_clearSelection);
  }

  void _clearSelection() {
    _targets.clear();
    _setSelecting(false);
    _total = null;
  }

  void startSelection() {
    FocusScope.of(context).unfocus();
    setState(() => _setSelecting(true));
  }

  Widget listControl(Widget child) => IgnorePointer(
    ignoring: selecting,
    child: Opacity(opacity: selecting ? 0.38 : 1, child: child),
  );

  Widget selectionHeader(
    Future<Iterable<TrashTarget>> Function() allItems, {
    int? total,
  }) {
    final all = _targets.isNotEmpty && _targets.length == (total ?? _total);
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 10, 14, 14),
      child: Row(
        children: [
          CueIconButton(
            'close',
            tooltip: '선택 취소',
            onPressed: _busy ? null : cancelSelection,
          ),
          Expanded(
            child: Text(
              '${_targets.length}개 선택',
              style: cue(19, weight: FontWeight.w700),
            ),
          ),
          TextButton(
            onPressed: _busy
                ? null
                : () {
                    if (all) {
                      setState(_targets.clear);
                      return;
                    }
                    runSelectionAction(() async {
                      try {
                        final items = await allItems();
                        if (!mounted) return;
                        _targets
                          ..clear()
                          ..addAll(items);
                        _total = _targets.length;
                      } catch (_) {
                        if (mounted) toast(context, '목록을 불러오지 못했어요.');
                      }
                    });
                  },
            child: Text(
              all ? '전체 해제' : '전체 선택',
              style: cue(14, weight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }

  Widget selectionRow(
    TrashKind kind,
    String id,
    Widget child, {
    bool first = false,
  }) {
    final key = (kind, id);
    if (!selecting) {
      return GestureDetector(
        key: first
            ? selectionCoach[kind == TrashKind.take
                  ? CoachPoint.selectTakes
                  : CoachPoint.selectItems]
            : null,
        behavior: HitTestBehavior.opaque,
        onLongPress: () {
          FocusScope.of(context).unfocus();
          setState(() {
            _setSelecting(true);
            _targets.add(key);
          });
        },
        child: child,
      );
    }
    void toggle() => setState(() {
      if (!_targets.remove(key)) _targets.add(key);
    });
    return MergeSemantics(
      child: InkWell(
        onTap: _busy ? null : toggle,
        child: Row(
          children: [
            Expanded(child: IgnorePointer(child: child)),
            Checkbox(
              value: _targets.contains(key),
              onChanged: _busy ? null : (_) => toggle(),
              shape: const CircleBorder(),
              activeColor: CueColors.lime,
              checkColor: CueColors.onLime,
            ),
          ],
        ),
      ),
    );
  }

  Widget deleteAction(String label, {String? details, String? icon}) =>
      CueButton(
        '삭제',
        icon: icon,
        kind: CueButtonKind.destructive,
        onPressed: _busy || _targets.isEmpty
            ? null
            : () => _move(label, details),
      );

  Future<void> _move(String label, String? details) async {
    final targets = Set.of(_targets);
    if (!await confirmSheet(
          context,
          title: '$label ${targets.length}개를 휴지통으로 옮길까요?',
          body:
              details ??
              (targets.first.$1 == TrashKind.take ? _takeTrashNotice : ''),
          confirm: '옮기기',
          danger: true,
        ) ||
        !mounted) {
      return;
    }
    setState(() => _busy = true);
    try {
      await ref.read(trashProvider).moveAll(targets);
      if (!mounted) return;
      refreshData(ref);
      setState(_clearSelection);
      toast(context, '휴지통으로 옮겼어요.');
    } catch (_) {
      if (mounted) toast(context, '휴지통으로 옮기지 못했어요.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}

class TrashScreen extends ConsumerStatefulWidget {
  const TrashScreen({super.key});

  @override
  ConsumerState<TrashScreen> createState() => _TrashScreenState();
}

class _TrashScreenState extends ConsumerState<TrashScreen> {
  late Future<int> _entries = ref.read(trashProvider).count();
  bool _busy = false;

  void _reload() => setState(() => _entries = ref.read(trashProvider).count());

  Future<void> _change(
    Future<void> Function() action, {
    required String failure,
  }) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      if (mounted) refreshData(ref);
    } catch (_) {
      if (mounted) toast(context, failure);
    } finally {
      if (mounted) {
        setState(() {
          _entries = ref.read(trashProvider).count();
          _busy = false;
        });
      }
    }
  }

  Future<void> _restore(TrashEntry entry) => _change(() async {
    final restored = await ref.read(trashProvider).restore(entry);
    if (!mounted) return;
    if (!restored) {
      toast(
        context,
        entry.expires.isAfter(DateTime.now())
            ? '복원할 항목을 찾을 수 없어요.'
            : '복원 기한이 지났어요.',
      );
    } else if (entry.kind == TrashKind.event) {
      final warning = await ref
          .read(ddayRemindersProvider)
          .sync(ref.read(scheduleRepositoryProvider));
      if (warning != null && mounted) {
        toast(context, '일정은 복원했지만 알림을 다시 설정하지 못했어요.');
      }
    }
  }, failure: '복원하지 못했어요.');

  Future<void> _empty() async {
    if (!await confirmSheet(
          context,
          title: '휴지통을 비울까요?',
          body: '비운 뒤에는 복원할 수 없어요.\n갤러리 영상과 기기 캘린더 일정은 남아요.',
          confirm: '영구 삭제',
          danger: true,
        ) ||
        !mounted) {
      return;
    }
    await _change(ref.read(trashProvider).empty, failure: '휴지통을 비우지 못했어요.');
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<int>(
    future: _entries,
    builder: (context, snapshot) {
      final entries = snapshot.data;
      final loading = snapshot.connectionState != ConnectionState.done;
      return Scaffold(
        appBar: CueBar(
          title: '휴지통',
          onBack: () => Navigator.of(context).pop(),
          actions: [
            if (entries != null && entries > 0)
              TextButton(
                onPressed: _busy || loading ? null : _empty,
                style: TextButton.styleFrom(foregroundColor: CueColors.error),
                child: const Text('비우기'),
              ),
          ],
        ),
        body: SafeArea(top: false, child: _body(snapshot, loading)),
      );
    },
  );

  Widget _body(AsyncSnapshot<int> snapshot, bool loading) {
    if (snapshot.hasError && !loading) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('휴지통을 불러오지 못했어요.', style: cue(15)),
            const SizedBox(height: 12),
            CueButton('다시 시도', onPressed: _reload),
          ],
        ),
      );
    }
    final entries = snapshot.data;
    if (entries == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (entries == 0) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CueIcon('trash', size: 32, color: CueColors.muted),
              const SizedBox(height: 12),
              Text('휴지통이 비어 있어요.', style: cue(17, weight: FontWeight.w600)),
            ],
          ),
        ),
      );
    }
    final trash = ref.read(trashProvider);
    return PagedList<TrashEntry>(
      revision: _entries,
      count: entries,
      load: (offset) => trash.list(limit: pageSize, offset: offset),
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      header: const [_TrashNotice('삭제한 항목은 7일간 보관해요.')],
      row: (entry, _) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: _TrashTile(
          entry: entry,
          onRestore: _busy || loading ? null : () => _restore(entry),
        ),
      ),
    );
  }
}

class _TrashNotice extends StatelessWidget {
  const _TrashNotice(this.message);

  final String message;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    decoration: BoxDecoration(
      color: CueColors.field,
      borderRadius: BorderRadius.circular(CueRadius.md),
    ),
    child: Text(message, style: cue(13, color: CueColors.muted, height: 1.5)),
  );
}

class _TrashTile extends StatelessWidget {
  const _TrashTile({required this.entry, required this.onRestore});

  final TrashEntry entry;
  final VoidCallback? onRestore;

  @override
  Widget build(BuildContext context) {
    final icon = switch (entry.kind) {
      TrashKind.script => 'book',
      TrashKind.take => 'play',
      TrashKind.memo || TrashKind.takeNote => 'comment',
      TrashKind.event || TrashKind.phoneEvent => 'calendar',
      TrashKind.todo => 'check',
    };
    final expires = entry.expires;
    final time = hhmm(expires.hour * 60 + expires.minute);
    return Material(
      color: CueColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(CueRadius.lg),
        side: BorderSide(color: CueColors.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(CueRadius.lg),
          side: BorderSide(color: CueColors.line),
        ),
        tileColor: Colors.transparent,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        leading: CueIcon(icon, size: 21, color: CueColors.muted),
        title: Text(
          entry.title.trim().isEmpty ? entry.kind.label : entry.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: cue(15, weight: FontWeight.w600),
        ),
        subtitle: Text(
          '${entry.kind.label}\n${expires.month}월 ${expires.day}일 $time까지',
          style: cue(13, color: CueColors.muted, height: 1.45),
        ),
        trailing: TextButton(
          onPressed: onRestore,
          style: TextButton.styleFrom(foregroundColor: CueColors.deepGreen),
          child: const Text('복원'),
        ),
      ),
    );
  }
}
