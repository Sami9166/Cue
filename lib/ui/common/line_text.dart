import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../../domain/script.dart';
import '../../parse/script_parser.dart';

/// A picked line as shown outside the reader: the speaker label in bold and
/// the speech underlined in lime when [underline] is on.
class LineText extends StatelessWidget {
  const LineText(this.paragraph, {super.key, this.underline = true, this.size = 15});
  final Paragraph paragraph;
  final bool underline;
  final double size;

  @override
  Widget build(BuildContext context) {
    final text = paragraph.text.trim();
    final split = speakerMark(text)?.end ?? 0;
    return Text.rich(
      TextSpan(
        style: cue(size, height: 1.75),
        children: [
          if (split > 0)
            TextSpan(
              text: text.substring(0, split),
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          TextSpan(
            text: text.substring(split),
            style: underline ? const TextStyle(decoration: TextDecoration.underline, decorationColor: CueColors.lime, decorationThickness: 3) : null,
          ),
        ],
      ),
    );
  }
}
