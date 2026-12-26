import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import 'cue_icon.dart';

export 'cue_icon.dart';

void toast(BuildContext context, String message) {
  final m = ScaffoldMessenger.of(context);
  m.hideCurrentSnackBar();
  m.showSnackBar(
    SnackBar(content: Text(message), duration: const Duration(seconds: 3)),
  );
}

/// A toast with one action. The caller closes the bar when the action no
/// longer applies.
ScaffoldFeatureController<SnackBar, SnackBarClosedReason> actionToast(
  BuildContext context,
  String message,
  String action,
  VoidCallback onAction,
) {
  // Nothing may queue ahead: the returned controller only closes the bar on show.
  final m = ScaffoldMessenger.of(context)
    ..clearSnackBars()
    ..removeCurrentSnackBar();
  return m.showSnackBar(
    SnackBar(
      content: Text(message),
      duration: const Duration(seconds: 5),
      persist: false,
      action: SnackBarAction(label: action, onPressed: onAction),
    ),
  );
}

/// Wordmark: script "Cue" over a brush highlighter stroke. [size] is the old type size; the art is 1.1x as tall.
class CueLogo extends StatelessWidget {
  const CueLogo({super.key, this.size = 36});
  final double size;
  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Cue',
    child: CueWordmark(width: size * 1.1 * CueWordmark.aspect),
  );
}

/// The two logo layers. [brush] wipes the highlighter in from the left,
/// [ink] fades the letters in. At night the letters are light, and dark
/// where the highlighter crosses them, like ink under a real highlighter.
class CueWordmark extends StatefulWidget {
  const CueWordmark({super.key, required this.width, this.ink = 1, this.brush = 1});
  final double width;
  final double ink;
  final double brush;

  static const aspect = 151.0 / 72.4;
  static PictureInfo? _brush;
  static PictureInfo? _letters;

  static Future<void> load() async {
    _brush ??= await vg.loadPicture(const SvgAssetLoader('assets/brand/cue-logo-brush.svg'), null);
    _letters ??= await vg.loadPicture(const SvgAssetLoader('assets/brand/cue-logo-ink.svg'), null);
  }

  @override
  State<CueWordmark> createState() => _CueWordmarkState();
}

class _CueWordmarkState extends State<CueWordmark> {
  @override
  void initState() {
    super.initState();
    if (CueWordmark._letters == null) CueWordmark.load().then((_) => mounted ? setState(() {}) : null);
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: widget.width,
    height: widget.width / CueWordmark.aspect,
    child: CueWordmark._letters == null
        ? null
        : CustomPaint(painter: _WordmarkPainter(widget.ink, widget.brush, CueColors.ink, CueColors.night)),
  );
}

class _WordmarkPainter extends CustomPainter {
  _WordmarkPainter(this.ink, this.brush, this.color, this.knockout);
  final double ink;
  final double brush;
  final Color color;
  final bool knockout;

  @override
  void paint(Canvas canvas, Size size) {
    final b = CueWordmark._brush!;
    final l = CueWordmark._letters!;
    canvas.scale(size.width / b.size.width);
    final bounds = Offset.zero & b.size;
    void drawBrush() {
      canvas.save();
      canvas.clipRect(Rect.fromLTWH(0, 0, b.size.width * brush, b.size.height));
      canvas.drawPicture(b.picture);
      canvas.restore();
    }

    void drawLetters(Color c, [BlendMode mode = BlendMode.srcOver]) {
      canvas.saveLayer(bounds, Paint()
        ..blendMode = mode
        ..colorFilter = ColorFilter.mode(c.withValues(alpha: ink), BlendMode.srcIn));
      canvas.drawPicture(l.picture);
      canvas.restore();
    }

    drawBrush();
    if (ink == 0) return;
    drawLetters(color);
    if (!knockout) return;
    canvas.saveLayer(bounds, Paint());
    drawBrush();
    drawLetters(CueColors.onLime, BlendMode.srcIn);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_WordmarkPainter old) =>
      old.ink != ink || old.brush != brush || old.color != color || old.knockout != knockout;
}

