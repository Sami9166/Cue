import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../data/providers.dart';
import '../../data/queries.dart';
import '../../data/schedule_queries.dart';
import '../../domain/schedule.dart';
import '../../domain/script.dart';
import '../common/widgets.dart';
import '../import/import_screen.dart' show pickScriptFiles;
import '../script/script_screen.dart' show two;
import 'home_agenda.dart';

export '../common/widgets.dart' show CueLogo;

/// Scripts opened (or added) within this window show on the home carousel.
const recentWindow = Duration(days: 14);
const _maxRecent = 3;

/// Overridable clock so tests can step past [recentWindow].
final homeNowProvider = Provider<DateTime Function()>((ref) => DateTime.now);

class _Resume {
  const _Resume(this.script, this.sceneIndex);
  final Script script;
  final int sceneIndex;
}

class _HomeData {
  const _HomeData({required this.hasScripts, required this.recent});
  final bool hasScripts;
  final List<_Resume> recent;
}

final _homeProvider = FutureProvider.autoDispose<_HomeData>((ref) async {
  final list = await ref.watch(scriptListProvider.future);
  final cutoff = ref.watch(homeNowProvider)().subtract(recentWindow);
  final recent = <_Resume>[];
  for (final sum in list) {
    final touched = sum.lastOpenedAt ?? sum.createdAt;
    if (touched.isBefore(cutoff)) continue;
    final s = await ref.watch(scriptRepositoryProvider).getScript(sum.id);
    if (s == null) continue;
    final i = s.scenes.indexWhere((x) => x.id == s.lastSceneId);
    recent.add(_Resume(s, i < 0 ? 0 : i));
    if (recent.length == _maxRecent) break;
  }
  return _HomeData(hasScripts: list.isNotEmpty, recent: recent);
});

/// 홈: 연습 중 (recent scripts carousel) / 쉬는 기간 (no recent script) /
/// 처음 (no script at all).
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> with WidgetsBindingObserver {
  Timer? _midnight;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scheduleMidnight();
  }

  void _scheduleMidnight() {
    _midnight?.cancel();
    final now = ref.read(homeNowProvider)();
    _midnight = Timer(DateTime(now.year, now.month, now.day + 1).difference(now), _refreshDay);
  }

  void _refreshDay() {
    if (!mounted) return;
    ref.invalidate(_homeProvider);
    refreshSchedule(ref);
    setState(() {});
    _scheduleMidnight();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refreshDay();
  }

  @override
  void dispose() {
    _midnight?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final data = ref.watch(_homeProvider).value;
    final today = dayKey(ref.watch(homeNowProvider)());
    final next = ref.watch(nextCueEventProvider);
    final todos = ref.watch(todosProvider(today));
    final hasAgenda = next.value != null || (todos.value?.isNotEmpty ?? false);
    final showRecords = next.hasValue && todos.hasValue && !next.hasError && !todos.hasError && !hasAgenda;
    final agenda = HomeAgenda(day: today, event: next.value, todos: todos.value ?? const [], hasError: next.hasError || todos.hasError);
    return Scaffold(
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        AppHead(logo: true, trailing: CueIconButton('camera', tooltip: '자유 촬영', onPressed: () => context.push('/shoot'))),
        Expanded(
          child: ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 24), children: [
            if (data == null)
              const SizedBox.shrink()
            else if (!data.hasScripts) ...[
              const _UploadCard(title: '첫 대본을\n올려주세요', height: 410, artHeight: 300),
              agenda,
              const SizedBox(height: 12),
              const _UploadTiles(height: 218, artSize: 124),
            ] else if (data.recent.isEmpty) ...[
              const _UploadCard(title: '새 대본을\n올려주세요', height: 318, artHeight: 240),
              agenda,
              const SizedBox(height: 12),
              const _UploadTiles(height: 150, artSize: 92),
              if (showRecords) const _RecentRecords(),
            ] else ...[
              Padding(padding: const EdgeInsets.only(top: 8, bottom: 12), child: Text('이어서 연습하기', style: cue(14, color: CueColors.muted))),
              _ResumeCarousel(data.recent),
              agenda,
              SizedBox(height: hasAgenda ? 24 : 12),
              const _UploadStrip(),
              if (showRecords) const _RecentRecords(),
            ],
          ]),
        ),
      ]),
    );
  }
}

