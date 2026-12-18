import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../ui/settings/settings_screen.dart';
import '../ui/home/home_screen.dart';
import '../ui/import/check_screen.dart';
import '../ui/import/import_screen.dart';
import '../ui/import/queue_screen.dart';
import '../ui/import/scene_edit_screen.dart';
import '../ui/library/library_screen.dart';
import '../ui/onboarding/onboarding_screen.dart';
import '../ui/reading/reading_screen.dart';
import '../ui/records/records_screen.dart';
import '../ui/schedule/schedule_screen.dart';
import '../ui/script/rescene_screen.dart';
import '../ui/script/script_screen.dart';
import '../ui/shoot/camera_screen.dart';
import '../ui/shoot/compare_screen.dart';
import '../ui/shoot/review_screen.dart';
import '../ui/shoot/save_screen.dart';
import '../ui/shoot/takes_screen.dart';
import '../ui/common/cue_icon.dart';
import 'theme.dart';

(int, int)? _shootRange(Uri uri) {
  final start = int.tryParse(uri.queryParameters['start'] ?? '');
  final end = int.tryParse(uri.queryParameters['end'] ?? '');
  if (start == null || end == null || start < 0 || end < start) return null;
  return (start, end);
}

final routerProvider = Provider<GoRouter>((ref) {
  return GoRouter(
    initialLocation: ref.read(onboardedProvider) ? '/' : '/onboarding',
    routes: [
      StatefulShellRoute.indexedStack(
        builder: (context, state, shell) => _TabShell(shell: shell),
        branches: [
          StatefulShellBranch(routes: [GoRoute(path: '/', builder: (c, s) => const HomeScreen())]),
          StatefulShellBranch(routes: [GoRoute(path: '/library', builder: (c, s) => const LibraryScreen())]),
          StatefulShellBranch(routes: [GoRoute(path: '/schedule', builder: (c, s) => ScheduleScreen(day: DateTime.tryParse(s.uri.queryParameters['day'] ?? '')))]),
          StatefulShellBranch(routes: [GoRoute(path: '/records', builder: (c, s) => const RecordsScreen())]),
        ],
      ),
      GoRoute(path: '/onboarding', builder: (c, s) => const OnboardingScreen()),
      GoRoute(path: '/settings', builder: (c, s) => const SettingsScreen()),
      GoRoute(path: '/import', builder: (c, s) => ImportScreen(paste: s.uri.queryParameters['paste'] == '1')),
      GoRoute(path: '/import/queue', builder: (c, s) => const QueueScreen()),
      GoRoute(path: '/import/:itemId/check', builder: (c, s) => CheckScreen(itemId: s.pathParameters['itemId']!)),
      GoRoute(path: '/import/:itemId/scenes', builder: (c, s) => SceneEditScreen(itemId: s.pathParameters['itemId']!)),
      GoRoute(path: '/script/:id', builder: (c, s) => ScriptScreen(scriptId: s.pathParameters['id']!)),
      GoRoute(path: '/script/:id/rescene', builder: (c, s) => ResceneScreen(scriptId: s.pathParameters['id']!)),
      GoRoute(path: '/shoot', builder: (c, s) => const CameraScreen()),
      GoRoute(
        path: '/shoot/save',
        redirect: (c, s) => s.extra is RecordedClip ? null : '/',
        builder: (c, s) => SaveScreen(clip: s.extra! as RecordedClip),
      ),
      GoRoute(path: '/script/:id/takes/:scene', builder: (c, s) => TakesScreen(scriptId: s.pathParameters['id']!, sceneIndex: int.parse(s.pathParameters['scene']!))),
      GoRoute(path: '/script/:id/shoot/:scene', builder: (c, s) => CameraScreen(scriptId: s.pathParameters['id']!, sceneIndex: int.parse(s.pathParameters['scene']!), fromList: s.uri.queryParameters['list'] == '1', range: _shootRange(s.uri))),
      GoRoute(
        path: '/script/:id/shoot/:scene/save',
        // The clip only exists in memory; after a restart there is nothing to save.
        redirect: (c, s) => s.extra is RecordedClip ? null : '/script/${s.pathParameters['id']}/takes/${s.pathParameters['scene']}',
        builder: (c, s) => SaveScreen(scriptId: s.pathParameters['id']!, sceneIndex: int.parse(s.pathParameters['scene']!), clip: s.extra! as RecordedClip),
      ),
      GoRoute(path: '/take/:id', builder: (c, s) => ReviewScreen(takeId: s.pathParameters['id']!, initialPositionMs: int.tryParse(s.uri.queryParameters['pos'] ?? ''))),
      GoRoute(path: '/compare/:a/:b', builder: (c, s) => CompareScreen(takeA: s.pathParameters['a']!, takeB: s.pathParameters['b']!)),
      GoRoute(
        path: '/script/:id/read/:scene',
        builder: (c, s) => ReadingScreen(scriptId: s.pathParameters['id']!, sceneIndex: int.parse(s.pathParameters['scene']!), focusParagraphId: s.uri.queryParameters['p'], pick: s.uri.queryParameters['pick'] == '1'),
      ),
    ],
  );
});

class _TabShell extends StatelessWidget {
  const _TabShell({required this.shell});
  final StatefulNavigationShell shell;

  @override
  Widget build(BuildContext context) => Scaffold(body: SafeArea(bottom: false, child: shell), bottomNavigationBar: _Tabs(shell: shell));
}

/// `nav.tabs`: 78px, four items, a highlighter blob behind the current icon.
class _Tabs extends StatelessWidget {
  const _Tabs({required this.shell});
  final StatefulNavigationShell shell;

  @override
  Widget build(BuildContext context) {
    const items = [('home', '홈'), ('book', '대본'), ('calendar', '일정'), ('note', '노트')];
    return Container(
      decoration: const BoxDecoration(color: CueColors.paper, border: Border(top: BorderSide(color: CueColors.line))),
      child: SafeArea(
        top: false,
        child: Container(
          height: 78,
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
          child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            for (var i = 0; i < items.length; i++)
              Semantics(
                selected: shell.currentIndex == i,
                button: true,
                child: InkWell(
                  borderRadius: BorderRadius.circular(CueRadius.md),
                  onTap: () => shell.goBranch(i, initialLocation: i == shell.currentIndex),
                  child: SizedBox(
                    width: 72,
                    child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                      Container(
                        width: 48,
                        height: 30,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(color: shell.currentIndex == i ? CueColors.lime : null, borderRadius: BorderRadius.circular(15)),
                        child: CueIcon(items[i].$1, size: 21, color: shell.currentIndex == i ? CueColors.ink : CueColors.muted),
                      ),
                      const SizedBox(height: 3),
                      Text(items[i].$2,
                          style: cue(12, weight: shell.currentIndex == i ? FontWeight.w600 : FontWeight.w400, color: shell.currentIndex == i ? CueColors.ink : CueColors.muted)),
                    ]),
                  ),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}