/// `.icon-btn`: 44×44 round hit area around a line icon.
class CueIconButton extends StatelessWidget {
  const CueIconButton(
    this.icon, {
    super.key,
    required this.tooltip,
    this.semanticLabel,
    this.selected,
    this.onPressed,
    this.size = 22,
    this.color,
    this.filled = false,
    this.extent = 48,
    this.background,
  });
  final String icon;
  final String tooltip;
  final String? semanticLabel;
  final bool? selected;
  final VoidCallback? onPressed;
  final double size;
  final Color? color;
  final bool filled;
  final double extent;
  final Color? background;

  @override
  Widget build(BuildContext context) {
    final c = color ?? IconTheme.of(context).color ?? CueColors.ink;
    return Tooltip(
      message: tooltip,
      excludeFromSemantics: true,
      child: Semantics(
        button: true,
        enabled: onPressed != null,
        label: semanticLabel ?? tooltip,
        selected: selected,
        child: Material(
          color: background ?? Colors.transparent,
          shape: background == null
              ? const CircleBorder()
              : RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(CueRadius.sm),
                ),
          child: InkWell(
            customBorder: background == null
                ? const CircleBorder()
                : RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(CueRadius.sm),
                  ),
            onTap: onPressed,
            child: SizedBox(
              width: extent,
              height: extent,
              child: Center(
                child: Opacity(
                  opacity: onPressed == null ? 0.3 : 1,
                  child: CueIcon(icon, size: size, color: c, filled: filled),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// `.bar`: 56px top bar with back button, title (+ sub) and actions.
class CueBar extends StatelessWidget implements PreferredSizeWidget {
  const CueBar({
    super.key,
    required this.title,
    this.sub,
    this.titleWidget,
    this.actions = const [],
    this.onBack,
    this.dark = false,
    this.height = 56,
  });
  final String title;
  final String? sub;
  final Widget? titleWidget;
  final List<Widget> actions;
  final VoidCallback? onBack;
  final bool dark;
  final double height;

  @override
  Size get preferredSize => Size.fromHeight(height);

  @override
  Widget build(BuildContext context) {
    final fg = dark ? Colors.white : CueColors.ink;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: dark || CueColors.night ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      child: Material(
        color: dark ? CueColors.dark : CueColors.paper,
        child: SafeArea(
          bottom: false,
          child: Container(
            height: height,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: dark ? const Color(0x14FFFFFF) : CueColors.line,
                ),
              ),
            ),
            child: Row(
              children: [
                CueIconButton(
                  'back',
                  tooltip: '뒤로',
                  color: fg,
                  onPressed:
                      onBack ??
                      () => context.canPop() ? context.pop() : context.go('/'),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child:
                      titleWidget ??
                      Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: title,
                              style: cue(
                                17,
                                weight: FontWeight.w600,
                                spacing: -0.5,
                                color: fg,
                              ),
                            ),
                            if (sub != null)
                              TextSpan(
                                text: '  $sub',
                                style: cue(
                                  13,
                                  color: dark
                                      ? CueColors.onDark
                                      : CueColors.muted,
                                ),
                              ),
                          ],
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                ),
                ...actions,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// `.bar .text-btn`
class BarTextButton extends StatelessWidget {
  const BarTextButton(this.label, {super.key, required this.onPressed});
  final String label;
  final VoidCallback? onPressed;
  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onPressed,
    borderRadius: BorderRadius.circular(CueRadius.sm),
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 44),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Center(
          child: Text(label, style: cue(15, weight: FontWeight.w600)),
        ),
      ),
    ),
  );
}

/// `.app-head`: tab-root header with a large title (or the logo) and one trailing control.
class AppHead extends StatelessWidget {
  const AppHead({super.key, this.title, this.logo = false, this.trailing});
  final String? title;
  final bool logo;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(minHeight: 72),
    padding: const EdgeInsets.fromLTRB(22, 10, 14, 14),
    child: Row(
      children: [
        Expanded(
          child: logo
              ? const Align(
                  alignment: Alignment.centerLeft,
                  child: CueLogo(size: 32),
                )
              : Text(
                  title ?? '',
                  style: cue(28, weight: FontWeight.w800, spacing: -1.2),
                ),
        ),
        ?trailing,
      ],
    ),
  );
}

enum CueButtonKind { normal, primary, dark, destructive }

/// `.btn` / `.btn.primary` / `.btn.dark`: 48px, radius 12, full width.
class CueButton extends StatelessWidget {
  const CueButton(
    this.label, {
    super.key,
    this.onPressed,
    this.kind = CueButtonKind.normal,
    this.icon,
    this.height = 48,
    this.fontSize = 15,
  });
  final String label;
  final VoidCallback? onPressed;
  final CueButtonKind kind;
  final String? icon;
  final double height;
  final double fontSize;

  const CueButton.primary(
    this.label, {
    super.key,
    this.onPressed,
    this.icon,
    this.height = 48,
    this.fontSize = 15,
  }) : kind = CueButtonKind.primary;

  @override
  Widget build(BuildContext context) {
    final (bg, border, fg) = switch (kind) {
      CueButtonKind.normal => (CueColors.surface, CueColors.border, CueColors.ink),
      CueButtonKind.primary => (CueColors.lime, CueColors.lime, CueColors.onLime),
      CueButtonKind.dark => (CueColors.ink, CueColors.ink, CueColors.onInk),
      CueButtonKind.destructive => (CueColors.surface, CueColors.error, CueColors.error),
    };
    final r = BorderRadius.circular(CueRadius.md);
    return Semantics(
      button: true,
      enabled: onPressed != null,
      child: Opacity(
        opacity: onPressed != null ? 1 : CueColors.night ? 0.6 : 0.4,
        child: Material(
          color: bg,
          shape: RoundedRectangleBorder(
            borderRadius: r,
            side: BorderSide(color: border),
          ),
          child: InkWell(
            borderRadius: r,
            onTap: onPressed,
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: height),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (icon != null) ...[
                      CueIcon(icon!, size: 18, color: fg),
                      const SizedBox(width: 6),
                    ],
                    Flexible(
                      child: Text(
                        label,
                        textAlign: TextAlign.center,
                        style: cue(
                          fontSize,
                          weight: kind == CueButtonKind.normal
                              ? FontWeight.w500
                              : FontWeight.w600,
                          color: fg,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// `.foot`: bottom action area (optional small note above the buttons).
class FootBar extends StatelessWidget {
  const FootBar({super.key, required this.children, this.note});
  final List<Widget> children;
  final Widget? note;

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: CueColors.paper,
      border: Border(top: BorderSide(color: CueColors.line)),
    ),
    child: SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 12, 22, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (note != null)
              Padding(padding: const EdgeInsets.only(bottom: 10), child: note),
            Row(
              children: [
                for (var i = 0; i < children.length; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  Expanded(child: children[i]),
                ],
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

class CueSearchField extends StatelessWidget {
  const CueSearchField({super.key, required this.controller, required this.hint, required this.onChanged, this.trailing = const []});
  final TextEditingController controller;
  final String hint;
  final ValueChanged<String> onChanged;

  /// List controls that share the field's line.
  final List<Widget> trailing;

  @override
  Widget build(BuildContext context) => Container(
    height: 48,
    padding: const EdgeInsets.only(left: 2),
    decoration: BoxDecoration(border: Border(bottom: BorderSide(color: CueColors.ink, width: 1.2))),
    child: Row(children: [
      const CueIcon('search', size: 19),
      const SizedBox(width: 10),
      Expanded(
        child: TextField(
          controller: controller,
          onChanged: onChanged,
          textInputAction: TextInputAction.search,
          style: cue(14),
          decoration: InputDecoration(
            border: InputBorder.none,
            isDense: true,
            hintText: hint,
            hintStyle: cue(14, color: CueColors.flip(const Color(0xFF9A9E96))),
          ),
        ),
      ),
      if (controller.text.isNotEmpty)
        CueIconButton('close', tooltip: '검색어 지우기', size: 18, onPressed: () {
          controller.clear();
          onChanged('');
        }),
      ...trailing,
    ]),
  );
}

/// `.field`: label above a bordered input.
class CueField extends StatelessWidget {
  const CueField({
    super.key,
    required this.label,
    required this.controller,
    this.error,
    this.hint,
    this.minLines,
    this.maxLines = 1,
    this.fieldKey,
    this.autofocus = false,
    this.suffix,
    this.onChanged,
  });
  final String label;
  final TextEditingController controller;
  final String? error;
  final String? hint;
  final int? minLines;
  final int? maxLines;
  final Key? fieldKey;
  final bool autofocus;
  final String? suffix;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 6, bottom: 18),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, style: cue(13, color: CueColors.muted)),
        const SizedBox(height: 7),
        TextField(
          key: fieldKey,
          controller: controller,
          autofocus: autofocus,
          onChanged: onChanged,
          minLines: minLines,
          maxLines: maxLines,
          style: maxLines == 1 ? cue(15) : cue(14.5, height: 1.85),
          decoration: cueInput(hint: hint, suffix: suffix),
        ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(error!, style: cue(13, color: CueColors.error)),
          ),
      ],
    ),
  );
}

InputDecoration cueInput({String? hint, String? suffix, bool dark = false}) {
  final border = OutlineInputBorder(
    borderRadius: BorderRadius.circular(CueRadius.sm),
    borderSide: BorderSide(
      color: dark ? const Color(0x55FFFFFF) : CueColors.border,
    ),
  );
  return InputDecoration(
    hintText: hint,
    hintStyle: cue(
      15,
      color: dark ? CueColors.onDark : CueColors.flip(const Color(0xFF9A9E96)),
    ),
    suffixText: suffix,
    suffixStyle: cue(15, color: CueColors.muted),
    isDense: true,
    filled: true,
    fillColor: dark ? const Color(0xFF202320) : CueColors.surface,
    contentPadding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
    border: border,
    enabledBorder: border,
    focusedBorder: border.copyWith(
      borderSide: BorderSide(
        color: dark ? CueColors.lime : CueColors.ink,
        width: 1.5,
      ),
    ),
  );
}

/// `.badge`: file type tag.
class CueBadge extends StatelessWidget {
  const CueBadge(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
    decoration: BoxDecoration(
      color: CueColors.badge,
      borderRadius: BorderRadius.circular(6),
    ),
    child: Text(
      text,
      style: cue(
        10.5,
        weight: FontWeight.w600,
        spacing: 0.4,
        color: CueColors.flip(const Color(0xFF4B5048)),
      ),
    ),
  );
}

/// `.row-link`: icon, two lines, chevron; bottom hairline.
class RowLink extends StatelessWidget {
  const RowLink({
    super.key,
    required this.icon,
    required this.title,
    required this.sub,
    this.onTap,
    this.iconFilled = false,
  });
  final String icon;
  final String title;
  final String sub;
  final VoidCallback? onTap;
  final bool iconFilled;
  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    child: Container(
      padding: const EdgeInsets.symmetric(vertical: 16),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: CueColors.line)),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 36,
            height: 40,
            child: Center(
              child: CueIcon(
                icon,
                filled: iconFilled,
                size: iconFilled ? 18 : 22,
              ),
            ),
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: cue(15, weight: FontWeight.w500, spacing: -0.4),
                ),
                const SizedBox(height: 5),
                Text(
                  sub,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: cue(13.5, color: CueColors.muted),
                ),
              ],
            ),
          ),
          const CueIcon('arrow', size: 12),
        ],
      ),
    ),
  );
}