String _clock(int ms) => '${(ms ~/ 60000).toString().padLeft(2, '0')}:${(ms % 60000 ~/ 1000).toString().padLeft(2, '0')}';

class _RecentRecords extends ConsumerWidget {
  const _RecentRecords();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final memo = ref.watch(memoRecordsProvider).value?.firstOrNull;
    final take = ref.watch(takeRecordsProvider).value?.firstOrNull;
    if (memo == null && take == null) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SectionTop('최근 노트', action: '전체', top: 26, onAction: () => context.go('/records')),
      if (memo != null)
        RowLink(
          icon: 'comment',
          title: memo.memo.body.isEmpty ? memo.memo.quote : memo.memo.body,
          sub: memo.script.title,
          onTap: () => context.push('/script/${memo.script.id}/read/${memo.sceneIndex}?p=${memo.memo.paragraphId}'),
        ),
      if (take != null)
        RowLink(
          icon: 'play',
          iconFilled: true,
          title: take.title,
          sub: '${take.source}, ${_clock(take.take.durationMs)}',
          onTap: () => context.push('/take/${take.take.id}'),
        ),
    ]);
  }
}

/// Big blue card with the script-and-slate illustration (처음 / 쉬는 기간).
class _UploadCard extends StatelessWidget {
  const _UploadCard({required this.title, required this.height, required this.artHeight});
  final String title;
  final double height;
  final double artHeight;
  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(top: 8),
        height: height,
        decoration: BoxDecoration(color: CueColors.blue, borderRadius: BorderRadius.circular(22)),
        clipBehavior: Clip.antiAlias,
        child: Stack(children: [
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: artHeight,
            child: Image.asset('assets/illustrations/home_first.png', fit: BoxFit.contain, excludeFromSemantics: true),
          ),
          Positioned(
            left: 24,
            right: 24,
            bottom: 24,
            child: Text(title, style: cue(27, weight: FontWeight.w600, height: 1.35, spacing: -1.2)),
          ),
        ]),
      );
}

/// 파일에서 / 붙여넣기 tiles: each goes straight to its own way in.
class _UploadTiles extends ConsumerWidget {
  const _UploadTiles({required this.height, required this.artSize});
  final double height;
  final double artSize;
  @override
  Widget build(BuildContext context, WidgetRef ref) => Row(children: [
        Expanded(
          child: _Tile(
            key: const Key('tileFile'),
            height: height,
            artSize: artSize,
            art: 'folder',
            title: '파일에서',
            sub: 'HWP, PDF, 사진',
            onTap: () => pickScriptFiles(context, ref),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: _Tile(
            key: const Key('tilePaste'),
            height: height,
            artSize: artSize,
            art: 'clipboard',
            title: '붙여넣기',
            sub: '복사한 대본',
            onTap: () => context.push('/import?paste=1'),
          ),
        ),
      ]);
}

class _Tile extends StatelessWidget {
  const _Tile({super.key, required this.height, required this.artSize, required this.art, required this.title, required this.sub, required this.onTap});
  final double height;
  final double artSize;
  final String art;
  final String title;
  final String sub;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Material(
        color: CueColors.field,
        borderRadius: BorderRadius.circular(20),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            height: height,
            child: Stack(children: [
              Positioned(
                right: -8,
                top: -2,
                width: artSize,
                height: artSize,
                child: Image.asset('assets/illustrations/$art.png', excludeFromSemantics: true),
              ),
              Positioned(
                left: 16,
                right: 12,
                bottom: 15,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: cue(17, weight: FontWeight.w600, spacing: -0.6)),
                  const SizedBox(height: 3),
                  Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: cue(13, color: CueColors.muted)),
                ]),
              ),
            ]),
          ),
        ),
      );
}

/// Small grey row under the carousel.
class _UploadStrip extends StatelessWidget {
  const _UploadStrip();
  @override
  Widget build(BuildContext context) => Material(
        color: CueColors.field,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => context.push('/import'),
          child: SizedBox(
            height: 60,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 18, 0),
              child: Row(children: [
                Image.asset('assets/illustrations/folder.png', width: 44, height: 44, excludeFromSemantics: true),
                const SizedBox(width: 6),
                Expanded(child: Text('새 대본 올리기', style: cue(15, weight: FontWeight.w600))),
                const CueIcon('plus', size: 18),
              ]),
            ),
          ),
        ),
      );
}

