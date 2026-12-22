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
import '../onboarding/example_script.dart';
import '../script/script_screen.dart' show two;
import 'home_agenda.dart';

export '../common/widgets.dart' show CueLogo;

/// Scripts on the home carousel, most recently opened first.
const _maxRecent = 3;

/// Overridable clock so tests can change the day.
final homeNowProvider = Provider<DateTime Function()>((ref) => DateTime.now);

class _Resume {
  const _Resume(this.script, this.sceneIndex);
  final Script script;
  final int sceneIndex;
}

class _HomeData {
  const _HomeData({required this.recent});
  final List<_Resume> recent;
  bool get hasScripts => recent.isNotEmpty;
}

final _homeProvider = FutureProvider.autoDispose<_HomeData>((ref) async {
  final list = [...await ref.watch(scriptListProvider.future)];
  DateTime touched(ScriptSummary s) => s.lastOpenedAt ?? s.createdAt;
  list.sort((a, b) => touched(b).compareTo(touched(a)));
  final recent = <_Resume>[];
  for (final sum in list) {
    final s = await ref.watch(scriptRepositoryProvider).getScript(sum.id);
    if (s == null || s.scenes.isEmpty) continue;
    final i = s.scenes.indexWhere((x) => x.id == s.lastSceneId);
    recent.add(_Resume(s, i < 0 ? 0 : i));
    if (recent.length == _maxRecent) break;
  }
  return _HomeData(recent: recent);
});

