import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/theme.dart';
import '../../data/providers.dart';
import '../../domain/annotation.dart';
import '../common/widgets.dart';
import 'camera_screen.dart';

/// Displays selected notes before initializing the camera.
class ShootEntry extends ConsumerStatefulWidget {
  const ShootEntry({
    super.key,
    required this.scriptId,
    required this.sceneIndex,
    this.fromList = false,
    this.range,
    this.retake = false,
  });

  final String scriptId;
  final int sceneIndex;
  final bool fromList;
  final (int, int)? range;
  final bool retake;

  @override
  ConsumerState<ShootEntry> createState() => _ShootEntryState();
}

class _ShootEntryState extends ConsumerState<ShootEntry> {
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _prepare());
  }

  Future<void> _prepare() async {
    if (widget.retake) {
      if (mounted) setState(() => _ready = true);
      return;
    }
    SharedPreferences? prefs;
    String? key;
    String? signature;
    List<Memo> selected = [];
    try {
      final script = await ref.read(scriptRepositoryProvider).getScript(widget.scriptId);
      if (script != null && script.scenes.isNotEmpty) {
        final scene = script.scenes[widget.sceneIndex.clamp(0, script.scenes.length - 1)];
        final paragraphs = script.paragraphsOf(scene.id);
        final range = widget.range;
        final validRange = range != null && range.$1 >= 0 &&
            range.$1 <= range.$2 && range.$2 < paragraphs.length;
        final order = <String, int>{
          for (var i = 0; i < paragraphs.length; i++)
            if (!validRange || (i >= range.$1 && i <= range.$2))
              paragraphs[i].id: i,
        };
        final memos = await ref.read(annotationRepositoryProvider).memosFor(widget.scriptId);
        selected = memos.where((m) => m.remindBeforeShoot && order.containsKey(m.paragraphId)).toList()
          ..sort((a, b) {
            final index = order[a.paragraphId]!.compareTo(order[b.paragraphId]!);
            return index != 0 ? index : a.start.compareTo(b.start);
          });
        final now = DateTime.now();
        key = 'shoot.reminders.${script.id}.${scene.id}.${range?.$1 ?? -1}.${range?.$2 ?? -1}';
        signature = '${now.year}-${now.month}-${now.day}|' +
            selected.map((m) => '${m.id}:${m.updatedAt.microsecondsSinceEpoch}').join(',');
        prefs = await SharedPreferences.getInstance();
        if (prefs.getString(key) == signature) selected = [];
      }
    } catch (_) {
      // A failed preference read must not prevent entering the camera.
    }
    if (!mounted) return;
    if (selected.isNotEmpty) {
      final proceed = await showCueSheet<bool>(context, (sheetContext) {
        var expanded = false;
        return StatefulBuilder(builder: (context, update) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetTitle('촬영 전 메모'),
            for (final memo in expanded ? selected : selected.take(3)) ...[
              Text('“${memo.quote}”', style: cue(14, color: CueColors.muted)),
              if (memo.body.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(memo.body, style: cue(16, height: 1.6)),
              ],
              const SizedBox(height: 18),
            ],
            if (!expanded && selected.length > 3)
              TextButton(
                onPressed: () => update(() => expanded = true),
                child: Text('메모 ${selected.length - 3}개 더 보기'),
              ),
            CueButton.primary('촬영 준비하기', onPressed: () => Navigator.pop(sheetContext, true)),
          ],
        ));
      });
      if (!mounted) return;
      if (proceed != true) {
        if (context.canPop()) {
          context.pop();
        } else {
          context.go('/');
        }
        return;
      }
      if (prefs != null && key != null && signature != null) {
        try {
          await prefs.setString(key, signature);
        } catch (_) {}
      }
    }
    if (mounted) setState(() => _ready = true);
  }

  @override
  Widget build(BuildContext context) => _ready
      ? CameraScreen(
          scriptId: widget.scriptId,
          sceneIndex: widget.sceneIndex,
          fromList: widget.fromList,
          range: widget.range,
        )
      : const Scaffold(body: Center(child: CircularProgressIndicator()));
}