const _cardColors = [CueColors.blue, CueColors.green, CueColors.cream];

/// Recent scripts, swiped sideways; the next card peeks in from the right.
class _ResumeCarousel extends StatefulWidget {
  const _ResumeCarousel(this.items);
  final List<_Resume> items;
  @override
  State<_ResumeCarousel> createState() => _ResumeCarouselState();
}

class _ResumeCarouselState extends State<_ResumeCarousel> {
  int _page = 0;

  @override
  Widget build(BuildContext context) {
    final items = widget.items;
    return Column(children: [
      LayoutBuilder(builder: (context, c) {
        // The card leaves ~28px so the next one shows at the edge.
        final fraction = items.length == 1 ? 1.0 : (c.maxWidth - 18) / c.maxWidth;
        return SizedBox(
          height: 276,
          child: PageView.builder(
            controller: PageController(viewportFraction: fraction),
            padEnds: false,
            itemCount: items.length,
            onPageChanged: (i) => setState(() => _page = i),
            itemBuilder: (context, i) => Padding(
              padding: EdgeInsets.only(right: items.length == 1 ? 0 : 10),
              child: _ResumeCard(items[i], color: _cardColors[i % _cardColors.length]),
            ),
          ),
        );
      }),
      if (items.length > 1)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            for (var i = 0; i < items.length; i++)
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOut,
                margin: const EdgeInsets.symmetric(horizontal: 2.5),
                width: i == _page ? 16 : 6,
                height: 6,
                decoration: BoxDecoration(color: i == _page ? CueColors.ink : const Color(0xFFD5D9D0), borderRadius: BorderRadius.circular(3)),
              ),
          ]),
        ),
    ]);
  }
}

class _ResumeCard extends StatelessWidget {
  const _ResumeCard(this.r, {required this.color});
  final _Resume r;
  final Color color;
  @override
  Widget build(BuildContext context) {
    final s = r.script;
    return Container(
      decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(CueRadius.md)),
      clipBehavior: Clip.antiAlias,
      child: Stack(children: [
        Positioned(
          right: -22,
          top: 6,
          width: 186,
          height: 186,
          child: Image.asset('assets/illustrations/home_resume.png', excludeFromSemantics: true),
        ),
        Padding(
          padding: const EdgeInsets.all(22),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _Chip('씬 ${two(r.sceneIndex + 1)}'),
            const SizedBox(height: 16),
            SizedBox(
              width: 190,
              child: Text(s.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: cue(30, weight: FontWeight.w600, height: 1.38, spacing: -1.4)),
            ),
            const SizedBox(height: 4),
            SizedBox(width: 190, child: Text(s.scenes[r.sceneIndex].name, maxLines: 1, overflow: TextOverflow.ellipsis, style: cue(14))),
            const Spacer(),
            Row(children: [
              Expanded(
                child: _CardButton('이어읽기', icon: 'book', color: const Color(0xB8FFFFFF), onTap: () => context.push('/script/${s.id}/read/${r.sceneIndex}')),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _CardButton('촬영하기', icon: 'camera', color: CueColors.lime, onTap: () => context.push('/script/${s.id}/shoot/${r.sceneIndex}')),
              ),
            ]),
          ]),
        ),
      ]),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip(this.label);
  final String label;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
        decoration: BoxDecoration(color: const Color(0x8CFFFFFF), borderRadius: BorderRadius.circular(12)),
        child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: cue(14)),
      );
}

class _CardButton extends StatelessWidget {
  const _CardButton(this.label, {required this.icon, required this.color, required this.onTap});
  final String label;
  final String icon;
  final Color color;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Material(
        color: color,
        borderRadius: BorderRadius.circular(13),
        child: InkWell(
          borderRadius: BorderRadius.circular(13),
          onTap: onTap,
          child: SizedBox(
            height: 48,
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              CueIcon(icon, size: 18),
              const SizedBox(width: 7),
              Text(label, style: cue(14, weight: FontWeight.w600)),
            ]),
          ),
        ),
      );
}
