import 'package:flutter/material.dart';

import '../../app_scope.dart';
import '../../diff/diff_layout.dart';
import '../../models/label.dart';
import '../../models/review.dart';
import '../../state/scroll_memory.dart';
import '../../state/workspace_controller.dart';
import '../../theme/app_themes.dart';
import '../../theme/diff_theme.dart';
import '../comments/comment_card.dart' show DismissedBadge;
import '../comments/comments_tab.dart' show PatchBadge;
import '../common/label_chip.dart';
import '../diff/diff_rows.dart' show FileHeaderBar, FileHeaderRow;
import '../diff/static_code_line.dart';

/// Every line a comment points at, across files and patches, laid out like
/// a "find references" view: one header per file and only the referenced
/// lines under it ("⋯" between non-contiguous runs).
///
/// It is drawn over the diff area without unmounting it, so closing it
/// leaves every pane exactly where it was; its own scroll is kept in the
/// workspace's scroll memory. Double-clicking a line (or the
/// header of a whole-file reference) jumps there in the diff.
class ReferencesPanel extends StatelessWidget {
  const ReferencesPanel({super.key, required this.workspace, required this.comment});

  final WorkspaceController workspace;
  final ReviewComment comment;

  @override
  Widget build(BuildContext context) {
    final ws = workspace;
    final settings = AppScope.of(context).settings;
    final rows = _rows();
    final t = context.diffTheme;
    final fontSize = settings.settings.codeFontSize;
    final metrics = DiffMetrics(fontSize);
    final codeStyle = TextStyle(
      fontFamily: monoFamily,
      fontFamilyFallback: monoFallback,
      fontSize: fontSize,
      height: 1.2,
    );
    final numberWidth = metrics.charWidth * 5 + 12;

    Widget buildRow(BuildContext context, int i) {
      final r = rows[i];
      switch (r) {
        case _PatchRow():
          return Padding(
            padding: const EdgeInsets.fromLTRB(12, 14, 12, 6),
            child: Row(children: [PatchBadge(name: r.name)]),
          );
        case _FileRow():
          final file = ws.model(r.patchId)!.parsed.files[r.file];
          final muted = Theme.of(context).colorScheme.onSurfaceVariant;
          return Padding(
            padding: const EdgeInsets.only(top: FileHeaderRow.topGap),
            child: SizedBox(
              height: FileHeaderRow.boxHeight,
              child: Tooltip(
                message: 'Doble clic para ir al archivo',
                waitDuration: const Duration(milliseconds: 600),
                child: FileHeaderBar(
                  file: file,
                  onDoubleTap: () => ws.revealFile(r.patchId, r.file),
                  beforeStats: [
                    Text(
                      [
                        if (r.whole) 'archivo completo',
                        if (r.lines > 0) '${r.lines} ${r.lines == 1 ? 'línea' : 'líneas'}',
                      ].join(' · '),
                      style: TextStyle(fontSize: 11.5, color: muted),
                    ),
                    const SizedBox(width: 12),
                  ],
                ),
              ),
            ),
          );
        case _GapRow():
          return Container(
            color: t.hunkBg,
            padding: const EdgeInsets.only(left: 12),
            height: 18,
            alignment: Alignment.centerLeft,
            child: Text('⋯', style: codeStyle.copyWith(color: t.hunkFg, fontSize: 11)),
          );
        case _LineRow():
          return _ReferenceLine(
            key: ValueKey(r.key),
            onDoubleTap: () => ws.reveal(r.key, flash: true),
            child: StaticCodeLine(
              line: ws.model(r.key.$1)!.lineFor(r.key),
              style: codeStyle,
              numberWidth: numberWidth,
              bothNumbers: true,
              wrap: true,
              verticalPadding: ((metrics.lineHeight - fontSize * 1.2) / 2).floorToDouble(),
            ),
          );
        case _MissingRow():
          return Padding(
            padding: const EdgeInsets.fromLTRB(12, 14, 12, 4),
            child: Text(
              r.count == 1
                  ? '1 referencia ya no se encuentra en los patches'
                  : '${r.count} referencias ya no se encuentran en los patches',
              style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.error),
            ),
          );
      }
    }

