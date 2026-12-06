import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/theme.dart';
import '../common/widgets.dart';

const onboardedKey = 'onboarding.done';

/// Whether the first-run pages were already seen. main() reads the device
/// flag before the first frame and overrides this.
final onboardedProvider = Provider<bool>((ref) => true);

class _Page {
  const _Page({required this.shot, required this.title, required this.sub, required this.callout, required this.calloutAt});
  final String shot; // assets/onboarding/<shot>.png, a real app screen
  final String title;
  final String sub;
  final Widget callout;
  final Alignment calloutAt; // where the callout floats over the screen
}

final _pages = [
  _Page(shot: 'upload', title: '대본을 올리면 씬이 나뉘어요', sub: '한글, PDF, 사진, 복사한 글 모두 올릴 수 있어요', callout: const _SceneCallout(), calloutAt: const Alignment(0.9, 0.55)),
  _Page(shot: 'reading', title: '연습할 대사를 골라 가리고 읽어요', sub: '형광펜을 긋고 대사 위에 메모를 남겨요', callout: const _MemoCallout(), calloutAt: const Alignment(-0.9, 0.75)),
  _Page(shot: 'takes', title: '찍고, 모니터링하고, 비교해요', sub: '두 테이크를 나란히 놓고 같이 재생해요', callout: const _CompareCallout(), calloutAt: const Alignment(0.85, 0.6)),
  _Page(shot: 'notes', title: '메모와 테이크는 노트에 모여요', sub: '날짜별로, 대본별로 다시 찾아봐요', callout: const _NoteCallout(), calloutAt: const Alignment(-0.85, 0.7)),
];

/// First run only: four pages, each a real screen of the app with one detail
/// lifted out of it, then a title and one line.
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key});
  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  final _pager = PageController();
  int _page = 0;

  @override
  void dispose() {
    _pager.dispose();
    super.dispose();
  }

  Future<void> _finish() async {
    try {
      await (await SharedPreferences.getInstance()).setBool(onboardedKey, true);
    } catch (_) {} // without storage the pages just show again next launch
    if (mounted) context.go('/');
  }

  void _next() {
    if (_page == _pages.length - 1) {
      _finish();
    } else {
      _pager.nextPage(duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
    }
  }

  @override
  Widget build(BuildContext context) {
    final last = _page == _pages.length - 1;
    return Scaffold(
      backgroundColor: Colors.white,
      body: Stack(
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: PageView.builder(controller: _pager, itemCount: _pages.length, onPageChanged: (i) => setState(() => _page = i), itemBuilder: (context, i) => _PageView(_pages[i])),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var i = 0; i < _pages.length; i++)
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      curve: Curves.easeOut,
                      margin: const EdgeInsets.symmetric(horizontal: 2.5),
                      width: i == _page ? 16 : 6,
                      height: 6,
                      decoration: BoxDecoration(color: i == _page ? CueColors.ink : const Color(0xFFD5D9D0), borderRadius: BorderRadius.circular(3)),
                    ),
                ],
              ),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
                  child: CueButton.primary(last ? '시작하기' : '다음', onPressed: _next),
                ),
              ),
            ],
          ),
          // Skip sits over the grey area, top right.
          if (!last)
            Positioned(
              top: 0,
              right: 8,
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: BarTextButton('건너뛰기', onPressed: _finish),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _PageView extends StatelessWidget {
  const _PageView(this.p);
  final _Page p;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Expanded(
        child: Container(
          color: CueColors.field,
          child: SafeArea(
            bottom: false,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                // The phone: a real screen, cut off at the bottom like it continues.
                Positioned(
                  left: 48,
                  right: 48,
                  top: 48,
                  bottom: 0,
                  child: Container(
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
                      border: Border.all(color: const Color(0xFFE2E5DE)),
                      boxShadow: const [BoxShadow(color: Color(0x1420221F), blurRadius: 24, offset: Offset(0, 8))],
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Image.asset('assets/onboarding/${p.shot}.png', fit: BoxFit.fitWidth, alignment: Alignment.topCenter, excludeFromSemantics: true),
                  ),
                ),
                // Fade the bottom edge into the grey.
                const Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  height: 70,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x00F4F5F1), CueColors.field]),
                    ),
                  ),
                ),
                Align(
                  alignment: p.calloutAt,
                  child: Padding(padding: const EdgeInsets.symmetric(horizontal: 22), child: p.callout),
                ),
              ],
            ),
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 30, 24, 22),
        child: Column(
          children: [
            Text(
              p.title,
              textAlign: TextAlign.center,
              style: cue(21, weight: FontWeight.w700, height: 1.4, spacing: -0.8),
            ),
            const SizedBox(height: 8),
            Text(
              p.sub,
              textAlign: TextAlign.center,
              style: cue(15, color: CueColors.muted, height: 1.6),
            ),
          ],
        ),
      ),
    ],
  );
}