/// `.switch` in the reading tools: 38×22 track, lime knob on ink when on.
class CueSwitch extends StatelessWidget {
  const CueSwitch({
    super.key,
    required this.title,
    this.sub,
    required this.value,
    this.onChanged,
  });
  final String title;
  final String? sub;
  final bool value;
  final ValueChanged<bool>? onChanged;
  @override
  Widget build(BuildContext context) => Semantics(
    toggled: value,
    enabled: onChanged != null,
    label: title,
    child: InkWell(
      borderRadius: BorderRadius.circular(CueRadius.sm),
      onTap: onChanged == null ? null : () => onChanged!(!value),
      child: Opacity(
        opacity: onChanged == null ? 0.45 : 1,
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Row(
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                curve: Curves.easeOut,
                width: 38,
                height: 22,
                padding: const EdgeInsets.all(3),
                alignment: value ? Alignment.centerRight : Alignment.centerLeft,
                decoration: BoxDecoration(
                  color: CueColors.switchOff,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Container(
                  width: 16,
                  height: 16,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: CueColors.switchThumb(value),
                  ),
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style: cue(13.5, weight: FontWeight.w600, height: 1.3),
                    ),
                    if (sub != null)
                      Text(
                        sub!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: cue(12, color: CueColors.muted, height: 1.3),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// `.sheet`: bottom sheet with a grab handle, 22px top corners.
Future<T?> showCueSheet<T>(
  BuildContext context,
  Widget Function(BuildContext) builder, {
  // Dragging a sheet down skips PopScope, so a sheet that asks before it
  // closes turns it off.
  bool drag = true,
}) => showModalBottomSheet<T>(
  context: context,
  enableDrag: drag,
  // Over the tab bar, not under it.
  useRootNavigator: true,
  isScrollControlled: true,
  useSafeArea: true,
  backgroundColor: CueColors.night ? CueColors.surface : CueColors.paper,
  barrierColor: CueColors.night ? const Color(0x99000000) : const Color(0x5920221F),
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
  ),
  constraints: const BoxConstraints(maxWidth: 520),
  builder: (c) => Padding(
    padding: EdgeInsets.fromLTRB(
      20,
      8,
      20,
      // useSafeArea covers only the top and sides. Bottom padding shrinks
      // as the keyboard covers the navigation bar.
      22 + MediaQuery.viewInsetsOf(c).bottom + MediaQuery.paddingOf(c).bottom,
    ),
    child: SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (drag)
            Center(
              child: Container(
                width: 38,
                height: 4,
                margin: const EdgeInsets.only(top: 4, bottom: 12),
                decoration: BoxDecoration(
                  color: CueColors.switchOff,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            )
          else
            const SizedBox(height: 12),
          builder(c),
        ],
      ),
    ),
  ),
);

/// `.sheet h2`
class SheetTitle extends StatelessWidget {
  const SheetTitle(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Text(text, style: cue(17, weight: FontWeight.w600)),
  );
}

/// `.sheet .opt`: 50px row, optional icon, ✓ when checked.
class SheetOption extends StatelessWidget {
  const SheetOption(
    this.label, {
    super.key,
    this.icon,
    this.onTap,
    this.checked = false,
    this.trailing,
    this.last = false,
    this.color,
  });
  final String label;
  final String? icon;
  final VoidCallback? onTap;
  final bool checked;
  final Widget? trailing;
  final bool last;
  final Color? color;
  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    child: Container(
      constraints: const BoxConstraints(minHeight: 50),
      decoration: BoxDecoration(
        border: last
            ? null
            : Border(bottom: BorderSide(color: CueColors.line)),
      ),
      child: Row(
        children: [
          if (icon != null) ...[
            CueIcon(icon!, size: 19, color: color ?? CueColors.muted),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Text(
              label,
              style: cue(
                15,
                weight: checked ? FontWeight.w600 : FontWeight.w400,
                color: color,
              ),
            ),
          ),
          ?trailing,
          if (checked) Text('✓', style: cue(15, color: CueColors.deepGreen)),
        ],
      ),
    ),
  );
}

/// `.check`: checkbox row inside sheets and dialogs.
class CueCheck extends StatelessWidget {
  const CueCheck({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
  });
  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;
  @override
  Widget build(BuildContext context) => InkWell(
    onTap: () => onChanged(!value),
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 44),
      child: Row(
        children: [
          SizedBox(
            width: 24,
            height: 24,
            child: Checkbox(
              value: value,
              onChanged: (v) => onChanged(v!),
              activeColor: CueColors.night ? CueColors.lime : CueColors.ink,
              checkColor: CueColors.night ? CueColors.onLime : CueColors.lime,
              side: BorderSide(color: CueColors.border, width: 1.5),
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ),
          const SizedBox(width: 9),
          Expanded(child: Text(label, style: cue(14))),
        ],
      ),
    ),
  );
}

/// Asks for a non-blank text. Returns the trimmed value, or null when cancelled.
Future<String?> promptText(
  BuildContext context, {
  required String title,
  required String initial,
  String? hint,
  String? suffix,
}) {
  final ctrl = TextEditingController(text: initial);
  String? error;
  return showCueSheet<String>(
    context,
    (c) => StatefulBuilder(
      builder: (c, set) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          SheetTitle(title),
          TextField(
            controller: ctrl,
            autofocus: true,
            style: cue(15),
            decoration: cueInput(suffix: suffix),
          ),
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(error!, style: cue(13, color: CueColors.error)),
            ),
          if (hint != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(hint, style: cue(13, color: CueColors.muted)),
            ),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: CueButton('취소', onPressed: () => Navigator.pop(c)),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: CueButton.primary(
                  '저장',
                  onPressed: () {
                    final v = ctrl.text.trim();
                    if (v.isEmpty) return set(() => error = '내용을 입력해 주세요.');
                    Navigator.pop(c, v);
                  },
                ),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}

/// Confirmation as a sheet (destructive actions use [danger]).
Future<bool> confirmSheet(
  BuildContext context, {
  required String title,
  required String body,
  required String confirm,
  bool danger = false,
}) async =>
    await showCueSheet<bool>(
      context,
      (c) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          SheetTitle(title),
          if (body.isNotEmpty)
            Text(body, style: cue(14, color: CueColors.muted, height: 1.7)),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: CueButton(
                  '취소',
                  onPressed: () => Navigator.pop(c, false),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: CueButton(
                  confirm,
                  kind: danger ? CueButtonKind.destructive : CueButtonKind.primary,
                  onPressed: () => Navigator.pop(c, true),
                ),
              ),
            ],
          ),
        ],
      ),
    ) ??
    false;

