import 'dart:math' as math;

import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/theme.dart';
import 'widgets.dart';

enum CoachPoint {
  selectItems('여러 개 선택하기', '항목을 길게 누르세요.'),
  selectTakes('테이크 선택', '비교할 테이크 두 개를 고르세요.'),
  edit('대본 수정하기', '대사나 지문을 눌러 수정하세요.'),
  split('씬 나누기', '문단 사이를 눌러 씬을 나누세요.'),
  merge('두 씬 합치기', '×를 눌러 위 씬과 합치세요.'),
  pick('내 대사 선택', '한 줄씩 고르거나 배역별로\n한 번에 선택할 수 있어요.'),
  tools('대본에 필기하기', '형광펜으로 표시하거나 직접 써 보세요.'),
  mic('상대역 음성', '길게 눌러 목소리를 바꾸세요.'),
  highlight('형광펜으로 표시하기', '길게 눌러 색을 바꾸고,\n반대로 그어 지우세요.'),
  memo('대사에 메모 남기기', '한 줄을 누르거나 원하는 부분을 드래그하세요.'),
  ink('자유 필기', '한 손가락으로 쓰고\n두 손가락으로 이동하세요.'),
  shootMic('상대역 음성', '길게 눌러 음성을 설정하세요.'),
  matchA('', '같은 대사에 재생 위치를 맞추세요.'),
  sound('', '소리를 들을 영상을 고르세요.'),
  matchB('', ''),
  hint('', '');

  const CoachPoint(this.title, this.body);
  final String title, body;
}

enum CoachGuide {
  selection([CoachPoint.selectItems]),
  takes([CoachPoint.selectTakes]),
  scene([CoachPoint.edit, CoachPoint.split, CoachPoint.merge]),
  reading([CoachPoint.pick, CoachPoint.tools, CoachPoint.mic]),
  tools([CoachPoint.highlight, CoachPoint.memo]),
  ink([CoachPoint.ink]),
  camera([CoachPoint.shootMic]),
  compare([CoachPoint.matchA, CoachPoint.sound]);

  const CoachGuide(this.steps);
  final List<CoachPoint> steps;
}

class CoachTargets {
  final _keys = <CoachPoint, GlobalKey>{};
  GlobalKey operator [](CoachPoint point) =>
      _keys.putIfAbsent(point, () => GlobalKey());
}

class CoachMarks extends StatefulWidget {
  const CoachMarks({
    super.key,
    required this.targets,
    required this.guide,
    required this.child,
    this.picked = 0,
    this.onBack,
  });
  final CoachTargets targets;
  final CoachGuide? guide;
  final Widget child;
  final int picked;
  final VoidCallback? onBack;

  static const _key = 'coach.seen.v1';

  static Future<void> reset(BuildContext context) async {
    try {
      await (await SharedPreferences.getInstance()).remove(_key);
      if (context.mounted) toast(context, '각 기능을 열면 안내가 다시 나와요.');
    } catch (_) {
      if (context.mounted) toast(context, '안내를 초기화하지 못했어요.');
    }
  }

  @override
  State<CoachMarks> createState() => _CoachMarksState();
}

