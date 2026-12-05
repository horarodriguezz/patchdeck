import 'package:flutter/material.dart';

import '../../diff/diff_layout.dart';
import '../../state/patch_model.dart';
import '../../theme/app_themes.dart';
import '../../theme/diff_theme.dart';
import '../diff/static_code_line.dart';

/// Read-only excerpt of every line a comment points at, grouped by file.
/// Non-contiguous lines are separated by a "⋯" row.
class CodeSnippet extends StatelessWidget {
  const CodeSnippet({super.key, required this.model, required this.keys});

  final PatchModel model;
  final List<LineKey> keys;

  @override
  Widget build(BuildContext context) {
    final t = context.diffTheme;
    final style = TextStyle(fontFamily: monoFamily, fontFamilyFallback: monoFallback, fontSize: 12, height: 1.25);
    final byFile = <int, List<LineKey>>{};
    for (final k in keys) {
      (byFile[k.$2] ??= []).add(k);
    }
    final files = byFile.keys.toList()..sort();
    final children = <Widget>[];
    for (final f in files) {
      final all = byFile[f]!;
      final whole = all.any((k) => k.isFile);
      final ks = [
        for (final k in all)
          if (!k.isFile) k,
      ]..sort((a, b) => a.$3 != b.$3 ? a.$3.compareTo(b.$3) : a.$4.compareTo(b.$4));
      {
        children.add(
          Container(
            color: t.fileHeaderBg,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            child: Text(
              whole ? '${model.parsed.files[f].displayPath}  · archivo completo' : model.parsed.files[f].displayPath,
              style: style.copyWith(fontSize: 11, color: t.hunkFg),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        );
      }
      LineKey? prev;
      for (final k in ks) {
        if (prev != null && (prev.$3 != k.$3 || k.$4 - prev.$4 > 1)) {
          children.add(
            Container(
              color: t.hunkBg,
              padding: const EdgeInsets.only(left: 8),
              height: 16,
              alignment: Alignment.centerLeft,
              child: Text('⋯', style: style.copyWith(color: t.hunkFg, fontSize: 11)),
            ),
          );
        }
        children.add(StaticCodeLine(line: model.lineFor(k), style: style, numberWidth: 44, height: 19));
        prev = k;
      }
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: t.codeBg,
          border: Border.all(color: t.border),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
      ),
    );
  }
}