/// Asks before unsaved writing is thrown away.
Future<bool> confirmDiscard(BuildContext context) => confirmSheet(
  context,
  title: '저장하지 않고 나갈까요?',
  body: '',
  confirm: '나가기',
  danger: true,
);

/// Dashed rounded outline (`border: 1.5px dashed`), used by the import drop box.
class DashedBox extends StatelessWidget {
  const DashedBox({
    super.key,
    required this.child,
    this.radius = CueRadius.lg,
    this.color,
  });
  final Widget child;
  final double radius;
  final Color? color;
  @override
  Widget build(BuildContext context) =>
      CustomPaint(painter: _DashPainter(radius, color ?? CueColors.flip(const Color(0xFFC9CFC2))), child: child);
}

class _DashPainter extends CustomPainter {
  _DashPainter(this.radius, this.color);
  final double radius;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..addRRect(
        RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)),
      );
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    for (final m in path.computeMetrics()) {
      for (var d = 0.0; d < m.length; d += 9) {
        canvas.drawPath(m.extractPath(d, d + 5), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DashPainter old) =>
      old.color != color || old.radius != radius;
}

/// Horizontal dashed rule (`border-top: 2px dashed`), used for scene boundaries.
class DashedRule extends StatelessWidget {
  const DashedRule({
    super.key,
    this.color = CueColors.leaf,
    this.thickness = 2,
  });
  final Color color;
  final double thickness;
  @override
  Widget build(BuildContext context) => SizedBox(
    height: thickness,
    width: double.infinity,
    child: CustomPaint(painter: _RulePainter(color, thickness)),
  );
}

class _RulePainter extends CustomPainter {
  _RulePainter(this.color, this.thickness);
  final Color color;
  final double thickness;
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..strokeWidth = thickness;
    for (var x = 0.0; x < size.width; x += 10) {
      canvas.drawLine(
        Offset(x, thickness / 2),
        Offset((x + 6).clamp(0, size.width), thickness / 2),
        p,
      );
    }
  }

  @override
  bool shouldRepaint(_RulePainter old) => old.color != color;
}

