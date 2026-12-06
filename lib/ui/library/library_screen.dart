import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../data/queries.dart';
import '../../domain/script.dart';
import '../common/widgets.dart';

/// 대본 보관함 (prototype `library()`).
class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});
  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final all = ref.watch(scriptListProvider).value ?? const <ScriptSummary>[];
    final q = _query.trim();
    final shown = q.isEmpty ? all : all.where((s) => s.title.contains(q)).toList();
    return Scaffold(
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        AppHead(
          title: '대본',
          trailing: InkWell(
            borderRadius: BorderRadius.circular(CueRadius.sm),
            onTap: () => context.push('/import'),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  const CueIcon('plus', size: 18),
                  const SizedBox(width: 4),
                  Text('올리기', style: cue(14)),
                ]),
              ),
            ),
          ),
        ),
        Expanded(
          child: ListView(padding: const EdgeInsets.fromLTRB(22, 0, 22, 24), children: [
            Container(
              height: 46,
              margin: const EdgeInsets.only(top: 4, bottom: 20),
              padding: const EdgeInsets.symmetric(horizontal: 13),
              decoration: BoxDecoration(color: CueColors.field, borderRadius: BorderRadius.circular(CueRadius.sm)),
              child: Row(children: [
                const CueIcon('search', size: 18, color: CueColors.muted),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    onChanged: (v) => setState(() => _query = v),
                    style: cue(14),
                    decoration: InputDecoration(
                      border: InputBorder.none,
                      isDense: true,
                      hintText: '대본 제목 검색',
                      hintStyle: cue(14, color: CueColors.muted),
                    ),
                  ),
                ),
              ]),
            ),
            Row(children: [
              Text('전체 ', style: cue(15, weight: FontWeight.w600)),
              Text('${shown.length}', style: cue(15, weight: FontWeight.w600, color: CueColors.muted)),
              const Spacer(),
              Text('최근 본 순', style: cue(14, color: CueColors.muted)),
            ]),
            const SizedBox(height: 4),
            if (all.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 30),
                child: Column(children: [
                  Text('아직 대본이 없어요.', style: cue(14, color: CueColors.muted)),
                  const SizedBox(height: 14),
                  CueButton.primary('새 대본 올리기', icon: 'plus', onPressed: () => context.push('/import')),
                ]),
              )
            else if (shown.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 30),
                child: Text('해당 제목의 대본이 없어요.', textAlign: TextAlign.center, style: cue(14, color: CueColors.muted)),
              ),
            for (final s in shown) _ScriptRow(s),
          ]),
        ),
      ]),
    );
  }
}

class _ScriptRow extends StatelessWidget {
  const _ScriptRow(this.s);
  final ScriptSummary s;
  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => context.push('/script/${s.id}'),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 18),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: CueColors.line))),
        child: Row(children: [
          Cover(id: s.id, title: s.title),
          const SizedBox(width: 16),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(s.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: cue(16, weight: FontWeight.w600, spacing: -0.6)),
              const SizedBox(height: 7),
              Text('씬 ${s.sceneCount}개', style: cue(14, color: CueColors.muted)),
              const SizedBox(height: 7),
              Text('메모 ${s.memoCount}, 테이크 ${s.takeCount}', style: cue(13.5, color: CueColors.muted)),
            ]),
          ),
          const SizedBox(width: 8),
          const CueIcon('arrow', size: 13),
        ]),
      ),
    );
  }
}

/// `.cover`: 78×106 coloured card with the title and a small wordmark.
class Cover extends StatelessWidget {
  const Cover({super.key, required this.id, required this.title});
  final String id;
  final String title;
  @override
  Widget build(BuildContext context) => Container(
        width: 78,
        height: 106,
        padding: const EdgeInsets.fromLTRB(8, 9, 8, 9),
        decoration: BoxDecoration(
          color: coverColorFor(id),
          borderRadius: BorderRadius.circular(6),
          border: const Border(left: BorderSide(color: Color(0x1720221F), width: 3)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('SCRIPT', style: cue(8, spacing: 0.5)),
          const Spacer(),
          Text(title, maxLines: 3, overflow: TextOverflow.ellipsis, style: cue(12.5, weight: FontWeight.w500, height: 1.55, spacing: -0.7)),
          const Spacer(),
          Text('cue.', style: cue(10, weight: FontWeight.w700)),
        ]),
      );
}
