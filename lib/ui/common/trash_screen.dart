import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../data/providers.dart';
import '../../data/queries.dart';
import '../../data/trash.dart';
import '../../domain/schedule.dart' show hhmm;
import '../../schedule/dday_reminders.dart';
import 'widgets.dart';

Future<bool> confirmTrashMove(
  BuildContext context,
  TrashKind kind, {
  String? details,
}) {
  final object = switch (kind) {
    TrashKind.script => '대본을',
    TrashKind.take => '테이크를',
    TrashKind.memo || TrashKind.takeNote => '메모를',
    TrashKind.event => '일정을',
    TrashKind.todo => '할 일을',
  };
  return confirmSheet(
    context,
    title: '$object 휴지통으로 옮길까요?',
    body:
        details ??
        (kind == TrashKind.take ? '영상 메모도 함께 옮겨요.\n영상은 갤러리에 남아요.' : ''),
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

mixin DeleteSelection<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  final _targets = <TrashTarget>{};
  bool _deleting = false;
  bool _busy = false;
  bool get deleting => _deleting;
  bool markedForDelete(TrashKind kind, String id) =>
      _targets.contains((kind, id));

  void cancelDelete() {
    if (!_busy) setState(_clearSelection);
  }

  void _clearSelection() {
    _targets.clear();
    _deleting = false;
  }

  Widget deleteButton(String label) => CueIconButton(
    'trash',
    tooltip: '$label 삭제',
    onPressed: () {
      FocusScope.of(context).unfocus();
      setState(() => _deleting = true);
    },
  );

  Widget deleteRow(TrashKind kind, String id, Widget child) {
    if (!deleting) return child;
    final key = (kind, id);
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
              activeColor: CueColors.ink,
              checkColor: CueColors.lime,
            ),
          ],
        ),
      ),
    );
  }

  Widget deleteBar(String label, {String? details}) => FootBar(
    children: [
      CueButton('취소', onPressed: _busy ? null : cancelDelete),
      CueButton(
        '삭제',
        kind: CueButtonKind.destructive,
        onPressed: _busy || _targets.isEmpty
            ? null
            : () => _move(label, details),
      ),
    ],
  );

  Future<void> _move(String label, String? details) async {
    final targets = Set.of(_targets);
    if (!await confirmSheet(
          context,
          title: '$label ${targets.length}개를 휴지통으로 옮길까요?',
          body:
              details ??
              (targets.first.$1 == TrashKind.take
                  ? '영상 메모도 함께 옮겨요.\n영상은 갤러리에 남아요.'
                  : ''),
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
  late Future<List<TrashEntry>> _entries = ref.read(trashProvider).list();
  bool _busy = false;

  void _reload() => setState(() => _entries = ref.read(trashProvider).list());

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
          _entries = ref.read(trashProvider).list();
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
  Widget build(BuildContext context) => FutureBuilder<List<TrashEntry>>(
    future: _entries,
    builder: (context, snapshot) {
      final entries = snapshot.data;
      final loading = snapshot.connectionState != ConnectionState.done;
      return Scaffold(
        appBar: CueBar(
          title: '휴지통',
          onBack: () => Navigator.of(context).pop(),
          actions: [
            if (entries != null && entries.isNotEmpty)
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

  Widget _body(AsyncSnapshot<List<TrashEntry>> snapshot, bool loading) {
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
    if (entries.isEmpty) {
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
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      itemCount: entries.length + 1,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (_, i) {
        if (i == 0) return const _TrashNotice('삭제한 항목은 7일간 보관해요.');
        final entry = entries[i - 1];
        return _TrashTile(
          entry: entry,
          onRestore: _busy || loading ? null : () => _restore(entry),
        );
      },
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
      TrashKind.event => 'calendar',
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