/// Text tab with a lime bar under the selected one (노트, 테이크 보기).
class CueTab extends StatelessWidget {
  const CueTab(
    this.label, {
    super.key,
    required this.selected,
    required this.onTap,
  });
  final String label;
  final bool selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Semantics(
    selected: selected,
    button: true,
    child: InkWell(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 44),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: selected ? CueColors.lime : Colors.transparent,
              width: 3,
            ),
          ),
        ),
        child: Text(
          label,
          style: cue(
            15,
            weight: selected ? FontWeight.w600 : FontWeight.w400,
            color: selected ? CueColors.ink : CueColors.muted,
          ),
        ),
      ),
    ),
  );
}

class NewScriptFab extends StatelessWidget {
  const NewScriptFab({super.key});

  @override
  Widget build(BuildContext context) => FloatingActionButton(
    heroTag: null,
    tooltip: '새 대본 올리기',
    backgroundColor: CueColors.lime,
    shape: const CircleBorder(),
    elevation: 3,
    onPressed: () => context.push('/import'),
    child: const Doodle('doc-add', width: 30, height: 30, color: CueColors.onLime),
  );
}

/// A CC0 doodle from assets/doodles/ ([name] without ".svg").
class Doodle extends StatelessWidget {
  const Doodle(this.name, {super.key, this.width, this.height, this.color});
  final String name;
  final Color? color;
  final double? width;
  final double? height;
  static const _people = {'reading-side', 'unboxing'};
  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    height: height,
    child: SvgPicture.asset(
      'assets/doodles/$name.svg',
      excludeFromSemantics: true,
      colorFilter: color == null ? null : ColorFilter.mode(color!, BlendMode.srcIn),
      colorMapper: !CueColors.night || color != null
          ? null
          : _people.contains(name)
          ? const _NightDoodle(whiteLines: true)
          : const _NightDoodle(),
    ),
  );
}

