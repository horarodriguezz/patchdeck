import 'package:flutter/material.dart';

import '../../state/selection_controller.dart';
import '../../state/workspace_controller.dart';
import '../comments/comments_tab.dart';
import '../common/glyphs.dart';
import '../common/markdown_panel.dart';
import 'files_tab.dart';
import 'folder_tab.dart';
import 'side_panel.dart';
import '../common/platform_keys.dart';

/// Left column: "Contexto" (free markdown), "Comentarios" (comments of the
/// visible patches), "Diff" (file tree of the visible patches) and "Archivos"
/// (a folder of the file system).
/// Collapsed, its rail exposes the tabs as icons.
class LeftPanel extends StatelessWidget {
  const LeftPanel({super.key, required this.workspace, required this.selection});

  final WorkspaceController workspace;
  final SelectionController selection;

  int _activeCount() {
    var n = 0;
    for (final pid in workspace.visiblePatchIds) {
      n += workspace.commentsInPatch(pid, includeDismissed: false).length;
    }
    return n;
  }

  static const _ctx = WorkspaceController.tabContext,
      _comments = WorkspaceController.tabComments,
      _diff = WorkspaceController.tabDiff,
      _files = WorkspaceController.tabFiles;

  @override
  Widget build(BuildContext context) {
    final ws = workspace;
    final count = _activeCount();
    return SidePanel(
      side: AxisDirection.left,
      open: ws.leftOpen,
      onToggle: ws.toggleLeft,
      initialWidth: 360,
      header: LayoutBuilder(
        // Narrow panel: only the selected tab keeps its label.
        builder: (context, c) {
          final compact = c.maxWidth < 400;
          return Row(
            children: [
              const SizedBox(width: 6),
              _TabButton(
                icon: Icons.description_outlined,
                label: 'Contexto',
                compact: compact,
                selected: ws.leftTab == _ctx,
                onTap: () => ws.setLeftTab(_ctx),
              ),
              _TabButton(
                icon: Icons.forum_outlined,
                label: 'Comentarios',
                compact: compact,
                badge: count,
                selected: ws.leftTab == _comments,
                onTap: () => ws.setLeftTab(_comments),
              ),
              _TabButton(
                icon: Icons.account_tree_outlined,
                glyph: GlyphKind.fileTree,
                label: 'Diff',
                tooltip: 'Archivos del diff (${shortcutLabel('G')})',
                compact: compact,
                selected: ws.leftTab == _diff,
                onTap: () => ws.setLeftTab(_diff),
              ),
              _TabButton(
                icon: Icons.folder_outlined,
                label: 'Archivos',
                tooltip: 'Archivos de una carpeta (${shortcutLabel('E')})',
                compact: compact,
                selected: ws.leftTab == _files,
                onTap: () => ws.setLeftTab(_files),
              ),
            ],
          );
        },
      ),
      rail: Column(
        children: [
          const SizedBox(height: 6),
          IconButton(
            tooltip: 'Contexto',
            iconSize: 18,
            icon: const Icon(Icons.description_outlined),
            onPressed: () => ws.openLeftTab(_ctx),
          ),
          IconButton(
            tooltip: 'Comentarios',
            iconSize: 18,
            icon: Badge(isLabelVisible: count > 0, label: Text('$count'), child: const Icon(Icons.forum_outlined)),
            onPressed: () => ws.openLeftTab(_comments),
          ),
          IconButton(
            tooltip: 'Archivos del diff (${shortcutLabel('G')})',
            iconSize: 18,
            icon: const Glyph(GlyphKind.fileTree, size: 18, stroke: 1.5),
            onPressed: () => ws.openLeftTab(_diff),
          ),
          IconButton(
            tooltip: 'Archivos de una carpeta (${shortcutLabel('E')})',
            iconSize: 18,
            icon: const Icon(Icons.folder_outlined),
            onPressed: () => ws.openLeftTab(_files),
          ),
        ],
      ),
      child: IndexedStack(
        index: ws.leftTab,
        sizing: StackFit.expand,
        children: [
          MarkdownPanel(
            initialText: ws.review.contextMarkdown,
            onChanged: ws.setContext,
            hint: 'Pega aquí la descripción del PR, el ticket, requisitos… (Markdown)',
          ),
          CommentsTab(workspace: ws, selection: selection),
          FilesTab(workspace: ws),
          FolderTab(workspace: ws),
        ],
      ),
    );
  }
}

class _TabButton extends StatelessWidget {
  const _TabButton({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.badge = 0,
    this.glyph,
    this.compact = false,
    this.tooltip,
  });
  final IconData icon;

  /// Painted instead of [icon] (doesn't depend on the icon font).
  final GlyphKind? glyph;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final int badge;
  final bool compact;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = selected ? theme.colorScheme.onSurface : theme.colorScheme.onSurfaceVariant;
    final showLabel = selected || !compact;
    return Tooltip(
      message: tooltip ?? label,
      waitDuration: const Duration(milliseconds: 500),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          height: 40,
          padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 10),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: selected ? color : Colors.transparent, width: 2)),
          ),
          child: Row(
            children: [
              glyph == null ? Icon(icon, size: 16, color: color) : Glyph(glyph!, size: 16, color: color, stroke: 1.4),
              if (showLabel) ...[
                const SizedBox(width: 6),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: selected ? null : color,
                  ),
                ),
              ],
              if (badge > 0) ...[
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text('$badge', style: TextStyle(fontSize: 11, color: theme.colorScheme.onSurfaceVariant)),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
