import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app_scope.dart';
import '../../diff/diff_layout.dart';
import '../../models/app_settings.dart';
import '../common/glyphs.dart';
import 'comment_callbacks.dart';
import '../../state/code_selection.dart';
import '../../state/diff_search.dart';
import '../../state/scroll_memory.dart';
import '../../state/selection_controller.dart';
import '../../state/workspace_controller.dart';
import 'diff_rows.dart';
import 'diff_view.dart';
import '../common/platform_keys.dart';

/// One patch: a slim toolbar (stats, jump-to-file, collapse) + its DiffView.
class DiffPane extends StatefulWidget {
  const DiffPane({
    super.key,
    required this.patchId,
    required this.workspace,
    required this.selection,
    required this.showName,
    required this.callbacks,
    required this.search,
    required this.codeSelection,
  });

  final String patchId;
  final WorkspaceController workspace;
  final SelectionController selection;
  final bool showName;
  final CommentCallbacks callbacks;
  final DiffSearchController search;
  final CodeSelection codeSelection;

  @override
  State<DiffPane> createState() => _DiffPaneState();
}

class _DiffPaneState extends State<DiffPane> {
  /// Starts where this patch was left (closing a file of the folder or the
  /// "Finalizar review" screen, or switching patch tabs, rebuilds the pane).
  late final ScrollController _scroll = RememberedScrollController(
    widget.workspace.scrollMemory,
    ScrollMemory.diffKey(widget.patchId),
  );

  /// The "Ir a archivo" menu, also opened with Ctrl+P.
  final GlobalKey<PopupMenuButtonState<int>> _fileMenu = GlobalKey();

  @override
  void initState() {
    super.initState();
    widget.workspace.registerFileMenu(widget.patchId, _openFileMenu);
  }

  @override
  void didUpdateWidget(DiffPane old) {
    super.didUpdateWidget(old);
    if (old.workspace != widget.workspace || old.patchId != widget.patchId) {
      old.workspace.unregisterFileMenu(old.patchId, _openFileMenu);
      widget.workspace.registerFileMenu(widget.patchId, _openFileMenu);
    }
  }

  void _openFileMenu() => _fileMenu.currentState?.showButtonMenu();

  /// Text width of the inline comment cards in the last build (their
  /// height, and so the layout, depends on it).
  double _commentWidth = 0;

  /// Layout and hidden-comments version of the last build.
  DiffLayout? _lastLayout;
  int _lastHidden = 0;

  /// Hiding / showing comments resizes rows above the viewport too: shifts
  /// the scroll offset so the code being read stays where it was. Called
  /// while building, before the list is laid out with the new extents.
  void _keepPlace(DiffLayout layout) {
    final old = _lastLayout;
    final hidden = widget.workspace.hiddenVersion;
    final changed = hidden != _lastHidden;
    _lastLayout = layout;
    _lastHidden = hidden;
    // Only row heights may differ; otherwise rows can't be matched.
    if (!changed || old == null || old.patchId != layout.patchId || old.rows.length != layout.rows.length) return;
    if (!_scroll.hasClients || _scroll.position.pixels <= 0) return;
    // First row below the pinned file header.
    final y = _scroll.position.pixels + FileHeaderRow.boxHeight;
    final row = old.indexAt(y);
    if (row < 0) return;
    final within = math.min(y - old.offsets[row], layout.extent(row));
    final target = math.max(0.0, layout.offsets[row] + within - FileHeaderRow.boxHeight);
    if (target != _scroll.position.pixels) _scroll.position.correctPixels(target);
  }

  DiffLayout _layout(BuildContext context, DiffMetrics metrics, DiffMode mode) {
    final measure = CommentRow.measurer(context);
    return widget.workspace.layout(
      widget.patchId,
      mode,
      metrics,
      commentWidth: _commentWidth,
      commentExtent: (c, w) => measure(c.text, w),
    )!;
  }