/// Night doodles keep their lime accents and invert light and dark areas.
class _NightDoodle extends ColorMapper {
  const _NightDoodle({this.whiteLines = false});
  final bool whiteLines;
  @override
  Color substitute(String? id, String elementName, String attributeName, Color color) {
    final l = color.computeLuminance();
    if (l < 0.05) return (whiteLines ? Colors.white : CueColors.ink).withValues(alpha: color.a);
    if (l > 0.9) return CueColors.paper.withValues(alpha: color.a);
    return color;
  }
}

/// D-day or time badge. One width for every badge, so the titles beside
/// them line up. [on]: lime for Cue events, grey for phone events.
class DayBadge extends StatelessWidget {
  const DayBadge(this.text, {super.key, this.on = true, this.size = 15});
  final String text;
  final bool on;
  final double size;
  static const width = 62.0;
  @override
  Widget build(BuildContext context) => Container(
    width: width,
    height: 38,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: on ? CueColors.lime : CueColors.badge,
      borderRadius: BorderRadius.circular(CueRadius.md),
    ),
    padding: const EdgeInsets.symmetric(horizontal: 6),
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(
        text,
        maxLines: 1,
        style: cue(
          size,
          weight: on ? FontWeight.w800 : FontWeight.w700,
          color: on ? CueColors.onLime : CueColors.flip(const Color(0xFF4B4E48)),
          spacing: -0.3,
        ).copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
      ),
    ),
  );
}

