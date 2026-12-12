import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/theme.dart';
import '../../data/providers.dart';
import '../../data/queries.dart';
import '../common/widgets.dart';
import 'example_script.dart';
import 'onboarding_sample.dart';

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
      final script = await openExampleScript(ref.read(scriptRepositoryProvider));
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
                    child: _ScriptPreview(),
                  ),
                  _OnboardingPage(
                    title: '내 대사만 가리고\n읽어봐요',
                    child: _ReadingPreview(),
                  ),
                  _OnboardingPage(
                    title: '찍어둔 연기를\n다시 살펴봐요',
                    child: _TakePreview(),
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
                      width: index == _page ? 16 : 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: index == _page
                            ? CueColors.ink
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

class _OnboardingPage extends StatelessWidget {
  const _OnboardingPage({required this.title, required this.child});

  final String title;
  final Widget child;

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
          padding: const EdgeInsets.fromLTRB(20, 31, 20, 0),
          child: LayoutBuilder(
            builder: (context, constraints) => SingleChildScrollView(
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: constraints.maxHeight),
                child: Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 460),
                    child: child,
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

class _ScriptPreview extends StatelessWidget {
  const _ScriptPreview();

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: CueColors.panel,
      border: Border.all(color: CueColors.line),
      borderRadius: BorderRadius.circular(CueRadius.lg),
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 18, 14, 16),
          child: Row(
            children: [
              const Expanded(
                child: Text(
                  onboardingSampleTitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    height: 1.45,
                  ),
                ),
              ),
            ],
          ),
        ),
        const _Rule(),
        for (var index = 0; index < onboardingSampleScenes.length; index++)
          _ScenePreviewRow(index: index, scene: onboardingSampleScenes[index]),
      ],
    ),
  );
}

class _ScenePreviewRow extends StatelessWidget {
  const _ScenePreviewRow({required this.index, required this.scene});

  final int index;
  final OnboardingSampleScene scene;

  @override
  Widget build(BuildContext context) => Container(
    decoration: index == onboardingSampleScenes.length - 1
        ? null
        : const BoxDecoration(
            border: Border(bottom: BorderSide(color: CueColors.line)),
          ),
    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 15),
    child: Row(
      children: [
        SizedBox(
          width: 48,
          child: Text(
            'S#${index + 1}.',
            style: cue(13, color: CueColors.muted, weight: FontWeight.w600),
          ),
        ),
        Expanded(
          child: Text(scene.name, style: cue(15, weight: FontWeight.w500)),
        ),
        const CueIcon('arrow', size: 17, color: CueColors.muted),
      ],
    ),
  );
}

class _ReadingPreview extends StatefulWidget {
  const _ReadingPreview();

  @override
  State<_ReadingPreview> createState() => _ReadingPreviewState();
}

class _ReadingPreviewState extends State<_ReadingPreview> {
  final Set<int> _picked = {1};
  bool _hidden = false;

  static const _lines = [
    ('지아', '정말 안 갈 거야?'),
    ('민호', '표는 한 장만 끊었어.'),
    ('지아', '그럼 왜 여기까지 왔는데.'),
  ];