  /// Scrolls so [key] sits about a third from the top of the viewport. With
  /// [ifNeeded] nothing moves when the line is already comfortably in view.
  void _scrollTo(DiffLayout layout, LineKey key, {bool ifNeeded = false, String? commentId}) {
    if (!mounted || !_scroll.hasClients) return;
    if (commentId != null) {
      // The comment's inline card in that file (it follows its last line).
      var row = layout.rows.indexWhere(
        (r) => r.kind == RowKind.comment && r.commentId == commentId && r.file == key.$2,
      );
      if (row < 0) row = layout.rows.indexWhere((r) => r.kind == RowKind.comment && r.commentId == commentId);
      if (row >= 0) {
        final pos = _scroll.position;
        // Bottom of the card at two thirds of the viewport (so the commented
        // lines above stay in view), but never hide its top under the
        // pinned file header.
        final target = math
            .min(layout.offsets[row] - 48, layout.offsets[row + 1] - pos.viewportDimension * 2 / 3)
            .clamp(0.0, pos.maxScrollExtent);
        _scroll.animateTo(target, duration: const Duration(milliseconds: 250), curve: Curves.easeOutCubic);
        return;
      }
    }
    if (key.isFile) {
      // A whole file: put its header at the top.
      if (key.$2 >= layout.fileRow.length) return;
      final target = layout.offsets[layout.fileRow[key.$2]].clamp(0.0, _scroll.position.maxScrollExtent);
      _scroll.animateTo(target, duration: const Duration(milliseconds: 250), curve: Curves.easeOutCubic);
      return;
    }
    final row = layout.rows.indexWhere(
      (r) => r.kind == RowKind.line && r.file == key.$2 && r.hunk == key.$3 && (r.a == key.$4 || r.b == key.$4),
    );
    if (row < 0) return;
    final pos = _scroll.position;
    if (ifNeeded) {
      // Leave room for the pinned file header at the top.
      final top = layout.offsets[row], bottom = layout.offsets[row + 1];
      if (top >= pos.pixels + 48 && bottom <= pos.pixels + pos.viewportDimension - 24) return;
    }
    final target = (layout.offsets[row] - pos.viewportDimension / 3).clamp(0.0, pos.maxScrollExtent);
    _scroll.animateTo(target, duration: const Duration(milliseconds: 250), curve: Curves.easeOutCubic);
  }