class _CoachMarksState extends State<CoachMarks> {
  final _stack = GlobalKey();
  final _finished = <CoachGuide>{};
  SharedPreferences? _prefs;
  Map<CoachPoint, Rect> _boxes = {};
  List<CoachPoint> _steps = [];
  int _index = 0;
  int _request = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    MediaQuery.of(context);
    _schedule();
  }

  @override
  void didUpdateWidget(CoachMarks oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.guide != widget.guide) {
      _steps = [];
      _schedule();
    }
  }

  // Measure in this route's coordinates, including the list's visible clip.
  Rect? _measure(CoachPoint point, RenderBox stack) {
    final box = widget.targets[point].currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize || !box.attached) return null;
    var rect = box.localToGlobal(Offset.zero, ancestor: stack) & box.size;
    if (point == CoachPoint.edit) {
      // A pasted paragraph can be taller than the whole viewport.
      rect = Rect.fromLTWH(
        rect.left,
        rect.top,
        math.min(160, rect.width),
        math.min(38, rect.height),
      );
    }
    final RenderObject? viewport = RenderAbstractViewport.maybeOf(box);
    final bounds = viewport is RenderBox
        ? viewport.localToGlobal(Offset.zero, ancestor: stack) & viewport.size
        : Offset.zero & stack.size;
    return bounds.contains(rect.center) ? rect.intersect(bounds) : null;
  }

  Future<void> _schedule() async {
    final request = ++_request;
    final guide = widget.guide;
    if (guide == null || _finished.contains(guide)) return;
    try {
      _prefs ??= await SharedPreferences.getInstance();
    } catch (_) {
      return; // Don't block the screen if preferences aren't available.
    }
    final seen = _prefs!.getStringList(CoachMarks._key) ?? [];
    final pending = guide.steps.where((point) => !seen.contains(point.name));
    if (pending.isEmpty) return;
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted ||
        request != _request ||
        ModalRoute.isCurrentOf(context) == false ||
        MediaQuery.viewInsetsOf(context).bottom > 0) {
      return;
    }
    final stack = _stack.currentContext!.findRenderObject()! as RenderBox;
    final boxes = <CoachPoint, Rect>{};
    for (final point in [
      ...pending,
      if (guide == CoachGuide.compare) ...[CoachPoint.matchB, CoachPoint.hint],
    ]) {
      final rect = _measure(point, stack);
      if (rect != null) boxes[point] = rect;
    }
    final steps = pending.where(boxes.containsKey).toList();
    if (guide == CoachGuide.compare && boxes.length != pending.length + 2) {
      steps.clear();
    }
    if (_steps.isEmpty && steps.isEmpty) return;
    final current = _steps.isEmpty ? null : _steps[_index];
    setState(() {
      _index = math.max(0, steps.indexWhere((s) => s == current));
      _steps = steps;
      _boxes = boxes;
    });
  }

  Future<void> _close() async {
    if (_steps.isEmpty) return;
    ++_request;
    _finished.add(widget.guide!);
    final prefs = _prefs!;
    final seen = {
      ...?prefs.getStringList(CoachMarks._key),
      for (final step in _steps) step.name,
    };
    setState(() => _steps = []);
    try {
      await prefs.setStringList(CoachMarks._key, seen.toList());
    } catch (_) {
      // Closing the guide must still work if the device is out of space.
    }
  }

  void _next() {
    if (_index + 1 == _steps.length) {
      _close();
    } else {
      setState(() => _index++);
    }
  }

  @override
  Widget build(BuildContext context) {
    final active = _steps.isNotEmpty;
    return PopScope(
      canPop: !active && widget.onBack == null,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (active) {
          _close();
        } else {
          widget.onBack?.call();
        }
      },
      child: Stack(
        key: _stack,
        fit: StackFit.expand,
        children: [
          ExcludeFocus(
            excluding: active,
            child: ExcludeSemantics(excluding: active, child: widget.child),
          ),
          if (active) ...[
            const ModalBarrier(
              dismissible: false,
              barrierSemanticsDismissible: false,
            ),
            _overlay(context, _steps[_index]),
          ],
        ],
      ),
    );
  }

  Widget _overlay(BuildContext context, CoachPoint step) {
    final compare = widget.guide == CoachGuide.compare;
    final rect = _boxes[step]!;
    final targets = [
      rect,
      if (step == CoachPoint.matchA) _boxes[CoachPoint.matchB]!,
    ];
    final picked = step == CoachPoint.pick && widget.picked > 0;
    final title = picked ? '내 대사 ${widget.picked}줄' : step.title;
    final text = picked ? '여기서 대사를 다시 고를 수 있어요.' : step.body;
    final dots = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (int i = 0; i < _steps.length; i++)
          Container(
            width: i == _index ? 16 : 6,
            height: 6,
            margin: const EdgeInsets.only(right: 5),
            decoration: BoxDecoration(
              color: i == _index
                  ? (compare ? CueColors.lime : CueColors.deepGreen)
                  : (compare ? Colors.white38 : CueColors.border),
              borderRadius: BorderRadius.circular(3),
            ),
          ),
      ],
    );
    final close = CueIconButton(
      'close',
      tooltip: '안내 닫기',
      size: 16,
      extent: 48,
      color: compare ? Colors.white : CueColors.muted,
      onPressed: _close,
    );
    final next = TextButton(
      onPressed: _next,
      style: TextButton.styleFrom(
        backgroundColor: CueColors.lime,
        foregroundColor: CueColors.onLime,
        minimumSize: Size(compare ? 54 : 76, compare ? 34 : 40),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            _index + 1 == _steps.length ? '확인' : '다음',
            style: cue(14, weight: FontWeight.w600, color: CueColors.onLime),
          ),
          if (_index + 1 < _steps.length && !compare) ...[
            const SizedBox(width: 6),
            const CueIcon('arrow', size: 11, color: CueColors.onLime),
          ],
        ],
      ),
    );
    return Material(
      type: MaterialType.transparency,
      child: Semantics(
        container: true,
        liveRegion: true,
        label: '${_steps.length}단계 중 ${_index + 1}단계',
        child: CustomPaint(
          painter: _FocusPainter(targets, step, compare),
          child: LayoutBuilder(
            builder: (context, constraints) {
              if (compare) {
                final hint = _boxes[CoachPoint.hint]!;
                return Stack(
                  children: [
                    Positioned.fromRect(
                      rect: hint,
                      child: ColoredBox(
                        color: CueColors.dark,
                        child: Row(
                          children: [
                            Expanded(
                              child: SingleChildScrollView(
                                child: Text(
                                  text,
                                  style: cue(
                                    14,
                                    height: 1.3,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ),
                            if (hint.width > 440) dots,
                            const SizedBox(width: 8),
                            next,
                            close,
                          ],
                        ),
                      ),
                    ),
                  ],
                );
              }
              final area = MediaQuery.paddingOf(context)
                  .deflateRect(Offset.zero & constraints.biggest)
                  .deflate(12);
              final above = rect.center.dy > area.center.dy;
              final width = math.min(300.0, area.width);
              final left = (rect.center.dx - width / 2).clamp(
                area.left,
                area.right - width,
              );
              final edge = above ? rect.top - 16 : rect.bottom + 16;
              final pointer = rect.center.dx.clamp(
                left + 20,
                left + width - 20,
              );
              return Stack(
                children: [
                  Positioned(
                    left: pointer - 7,
                    top: edge - 7,
                    child: Transform.rotate(
                      angle: math.pi / 4,
                      child: ColoredBox(
                        color: CueColors.surface,
                        child: const SizedBox.square(dimension: 14),
                      ),
                    ),
                  ),
                  Positioned(
                    left: left,
                    width: width,
                    top: above ? null : edge,
                    bottom: above ? constraints.maxHeight - edge : null,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: math.max(
                          0,
                          above ? edge - area.top : area.bottom - edge,
                        ),
                      ),
                      child: Material(
                        color: CueColors.surface,
                        borderRadius: BorderRadius.circular(16),
                        clipBehavior: Clip.antiAlias,
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.fromLTRB(18, 8, 8, 10),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      title,
                                      style: cue(
                                        18,
                                        weight: FontWeight.w700,
                                        color: CueColors.ink,
                                      ),
                                    ),
                                  ),
                                  close,
                                ],
                              ),
                              Padding(
                                padding: const EdgeInsets.only(right: 10),
                                child: Text(
                                  text,
                                  style: cue(
                                    15,
                                    height: 1.45,
                                    color: CueColors.ink,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 10),
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: Row(
                                  children: [dots, const Spacer(), next],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _FocusPainter extends CustomPainter {
  _FocusPainter(this.targets, this.step, this.compare);
  final List<Rect> targets;
  final CoachPoint step;
  final bool compare;

  @override
  void paint(Canvas canvas, Size size) {
    final mask = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size);
    final ring = Paint()
      ..color = CueColors.lime
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    final round = [
      CoachPoint.tools,
      CoachPoint.mic,
      CoachPoint.merge,
    ].contains(step);
    final holes = [
      for (final target in targets)
        RRect.fromRectAndRadius(
          target.inflate(2),
          Radius.circular(round ? 28 : 12),
        ),
    ];
    holes.forEach(mask.addRRect);
    canvas.drawPath(
      mask,
      Paint()
        ..color = compare ? const Color(0x89060905) : const Color(0x85141914),
    );
    for (final hole in holes) {
      canvas.drawRRect(hole, ring);
    }
    if (step == CoachPoint.edit) {
      final r = targets.first;
      canvas.drawLine(
        r.topLeft + const Offset(1, 5),
        r.bottomLeft + const Offset(1, -5),
        Paint()
          ..color = CueColors.deepGreen
          ..strokeWidth = 2,
      );
    }
    if (step == CoachPoint.split) {
      final r = targets.first;
      final c = r.center;
      for (var x = r.left + 10; x < r.right - 10; x += 9) {
        canvas.drawLine(Offset(x, c.dy), Offset(x + 4, c.dy), ring);
      }
      canvas.drawCircle(c, 11, Paint()..color = CueColors.lime);
      ring.color = CueColors.onLime;
      canvas.drawLine(c - const Offset(5, 0), c + const Offset(5, 0), ring);
      canvas.drawLine(c - const Offset(0, 5), c + const Offset(0, 5), ring);
    }
  }

  @override
  bool shouldRepaint(_FocusPainter oldDelegate) => true;
}