/// Section title in the home style: 17, heavy.
class HeadText extends StatelessWidget {
  const HeadText(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) =>
      Text(text, style: cue(17, weight: FontWeight.w800, spacing: -0.4));
}

/// Full-width black call to action, 54 high.
class CueCta extends StatelessWidget {
  const CueCta(this.label, {super.key, required this.onPressed, this.leading});
  final String label;
  final VoidCallback? onPressed;
  final Widget? leading;
  @override
  Widget build(BuildContext context) {
    final r = BorderRadius.circular(CueRadius.lg);
    return Semantics(
      button: true,
      child: Material(
        color: CueColors.ink,
        borderRadius: r,
        child: InkWell(
          borderRadius: r,
          onTap: onPressed,
          child: SizedBox(
            height: 54,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (leading != null) ...[leading!, const SizedBox(width: 8)],
                Text(
                  label,
                  style: cue(16, weight: FontWeight.w700, color: CueColors.onInk),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Korean text that wraps only between words, like CSS `word-break: keep-all`.
String keepAll(String text) =>
    text.split(' ').map((w) => w.characters.join('⁠')).join(' ');

/// What a list shows before it has data: a small spinner, or the failure with
/// a retry. Null once there is a value, so a refresh keeps the old list shown.
Widget? asyncNotice(AsyncValue<Object?> v, VoidCallback retry) {
  if (v.hasValue) return null;
  if (v.hasError && !v.isLoading) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 30),
      child: Column(children: [
        Text('불러오지 못했어요.', style: cue(14, color: CueColors.muted)),
        const SizedBox(height: 12),
        CueButton('다시 시도', onPressed: retry),
      ]),
    );
  }
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 30),
    child: Center(
      child: SizedBox(
        width: 24,
        height: 24,
        child: CircularProgressIndicator(strokeWidth: 2.4, color: CueColors.lime),
      ),
    ),
  );
}

/// A sliding switch at the end of a row.
class CueToggle extends StatelessWidget {
  const CueToggle({super.key, required this.value, this.onChanged, this.sunMoon = false});
  final bool value;
  final ValueChanged<bool>? onChanged;
  final bool sunMoon;
  @override
  Widget build(BuildContext context) => Semantics(
    toggled: value,
    enabled: onChanged != null,
    child: GestureDetector(
      onTap: onChanged == null ? null : () => onChanged!(!value),
      child: SizedBox(
        width: 48,
        height: 44,
        child: Center(
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            curve: Curves.easeOut,
            width: 44,
            height: 26,
            padding: const EdgeInsets.all(3),
            alignment: value ? Alignment.centerRight : Alignment.centerLeft,
            decoration: BoxDecoration(
              color: CueColors.switchOff,
              borderRadius: BorderRadius.circular(13),
            ),
            child: Container(
              width: 20,
              height: 20,
              decoration: BoxDecoration(shape: BoxShape.circle, color: CueColors.switchThumb(value)),
              child: sunMoon
                  ? Icon(value ? Icons.dark_mode_rounded : Icons.light_mode_rounded, size: 14, color: value ? CueColors.onLime : Colors.white)
                  : null,
            ),
          ),
        ),
      ),
    ),
  );
}