  @override
  void dispose() {
    widget.workspace.unregisterFileMenu(widget.patchId, _openFileMenu);
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = AppScope.of(context).settings.settings;
    final ws = widget.workspace;
    final model = ws.model(widget.patchId);
    final entry = ws.entry(widget.patchId);
    final theme = Theme.of(context);
    if (model == null || entry == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final metrics = DiffMetrics(settings.codeFontSize);
    final parsed = model.parsed;
    final muted = theme.colorScheme.onSurfaceVariant;
    final viewed = ws.viewedCount(widget.patchId);

    return MouseRegion(
      onEnter: (_) => ws.setActivePane(widget.patchId),
      onHover: (_) => ws.setActivePane(widget.patchId),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: theme.colorScheme.surface,
              border: Border(bottom: BorderSide(color: theme.dividerColor)),
            ),
            child: Row(
              children: [
                if (widget.showName) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.primary.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      entry.name,
                      style: TextStyle(fontWeight: FontWeight.w700, color: theme.colorScheme.primary, fontSize: 12),
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
                Text(
                  '${parsed.files.length} ${parsed.files.length == 1 ? 'archivo' : 'archivos'}',
                  style: TextStyle(color: muted, fontSize: 12),
                ),
                const SizedBox(width: 10),
                Text(
                  '+${parsed.additions}',
                  style: const TextStyle(color: Color(0xFF57AB5A), fontSize: 12, fontWeight: FontWeight.w600),
                ),
                const SizedBox(width: 6),
                Text(
                  '−${parsed.deletions}',
                  style: const TextStyle(color: Color(0xFFE5534B), fontSize: 12, fontWeight: FontWeight.w600),
                ),
                const Spacer(),
                if (parsed.files.isNotEmpty) ...[
                  Tooltip(
                    message: 'Archivos marcados como vistos',
                    child: Row(
                      spacing: 6,
                      children: [
                        _ViewedBadge(all: viewed == parsed.files.length, color: muted),
                        Text('$viewed/${parsed.files.length} vistos', style: TextStyle(color: muted, fontSize: 12)),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                if (parsed.files.isNotEmpty)
                  PopupMenuButton<int>(
                    key: _fileMenu,
                    tooltip: 'Ir a archivo (${shortcutLabel('P')})',
                    icon: Icon(Icons.list_alt, size: 18, color: muted),
                    onSelected: (f) {
                      // Re-read the layout: it may have changed since the menu opened.
                      final l = _layout(context, metrics, settings.diffMode);
                      final target = l.offsets[l.fileRow[f]];
                      _scroll.jumpTo(target.clamp(0.0, _scroll.position.maxScrollExtent));
                    },
                    itemBuilder: (_) => [
                      for (var i = 0; i < parsed.files.length; i++)
                        PopupMenuItem(
                          value: i,
                          height: 34,
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  parsed.files[i].displayPath,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 13),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Text(
                                '+${parsed.files[i].additions} −${parsed.files[i].deletions}',
                                style: TextStyle(fontSize: 11, color: muted),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                IconButton(
                  tooltip: 'Colapsar todo',
                  iconSize: 18,
                  visualDensity: VisualDensity.compact,
                  icon: Icon(Icons.unfold_less, color: muted),
                  onPressed: () => ws.setAllCollapsed(widget.patchId, true),
                ),
                IconButton(
                  tooltip: 'Expandir todo',
                  iconSize: 18,
                  visualDensity: VisualDensity.compact,
                  icon: Icon(Icons.unfold_more, color: muted),
                  onPressed: () => ws.setAllCollapsed(widget.patchId, false),
                ),
              ],
            ),
          ),
          Expanded(
            child: parsed.files.isEmpty && parsed.preamble.isEmpty
                ? Center(
                    child: Text('No se encontraron cambios en este patch', style: TextStyle(color: muted)),
                  )
                : LayoutBuilder(
                    builder: (context, constraints) {
                      _commentWidth = CommentRow.textWidth(
                        constraints.maxWidth,
                        DiffView.codeIndent(metrics, settings.diffMode),
                      );
                      final layout = _layout(context, metrics, settings.diffMode);
                      _keepPlace(layout);
                      final reveal = ws.takeReveal(widget.patchId);
                      if (reveal != null) {
                        WidgetsBinding.instance.addPostFrameCallback(
                          (_) => _scrollTo(layout, reveal.$1, ifNeeded: reveal.$2, commentId: reveal.$3),
                        );
                      }
                      return DiffView(
                        workspace: ws,
                        selection: widget.selection,
                        model: model,
                        layout: layout,
                        mode: settings.diffMode,
                        metrics: metrics,
                        controller: _scroll,
                        callbacks: widget.callbacks,
                        search: widget.search,
                        codeSelection: widget.codeSelection,
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

/// Small check box mirroring the per-file "Visto" toggle (filled when every
/// file of the patch has been viewed).
class _ViewedBadge extends StatelessWidget {
  const _ViewedBadge({required this.all, required this.color});
  final bool all;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    return Container(
      width: 13,
      height: 13,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: all ? primary : null,
        border: Border.all(color: all ? primary : color, width: 1.4),
        borderRadius: BorderRadius.circular(3),
      ),
      child: all ? Glyph(GlyphKind.check, size: 11, color: Theme.of(context).colorScheme.onPrimary) : null,
    );
  }
}
