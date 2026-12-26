import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../common/coach_marks.dart';
import '../common/widgets.dart';

enum ReaderTool {
  highlight('highlight', '형광펜'),
  underline('underline', '밑줄'),
  pen('edit', '손필기'),
  memo('comment', '대사 메모'),
  eraser('eraser', '지우개');

  const ReaderTool(this.icon, this.label);
  final String icon, label;
}

const readerHighlightColors = [
  Color(0xFFFBEF9B),
  Color(0xFFCDF29B),
  Color(0xFFFFCBD9),
  Color(0xFFBFE1F8),
];
/// At night: one lightness for all four, so none glares or fades into the page.
const _nightHighlightColors = [
  Color(0xFF5A5326),
  Color(0xFF44591F),
  Color(0xFF6B3345),
  Color(0xFF30546D),
];
Color readerHighlight(int i) =>
    CueColors.night ? _nightHighlightColors[i] : readerHighlightColors[i];

const readerPenColors = [
  Color(0xFF20221F),
  Color(0xFF315C9D),
  Color(0xFFB44946),
];

class ReaderTools extends StatelessWidget {
  const ReaderTools({
    super.key,
    required this.tool,
    required this.colorIndex,
    required this.penColorIndex,
    required this.penWidth,
    required this.onTool,
    required this.onColor,
    required this.onPenColor,
    required this.onPenWidth,
    required this.onUndo,
    required this.onRedo,
    this.tablet = false,
    this.coach,
  });
  final CoachTargets? coach;
  final ReaderTool? tool;
  final int colorIndex, penColorIndex;
  final double penWidth;
  final ValueChanged<ReaderTool> onTool;
  final ValueChanged<int> onColor, onPenColor;
  final ValueChanged<double> onPenWidth;
  final VoidCallback? onUndo, onRedo;
  final bool tablet;

  Future<void> _options(BuildContext context, ReaderTool item) async {
    final colors = item == ReaderTool.pen
        ? readerPenColors
        : readerHighlightColors;
    final labels = item == ReaderTool.pen
        ? ['검정', '파랑', '빨강']
        : ['노랑', '연두', '분홍', '하늘'];
    final box = context.findRenderObject()! as RenderBox;
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final rect = box.localToGlobal(Offset.zero, ancestor: overlay) & box.size;
    final result = await showMenu<int>(
      context: context,
      position: RelativeRect.fromRect(rect, Offset.zero & overlay.size),
      items: [
        for (var i = 0; i < colors.length; i++)
          PopupMenuItem(
            value: i,
            height: 48,
            child: Row(
              children: [
                Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    color: item == ReaderTool.pen
                        ? CueColors.flip(colors[i])
                        : readerHighlight(i),
                    shape: BoxShape.circle,
                    border: Border.all(color: CueColors.border),
                  ),
                ),
                const SizedBox(width: 12),
                Text(labels[i], style: cue(14)),
                if (i ==
                    (item == ReaderTool.pen ? penColorIndex : colorIndex)) ...[
                  const SizedBox(width: 22),
                  const Icon(Icons.check, size: 18),
                ],
              ],
            ),
          ),
        if (item == ReaderTool.pen) ...[
          const PopupMenuDivider(),
          for (var i = 0; i < 3; i++)
            PopupMenuItem(
              value: 10 + i,
              height: 48,
              child: Text(['가는 펜', '보통 펜', '굵은 펜'][i], style: cue(14)),
            ),
        ],
      ],
    );
    if (result == null) return;
    if (result >= 10) {
      onPenWidth([1.3, 2.1, 3.8][result - 10]);
    } else if (item == ReaderTool.pen) {
      onPenColor(result);
    } else {
      onColor(result);
    }
  }

  Widget _button(ReaderTool item) => Builder(
    key: switch (item) {
      ReaderTool.highlight => coach?[CoachPoint.highlight],
      ReaderTool.memo => coach?[CoachPoint.memo],
      ReaderTool.pen => coach?[CoachPoint.ink],
      _ => null,
    },
    builder: (context) {
      final selected = tool == item;
      final label = item.label;
      return Tooltip(
        message: label,
        child: Semantics(
          selected: selected,
          button: true,
          label: label,
          child: Material(
            color: selected ? CueColors.green : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
            child: InkWell(
              onTap: () => onTool(item),
              onLongPress:
                  item == ReaderTool.highlight || item == ReaderTool.pen
                  ? () {
                      if (!selected) onTool(item);
                      _options(context, item);
                    }
                  : null,
              borderRadius: BorderRadius.circular(9),
              child: SizedBox(
                width: 48,
                height: 48,
                child: Center(
                  child: item == ReaderTool.highlight
                      ? CueIcon(
                          'highlight',
                          size: 23,
                          filled: selected,
                          color: selected
                              ? readerHighlightColors[colorIndex]
                              : CueColors.ink,
                        )
                      : CueIcon(item.icon, size: 22, color: CueColors.ink),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );

  @override
  Widget build(BuildContext context) => Container(
    height: 68,
    decoration: BoxDecoration(
      color: CueColors.paper,
      border: Border(top: BorderSide(color: CueColors.line)),
    ),
    child: LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minWidth: (constraints.maxWidth - 12).clamp(0, double.infinity),
          ),
          child: Row(
            mainAxisAlignment: tablet
                ? MainAxisAlignment.center
                : MainAxisAlignment.spaceBetween,
            children: [
              for (final item in ReaderTool.values) _button(item),
              IconButton(
                tooltip: '실행 취소',
                constraints: const BoxConstraints.tightFor(
                  width: 48,
                  height: 48,
                ),
                padding: EdgeInsets.zero,
                onPressed: onUndo,
                icon: const Icon(Icons.undo, size: 22),
              ),
              IconButton(
                tooltip: '다시 실행',
                constraints: const BoxConstraints.tightFor(
                  width: 48,
                  height: 48,
                ),
                padding: EdgeInsets.zero,
                onPressed: onRedo,
                icon: const Icon(Icons.redo, size: 22),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