/// White card with a lime edge, lifted above the screen behind it.
class _Callout extends StatelessWidget {
  const _Callout({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: CueColors.lime, width: 2),
      boxShadow: const [BoxShadow(color: Color(0x2420221F), blurRadius: 20, offset: Offset(0, 8))],
    ),
    child: child,
  );
}

class _SceneCallout extends StatelessWidget {
  const _SceneCallout();
  @override
  Widget build(BuildContext context) => _Callout(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (no, name) in [('01', '대기실, 오전'), ('02', '복도, 오후')])
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(no, style: cue(12, weight: FontWeight.w600, color: CueColors.muted)),
                const SizedBox(width: 12),
                Text(name, style: cue(15, weight: FontWeight.w500)),
              ],
            ),
          ),
      ],
    ),
  );
}

class _MemoCallout extends StatelessWidget {
  const _MemoCallout();
  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 250),
    child: _Callout(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.only(left: 9),
            decoration: const BoxDecoration(
              border: Border(left: BorderSide(color: Color(0x7020221F), width: 2)),
            ),
            child: Text('다 붙으면 되죠.', style: cue(15, weight: FontWeight.w600)),
          ),
          const SizedBox(height: 8),
          Text('지아 긴장 풀어 주려고 일부러 가볍게', style: cue(13.5, height: 1.6)),
        ],
      ),
    ),
  );
}

class _CompareCallout extends StatelessWidget {
  const _CompareCallout();
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.end,
    mainAxisSize: MainAxisSize.min,
    children: [
      _Callout(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('테이크 01', style: cue(15, weight: FontWeight.w600)),
            const SizedBox(width: 6),
            const CueIcon('star', size: 15, filled: true),
            const SizedBox(width: 10),
            Text(
              '베스트',
              style: cue(13, color: CueColors.deepGreen, weight: FontWeight.w600),
            ),
          ],
        ),
      ),
      const SizedBox(height: 10),
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        decoration: BoxDecoration(
          color: CueColors.ink,
          borderRadius: BorderRadius.circular(14),
          boxShadow: const [BoxShadow(color: Color(0x3320221F), blurRadius: 18, offset: Offset(0, 8))],
        ),
        child: Text(
          '비교하기 2/2',
          style: cue(14, weight: FontWeight.w600, color: Colors.white),
        ),
      ),
    ],
  );
}

class _NoteCallout extends StatelessWidget {
  const _NoteCallout();
  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 270),
    child: _Callout(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('오늘', style: cue(14, weight: FontWeight.w700)),
          const SizedBox(height: 10),
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                decoration: BoxDecoration(color: const Color(0xFFEFF0EB), borderRadius: BorderRadius.circular(6)),
                child: Text('0:00', style: cue(12)),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Text('들어가기 전 숨이 너무 길다', style: cue(13.5, weight: FontWeight.w500)),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}

/// Reads the first-run flag; a broken store counts as already onboarded.
Future<bool> readOnboarded() async {
  try {
    return (await SharedPreferences.getInstance()).getBool(onboardedKey) ?? false;
  } catch (_) {
    return true;
  }
}
