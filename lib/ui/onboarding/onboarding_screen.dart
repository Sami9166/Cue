import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/theme.dart';
import '../../data/providers.dart';
import '../../data/queries.dart';
import '../../schedule/dday_reminders.dart';
import '../common/widgets.dart';
import 'example_script.dart';

const onboardedKey = 'onboarding.done';

/// Whether the first-run pages were already seen. main() reads the device
/// flag before the first frame and overrides this.
final onboardedProvider = Provider<bool>((ref) => true);

class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key});

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  static const _pages = [
    _OnboardingPage(
      icon: 'script',
      lead: '원하는 씬부터',
      rest: '연습하기',
      screen: 'assets/onboarding/script.png',
    ),
    _OnboardingPage(
      icon: 'script_bookmark',
      lead: '밑줄 긋고',
      rest: '메모하기',
      screen: 'assets/onboarding/memo.png',
    ),
    _OnboardingPage(
      icon: 'dialogue',
      lead: '내 대사만 가리고',
      rest: '외우기',
      screen: 'assets/onboarding/reading.png',
    ),
    _OnboardingPage(
      icon: 'reading-side',
      lead: '상대역 대사 듣고',
      rest: '호흡 맞추기',
      screen: 'assets/onboarding/voice.png',
    ),
    _OnboardingPage(
      icon: 'video-camera',
      lead: '두 테이크',
      rest: '비교하기',
      screen: 'assets/onboarding/takes.png',
    ),
    _OnboardingPage(
      icon: 'movie-clapper',
      lead: '오디션 일정',
      rest: '알림 받기',
      screen: 'assets/onboarding/schedule.png',
    ),
  ];

  final _pager = PageController();
  int _page = 0;
  bool _openingExample = false;
  bool _finishing = false;

  @override
  void dispose() {
    _pager.dispose();
    super.dispose();
  }

  Future<void> _finish({String destination = '/'}) async {
    if (_finishing) return;
    setState(() => _finishing = true);
    try {
      await (await SharedPreferences.getInstance()).setBool(onboardedKey, true);
    } catch (_) {
      // The page can still continue if local preferences are unavailable.
    }
    if (!mounted) return;
    await ref.read(ddayRemindersProvider).requestAfterOnboarding(
      ref.read(scheduleRepositoryProvider),
    );
    if (mounted) context.go(destination);
  }

  void _next() {
    _pager.nextPage(
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
    );
  }

  Future<void> _openExample() async {
    if (_openingExample) return;
    setState(() => _openingExample = true);
    try {
      final script = await openExampleScript(
        ref.read(scriptRepositoryProvider),
      );
      ref.invalidate(scriptRevisionProvider);
      if (mounted) await _finish(destination: '/script/${script.id}/read/0');
    } catch (_) {
      if (mounted) toast(context, '예제 대본을 열지 못했어요.');
    } finally {
      if (mounted) setState(() => _openingExample = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final last = _page == _pages.length - 1;
    return Scaffold(
      backgroundColor: CueColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 2, 14, 0),
              child: Row(
                children: [
                  const CueLogo(size: 30),
                  const Spacer(),
                  TextButton(
                    onPressed: _finishing || _openingExample ? null : () => _finish(),
                    style: TextButton.styleFrom(
                      foregroundColor: CueColors.muted,
                      minimumSize: const Size(48, 48),
                      textStyle: cue(14),
                    ),
                    child: const Text('건너뛰기'),
                  ),
                ],
              ),
            ),
            Expanded(
              child: PageView(
                controller: _pager,
                onPageChanged: (index) => setState(() => _page = index),
                children: _pages,
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var index = 0; index < _pages.length; index++)
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      margin: const EdgeInsets.symmetric(horizontal: 3),
                      width: index == _page ? 18 : 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: index == _page
                            ? CueColors.lime
                            : CueColors.border,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
              child: last
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        CueButton.primary(
                          '대본 올리기',
                          onPressed: _openingExample || _finishing
                              ? null
                              : () => _finish(destination: '/import'),
                        ),
                        const SizedBox(height: 8),
                        CueButton(
                          '예제 대본 열기',
                          onPressed: _openingExample || _finishing ? null : _openExample,
                        ),
                      ],
                    )
                  : SizedBox(
                      width: double.infinity,
                      child: CueButton.primary('다음', onPressed: _next),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One first-run page: a spot icon, the title with its first line
/// highlighted, then a whole real app screen inside a phone.
class _OnboardingPage extends StatelessWidget {
  const _OnboardingPage({
    required this.icon,
    required this.lead,
    required this.rest,
    required this.screen,
  });

  final String icon;
  final String lead;
  final String rest;
  final String screen;

  /// Captured screens are 540 x 1145 (status bar cut off).
  static const _screenRatio = 540 / 1145;
  static const _bezel = 7.0;

  @override
  Widget build(BuildContext context) {
    final title = cue(24, weight: FontWeight.w700, height: 1.4, spacing: -0.8);
    return Column(
      children: [
        const SizedBox(height: 20),
        Doodle(icon, width: 44, height: 44),
        const SizedBox(height: 12),
        Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: lead,
                style: title.copyWith(
                  decoration: TextDecoration.underline,
                  decorationColor: CueColors.lime,
                  decorationThickness: 4,
                ),
              ),
              TextSpan(text: '\n$rest', style: title),
            ],
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 24),
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) {
              final width = [
                (box.maxHeight - _bezel * 2) * _screenRatio,
                box.maxWidth * .62 - _bezel * 2,
              ].reduce((a, b) => a < b ? a : b);
              if (width <= 0) return const SizedBox.shrink();
              return Center(
                child: Container(
                  padding: const EdgeInsets.all(_bezel),
                  decoration: BoxDecoration(
                    color: CueColors.surface,
                    border: Border.all(color: CueColors.border, width: 1.5),
                    borderRadius: BorderRadius.circular(28),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x14000000),
                        blurRadius: 14,
                        offset: Offset(0, 4),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(21),
                    child: Image.asset(
                      screen,
                      width: width,
                      height: width / _screenRatio,
                      fit: BoxFit.cover,
                      excludeFromSemantics: true,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 22),
      ],
    );
  }
}

/// Reads the first-run flag; a broken store counts as already onboarded.
Future<bool> readOnboarded() async {
  try {
    return (await SharedPreferences.getInstance()).getBool(onboardedKey) ??
        false;
  } catch (_) {
    return true;
  }
}