    return Material(
      color: t.codeBg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Header(
            comment: comment,
            labels: [for (final id in comment.labelIds) ?settings.labelById(id)],
            summary: _summary(),
            onClose: ws.closeReferences,
          ),
          Expanded(
            child: rows.isEmpty
                ? Center(
                    child: Text(
                      'Las líneas de este comentario ya no están en los patches',
                      style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
                    ),
                  )
                : RememberedScroll(
                    // Back where it was when the panel of this comment is
                    // shown again (e.g. after a file opened over it).
                    key: ValueKey(comment.id),
                    memory: ws.scrollMemory,
                    memoryKey: ScrollMemory.referencesKey(comment.id),
                    builder: (context, controller) => Scrollbar(
                      controller: controller,
                      child: ListView.builder(
                        controller: controller,
                        padding: const EdgeInsets.only(bottom: 48),
                        itemCount: rows.length,
                        itemBuilder: buildRow,
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  /// Flat list of rows: patch (when there are several) → file → lines.
  List<_Row> _rows() {
    final ws = workspace;
    final keys = ws.keysFor(comment);
    final byPatch = <String, Map<int, List<LineKey>>>{};
    for (final k in keys) {
      ((byPatch[k.$1] ??= {})[k.$2] ??= []).add(k);
    }
    final out = <_Row>[];
    final multi = byPatch.length > 1;
    for (final p in ws.patches) {
      final files = byPatch[p.id];
      if (files == null) continue;
      if (multi) out.add(_PatchRow(p.name));
      for (final f in files.keys.toList()..sort()) {
        final all = files[f]!;
        final lines = [
          for (final k in all)
            if (!k.isFile) k,
        ]..sort((a, b) => a.$3 != b.$3 ? a.$3.compareTo(b.$3) : a.$4.compareTo(b.$4));
        out.add(_FileRow(p.id, f, whole: all.any((k) => k.isFile), lines: lines.length));
        LineKey? prev;
        for (final k in lines) {
          if (prev != null && (prev.$3 != k.$3 || k.$4 - prev.$4 > 1)) out.add(const _GapRow());
          out.add(_LineRow(k));
          prev = k;
        }
      }
    }
    final missing = comment.anchors.length - keys.length;
    if (missing > 0) out.add(_MissingRow(missing));
    return out;
  }

  String _summary() {
    final a = comment.anchors;
    final files = <String>{for (final x in a) '${x.patchId}|${x.path}'}.length;
    final patches = <String>{for (final x in a) x.patchId}.length;
    final whole = a.where((x) => x.isWholeFile).length;
    final lines = a.length - whole;
    return [
      if (lines > 0) '$lines ${lines == 1 ? 'línea' : 'líneas'}',
      if (whole > 0) whole == 1 ? '1 archivo completo' : '$whole archivos completos',
      '$files ${files == 1 ? 'archivo' : 'archivos'}',
      if (patches > 1) '$patches patches',
    ].join(' · ');
  }
}

sealed class _Row {
  const _Row();
}

class _PatchRow extends _Row {
  const _PatchRow(this.name);
  final String name;
}

class _FileRow extends _Row {
  const _FileRow(this.patchId, this.file, {required this.whole, required this.lines});
  final String patchId;
  final int file;
  final bool whole;
  final int lines;
}

class _GapRow extends _Row {
  const _GapRow();
}

class _LineRow extends _Row {
  const _LineRow(this.key);
  final LineKey key;
}

class _MissingRow extends _Row {
  const _MissingRow(this.count);
  final int count;
}

/// The comment (labels, text, counts) and the close button.
class _Header extends StatelessWidget {
  const _Header({required this.comment, required this.labels, required this.summary, required this.onClose});

  final ReviewComment comment;
  final List<ReviewLabel> labels;
  final String summary;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final dismissed = comment.dismissed;
    final accent = dismissed
        ? theme.dividerColor
        : (labels.isEmpty ? theme.colorScheme.primary : labels.first.colorValue);
    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        border: Border(
          bottom: BorderSide(color: theme.dividerColor),
          left: BorderSide(color: accent, width: 4),
        ),
      ),
      padding: const EdgeInsets.fromLTRB(12, 8, 6, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.manage_search, size: 18, color: muted),
              const SizedBox(width: 6),
              Text('Referencias', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
              const SizedBox(width: 10),
              Expanded(
                flex: 3,
                child: Text(
                  summary,
                  style: TextStyle(fontSize: 12, color: muted),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Expanded(
                flex: 2,
                child: Text(
                  'Doble clic en una línea: ir a ella',
                  style: TextStyle(fontSize: 11.5, color: muted),
                  textAlign: TextAlign.end,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 6),
              IconButton(
                tooltip: 'Cerrar (Esc)',
                iconSize: 18,
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.close),
                onPressed: onClose,
              ),
            ],
          ),
          if (dismissed || labels.isNotEmpty) ...[
            const SizedBox(height: 4),
            Wrap(
              spacing: 4,
              runSpacing: 4,
              children: [
                if (dismissed) const DismissedBadge(),
                for (final l in labels) LabelChip(label: l, dense: true),
              ],
            ),
          ],
          const SizedBox(height: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 110),
            child: SingleChildScrollView(
              child: Text(
                comment.text.isEmpty ? '(sin texto)' : comment.text,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.4,
                  color: dismissed ? muted : null,
                  decoration: dismissed ? TextDecoration.lineThrough : null,
                  decorationColor: muted,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A referenced line: hover tint and double click to jump to it.
class _ReferenceLine extends StatefulWidget {
  const _ReferenceLine({super.key, required this.onDoubleTap, required this.child});
  final VoidCallback onDoubleTap;
  final Widget child;

  @override
  State<_ReferenceLine> createState() => _ReferenceLineState();
}

class _ReferenceLineState extends State<_ReferenceLine> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onDoubleTap: widget.onDoubleTap,
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            color: _hover ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.08) : null,
          ),
          child: widget.child,
        ),
      ),
    );
  }
}