  void _togglePicked(int index) {
    setState(() {
      if (!_picked.add(index)) _picked.remove(index);
      if (_picked.isEmpty) _hidden = false;
    });
  }

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: Colors.white,
      border: Border.all(color: CueColors.border),
      borderRadius: BorderRadius.circular(CueRadius.lg),
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
          child: Text(
            'S#1. ${onboardingSampleScenes.first.name}',
            style: cue(14, color: CueColors.muted),
          ),
        ),
        const _Rule(),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 13, 16, 4),
          child: Text(
            onboardingSampleScenes.first.paragraphs.first,
            style: cue(
              14,
              color: CueColors.muted,
              style: FontStyle.italic,
              height: 1.65,
            ),
          ),
        ),
        for (var index = 0; index < _lines.length; index++)
          _SelectableDialogue(
            speaker: _lines[index].$1,
            line: _lines[index].$2,
            selected: _picked.contains(index),
            hidden: _hidden && _picked.contains(index),
            onTap: () => _togglePicked(index),
          ),
        const _Rule(),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 10, 4),
          child: Row(
            children: [
              Expanded(
                child: Text('대사 고르기', style: cue(14, color: CueColors.muted)),
              ),
              Semantics(
                button: true,
                enabled: _picked.isNotEmpty,
                toggled: _hidden,
                label: '대사 가리기',
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(CueRadius.sm),
                    onTap: _picked.isEmpty
                        ? null
                        : () => setState(() => _hidden = !_hidden),
                    child: SizedBox(
                      height: 48,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text('대사 가리기', style: cue(14)),
                            const SizedBox(width: 8),
                            _CueSwitch(value: _hidden),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _SelectableDialogue extends StatelessWidget {
  const _SelectableDialogue({
    required this.speaker,
    required this.line,
    required this.selected,
    required this.hidden,
    required this.onTap,
  });

  final String speaker;
  final String line;
  final bool selected;
  final bool hidden;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: selected,
    label: '$speaker $line',
    child: Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                speaker,
                style: cue(14, color: CueColors.muted, weight: FontWeight.w600),
              ),
              const SizedBox(height: 3),
              Container(
                padding: hidden
                    ? const EdgeInsets.symmetric(horizontal: 4, vertical: 1)
                    : EdgeInsets.zero,
                decoration: hidden
                    ? BoxDecoration(
                        color: CueColors.mask,
                        borderRadius: BorderRadius.circular(4),
                      )
                    : null,
                child: Text(
                  line,
                  style:
                      cue(
                        15,
                        height: 1.65,
                        color: hidden ? Colors.transparent : CueColors.ink,
                        decoration: selected ? TextDecoration.underline : null,
                        spacing: -0.2,
                      ).copyWith(
                        decorationColor: hidden
                            ? CueColors.muted
                            : CueColors.lime,
                        decorationThickness: 2,
                        decorationStyle: TextDecorationStyle.solid,
                      ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _CueSwitch extends StatelessWidget {
  const _CueSwitch({required this.value});

  final bool value;

  @override
  Widget build(BuildContext context) => AnimatedContainer(
    duration: const Duration(milliseconds: 160),
    width: 36,
    height: 22,
    padding: const EdgeInsets.all(3),
    decoration: BoxDecoration(
      color: value ? CueColors.ink : CueColors.switchOff,
      borderRadius: BorderRadius.circular(12),
    ),
    child: AnimatedAlign(
      duration: const Duration(milliseconds: 160),
      alignment: value ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        width: 16,
        height: 16,
        decoration: const BoxDecoration(
          color: Colors.white,
          shape: BoxShape.circle,
        ),
      ),
    ),
  );
}

class _TakePreview extends StatelessWidget {
  const _TakePreview();

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: CueColors.paper,
      border: Border.all(color: CueColors.border),
      borderRadius: BorderRadius.circular(CueRadius.md),
    ),
    padding: const EdgeInsets.fromLTRB(18, 18, 18, 15),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    onboardingSampleTitle,
                    style: cue(14, color: CueColors.muted),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'S#1. ${onboardingSampleScenes.first.name}',
                    style: cue(16, weight: FontWeight.w600, height: 1.5),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        const _TakeRow(
          number: '02',
          time: '오늘 14:32',
          duration: '0:24',
          darker: false,
        ),
        const _TakeRow(
          number: '01',
          time: '오늘 14:28',
          duration: '0:27',
          darker: true,
        ),
        const SizedBox(height: 8),
        const _Rule(color: Color(0xFFD9D2C5)),
        const SizedBox(height: 11),
        Row(
          children: [
            const CueIcon('note', size: 18, color: CueColors.muted),
            const SizedBox(width: 10),
            Expanded(
              child: Text(onboardingSampleMemo, style: cue(14, height: 1.55)),
            ),
          ],
        ),
      ],
    ),
  );
}

class _TakeRow extends StatelessWidget {
  const _TakeRow({
    required this.number,
    required this.time,
    required this.duration,
    required this.darker,
  });

  final String number;
  final String time;
  final String duration;
  final bool darker;

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(minHeight: 70),
    decoration: const BoxDecoration(
      border: Border(top: BorderSide(color: Color(0xFFD9D2C5))),
    ),
    child: Row(
      children: [
        Container(
          width: 57,
          height: 46,
          decoration: BoxDecoration(
            color: darker ? const Color(0xFF3D4436) : const Color(0xFF272C24),
            borderRadius: BorderRadius.circular(CueRadius.sm),
          ),
          child: const Center(
            child: CueIcon(
              'play',
              size: 15,
              color: CueColors.green,
              filled: true,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('테이크 $number', style: cue(15, weight: FontWeight.w600)),
              const SizedBox(height: 3),
              Text(time, style: cue(13, color: CueColors.muted)),
            ],
          ),
        ),
        Text(duration, style: cue(13, color: CueColors.muted)),
      ],
    ),
  );
}

class _Rule extends StatelessWidget {
  const _Rule({this.color = CueColors.line});

  final Color color;

  @override
  Widget build(BuildContext context) =>
      SizedBox(height: 1, child: ColoredBox(color: color));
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
