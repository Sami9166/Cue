import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/theme.dart';
import '../../data/providers.dart';
import '../../data/queries.dart';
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
  final _pager = PageController();
  int _page = 0;
  bool _openingExample = false;

  @override
  void dispose() {
    _pager.dispose();
    super.dispose();
  }

  Future<void> _finish({String destination = '/'}) async {
    try {
      await (await SharedPreferences.getInstance()).setBool(onboardedKey, true);
    } catch (_) {
      // The page can still continue if local preferences are unavailable.
    }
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
      final preferences = await SharedPreferences.getInstance();
      ref.invalidate(scriptListProvider);
      await preferences.setBool(onboardedKey, true);

      if (mounted) context.go('/script/${script.id}/read/0');
    } catch (_) {
      if (mounted) toast(context, '예제 대본을 열지 못했어요.');
    } finally {
      if (mounted) setState(() => _openingExample = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final last = _page == 2;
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
                    onPressed: () => _finish(),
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
                children: const [
                  _OnboardingPage(
                    title: '대본을 올리고,\n씬별로 연습해요',
                    color: CueColors.green,
                    screen: 'assets/onboarding/script.png',
                  ),
                  _OnboardingPage(
                    title: '내 대사만 가리고\n읽어봐요',
                    color: CueColors.blue,
                    screen: 'assets/onboarding/reading.png',
                  ),
                  _OnboardingPage(
                    title: '찍어둔 연기를\n다시 살펴봐요',
                    color: CueColors.cream,
                    screen: 'assets/onboarding/takes.png',
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var index = 0; index < 3; index++)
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
                          onPressed: _openingExample
                              ? null
                              : () => _finish(destination: '/import'),
                        ),
                        const SizedBox(height: 8),
                        CueButton(
                          '예제 대본으로 연습',
                          onPressed: _openingExample ? null : _openExample,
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

/// One first-run page: the title, then a real app screen in a phone outline
/// standing in a colored card. The card cuts the phone off at the bottom.
class _OnboardingPage extends StatelessWidget {
  const _OnboardingPage({
    required this.title,
    required this.color,
    required this.screen,
  });

  final String title;
  final Color color;
  final String screen;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 23, 24, 0),
        child: Text(
          title,
          style: cue(26, weight: FontWeight.w700, height: 1.28, spacing: -0.9),
        ),
      ),
      Expanded(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 28, 20, 0),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: ColoredBox(
              color: color,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(28, 28, 28, 0),
                child: Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 340),
                    child: DecoratedBox(
                      position: DecorationPosition.foreground,
                      decoration: BoxDecoration(
                        border: Border.all(color: CueColors.ink, width: 2),
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(22),
                        ),
                      ),
                      child: ClipRRect(
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(22),
                        ),
                        child: ColoredBox(
                          color: CueColors.paper,
                          child: Padding(
                            padding: const EdgeInsets.only(top: 14),
                            child: SizedBox.expand(
                              child: Image.asset(
                                screen,
                                fit: BoxFit.fitWidth,
                                alignment: Alignment.topCenter,
                                excludeFromSemantics: true,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ],
  );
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