/// 홈: recent scripts to swipe through, or the first upload. Then upcoming
/// events and today's tasks.
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen>
    with WidgetsBindingObserver {
  Timer? _midnight;
  bool _openingExample = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scheduleMidnight();
  }

  void _scheduleMidnight() {
    _midnight?.cancel();
    final now = ref.read(homeNowProvider)();
    _midnight = Timer(
      DateTime(now.year, now.month, now.day + 1).difference(now),
      _refreshDay,
    );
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

  Future<void> _openExample() async {
    if (_openingExample) return;
    _openingExample = true;
    try {
      final script = await openExampleScript(
        ref.read(scriptRepositoryProvider),
      );
      refreshData(ref);
      if (mounted) context.push('/script/${script.id}/read/0');
    } catch (_) {
      if (mounted) toast(context, '예제 대본을 열지 못했어요.');
    } finally {
      _openingExample = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final home = ref.watch(_homeProvider);
    final data = home.value;
    final today = dayKey(ref.watch(homeNowProvider)());
    final upcoming = ref.watch(homeUpcomingProvider(today));
    final todos = ref.watch(todosProvider(today));
    final agenda = HomeAgenda(
      day: today,
      upcoming: upcoming.value ?? const [],
      todos: todos.value ?? const [],
      hasError: upcoming.hasError || todos.hasError,
    );
    return Scaffold(
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppHead(
            logo: true,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: '자유 촬영',
                  onPressed: () => context.push('/shoot'),
                  icon: const SizedBox(
                    width: 30,
                    height: 30,
                    child: Doodle('video-camera'),
                  ),
                ),
                CueIconButton(
                  'settings',
                  tooltip: '설정',
                  size: 24,
                  onPressed: () => context.push('/settings'),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
              children: [
                if (data == null)
                  asyncNotice(home, () => ref.invalidate(_homeProvider))!
                else if (!data.hasScripts) ...[
                  const _FirstHero(),
                  const SizedBox(height: 14),
                  CueCta('대본 올리기', onPressed: () => context.push('/import')),
                  Center(
                    child: TextButton(
                      onPressed: _openExample,
                      style: TextButton.styleFrom(
                        foregroundColor: CueColors.flip(const Color(0xFF4B4E48)),
                        minimumSize: const Size(48, 48),
                      ),
                      child: Text(
                        '예제 대본 열기',
                        style: cue(
                          14.5,
                          color: CueColors.flip(const Color(0xFF4B4E48)),
                          decoration: TextDecoration.underline,
                        ).copyWith(decorationColor: CueColors.flip(const Color(0xFFB9C0B1))),
                      ),
                    ),
                  ),
                  if ((upcoming.value?.isNotEmpty ?? false) ||
                      (todos.value?.isNotEmpty ?? false) ||
                      upcoming.hasError ||
                      todos.hasError) ...[
                    Padding(
                      padding: EdgeInsets.only(top: 14),
                      child: Divider(
                        height: 1,
                        thickness: 1,
                        color: CueColors.line,
                      ),
                    ),
                    agenda,
                  ],
                ] else ...[
                  _ResumeCarousel(data.recent),
                  agenda,
                  const _NewScriptRow(),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// No script yet: one big lime card.
class _FirstHero extends StatelessWidget {
  const _FirstHero();
  @override
  Widget build(BuildContext context) => Container(
    height: 250,
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      color: CueColors.lime,
      borderRadius: BorderRadius.circular(18),
    ),
    child: Stack(
      children: [
        const Positioned(
          right: -14,
          bottom: -8,
          width: 210,
          height: 180,
          child: Doodle('unboxing', day: true),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 22, 20, 20),
          child: Text(
            '어떤 대본으로\n연습할까요?',
            style: cue(
              30,
              color: CueColors.onLime,
              weight: FontWeight.w800,
              height: 1.25,
              spacing: -1.3,
            ),
          ),
        ),
      ],
    ),
  );
}

class _NewScriptRow extends StatelessWidget {
  const _NewScriptRow();
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 14),
    child: InkWell(
      borderRadius: BorderRadius.circular(CueRadius.sm),
      onTap: () => context.push('/import'),
      child: SizedBox(
        height: 48,
        child: Row(
          children: [
            Doodle('doc-add', width: 26, height: 26, color: CueColors.ink),
            const SizedBox(width: 12),
            Text('새 대본 올리기', style: cue(15.5, weight: FontWeight.w700)),
          ],
        ),
      ),
    ),
  );
}

List<Color> get _cardColors => [CueColors.blue, CueColors.cream, CueColors.green];

/// Recent scripts, swiped sideways; the next cover peeks in from the right.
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
    return Column(
      children: [
        LayoutBuilder(
          builder: (context, c) {
            final fraction = items.length == 1
                ? 1.0
                : (c.maxWidth - 18) / c.maxWidth;
            return SizedBox(
              height: 310,
              child: PageView.builder(
                controller: PageController(viewportFraction: fraction),
                padEnds: false,
                clipBehavior: Clip.none,
                itemCount: items.length,
                onPageChanged: (i) => setState(() => _page = i),
                itemBuilder: (context, i) => Padding(
                  padding: EdgeInsets.fromLTRB(
                    0,
                    4,
                    items.length == 1 ? 0 : 10,
                    6,
                  ),
                  child: _ResumeCard(
                    items[i],
                    color: _cardColors[i % _cardColors.length],
                  ),
                ),
              ),
            );
          },
        ),
        if (items.length > 1)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < items.length; i++)
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    curve: Curves.easeOut,
                    margin: const EdgeInsets.symmetric(horizontal: 2.5),
                    width: i == _page ? 16 : 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: i == _page
                          ? CueColors.ink
                          : CueColors.flip(const Color(0xFFD5D9D0)),
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

/// Script cover: the scene, the title, then shoot or keep reading.
class _ResumeCard extends StatelessWidget {
  const _ResumeCard(this.r, {required this.color});
  final _Resume r;
  final Color color;
  @override
  Widget build(BuildContext context) {
    final s = r.script;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Stack(
        children: [
          const Positioned(
            right: -24,
            top: 92,
            width: 180,
            height: 150,
            child: Doodle('reading-side'),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '씬 ${two(r.sceneIndex + 1)} ${s.scenes[r.sceneIndex].name}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: cue(14, color: CueColors.flip(const Color(0xFF3E4A52))),
                ),
                const SizedBox(height: 8),
                Padding(
                  padding: const EdgeInsets.only(right: 120),
                  child: Text(
                    keepAll(s.title),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: cue(
                      30,
                      weight: FontWeight.w800,
                      height: 1.2,
                      spacing: -0.65,
                    ),
                  ),
                ),
                const Spacer(),
                Row(
                  children: [
                    Expanded(
                      child: _CoverButton(
                        '촬영하기',
                        primary: true,
                        onTap: () => context.push(
                          '/script/${s.id}/shoot/${r.sceneIndex}',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 112,
                      child: _CoverButton(
                        '이어읽기',
                        onTap: () => context.push(
                          '/script/${s.id}/read/${r.sceneIndex}',
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CoverButton extends StatelessWidget {
  const _CoverButton(this.label, {required this.onTap, this.primary = false});
  final String label;
  final VoidCallback onTap;
  final bool primary;
  @override
  Widget build(BuildContext context) {
    final r = BorderRadius.circular(CueRadius.lg);
    return Material(
      color: primary ? CueColors.lime : CueColors.flip(const Color(0xCCFFFFFF)),
      borderRadius: r,
      child: InkWell(
        borderRadius: r,
        onTap: onTap,
        child: SizedBox(
          height: 52,
          child: Center(
            child: Text(
              label,
              style: cue(
                16,
                weight: FontWeight.w700,
                color: primary ? CueColors.onLime : CueColors.ink,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
