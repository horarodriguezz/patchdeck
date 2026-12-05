import 'package:flutter/material.dart';

import '../../diff/diff_models.dart';
import '../../theme/diff_theme.dart';
import 'code_text.dart';

/// Read-only code line (no selection, no gutter handle): line number(s),
/// sign and syntax-coloured text on the add / del / context background.
/// Used by excerpts outside the virtualized diff (finalization snippets,
/// references panel).
class StaticCodeLine extends StatelessWidget {
  const StaticCodeLine({
    super.key,
    required this.line,
    required this.style,
    required this.numberWidth,
    this.bothNumbers = false,
    this.height,
    this.wrap = false,
    this.verticalPadding = 0,
  });

  final DiffLine line;
  final TextStyle style;
  final double numberWidth;

  /// Old and new numbers in two columns (as the unified diff); otherwise
  /// one column with the new number (or the old one for deletions).
  final bool bothNumbers;

  /// Fixed height; null lets wrapped lines grow.
  final double? height;

  /// Soft-wraps long lines instead of clipping them.
  final bool wrap;

  /// Space above and below the text (wrapped lines have no fixed height).
  final double verticalPadding;

  @override
  Widget build(BuildContext context) {
    final t = context.diffTheme;
    final (bg, sign) = switch (line.kind) {
      LineKind.add => (t.addBg, '+'),
      LineKind.del => (t.delBg, '-'),
      _ => (t.codeBg, ' '),
    };
    final numStyle = style.copyWith(color: t.lineNoFg);
    Widget number(int? n) => SizedBox(
      width: numberWidth,
      child: Text(n == null ? '' : '$n', textAlign: TextAlign.right, style: numStyle, maxLines: 1),
    );
    final text = line.kind == LineKind.noNewline
        ? Text(line.text, style: numStyle.copyWith(fontStyle: FontStyle.italic), maxLines: 1)
        : RichText(
            text: buildCodeSpan(line, style.copyWith(color: t.codeFg), t.tokenColors),
            maxLines: wrap ? null : 1,
            softWrap: wrap,
            overflow: TextOverflow.clip,
          );
    return Container(
      color: bg,
      height: height,
      padding: EdgeInsets.symmetric(vertical: verticalPadding),
      child: Row(
        crossAxisAlignment: wrap ? CrossAxisAlignment.start : CrossAxisAlignment.center,
        children: [
          if (bothNumbers) ...[number(line.oldNo), number(line.newNo)] else number(line.newNo ?? line.oldNo),
          SizedBox(width: 18, child: Text(' $sign', style: numStyle)),
          Expanded(child: text),
        ],
      ),
    );
  }
}
