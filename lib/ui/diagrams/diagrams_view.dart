import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/diagram.dart';
import '../../state/workspace_controller.dart';
import '../../theme/app_themes.dart';
import '../../theme/diff_theme.dart';
import '../common/dialogs.dart';
import '../common/platform_keys.dart';
import 'diagram_viewport.dart';

/// "Diagramas": how the code is structured or how a flow works, as
/// flowcharts and sequence diagrams written in Mermaid. Only graphics: the
/// source is edited in a side panel that is hidden by default.
///
/// Drawn over the diff area only, like the references panel: the left panel
/// (context, comments, files) and the notes stay usable beside it.
class DiagramsView extends StatefulWidget {
  const DiagramsView({super.key, required this.workspace});
  final WorkspaceController workspace;

  @override
  State<DiagramsView> createState() => _DiagramsViewState();
}

class _DiagramsViewState extends State<DiagramsView> {
  bool _editing = false;
  int _fit = 0;

  WorkspaceController get ws => widget.workspace;

  void _new(DiagramKind kind) {
    final flow = kind == DiagramKind.flowchart;
    final n = ws.diagrams.length + 1;
    ws.addDiagram(flow ? 'Flujo $n' : 'Secuencia $n', flow ? flowchartTemplate : sequenceTemplate);
    setState(() {
      _editing = true;
      _fit++;
    });
  }

  Future<void> _rename(ReviewDiagram d) async {
    final t = await promptText(context, title: 'Renombrar diagrama', initial: d.title, label: 'Título');
    if (t != null) ws.renameDiagram(d.id, t);
  }

  Future<void> _delete(ReviewDiagram d) async {
    final ok = await confirmDialog(context, title: 'Eliminar diagrama', message: '¿Eliminar «${d.title}»?');
    if (ok) ws.deleteDiagram(d.id);
  }

  void _duplicate(ReviewDiagram d) {
    ws.addDiagram('${d.title} (copia)', d.source);
    setState(() => _fit++);
  }

  void _copySource(ReviewDiagram d) {
    Clipboard.setData(ClipboardData(text: d.source));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Código Mermaid copiado al portapapeles'),
        behavior: SnackBarBehavior.floating,
        width: 380,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final current = ws.selectedDiagram;
    return Material(
      color: context.diffTheme.codeBg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Header(
            workspace: ws,
            current: current,
            editing: _editing,
            onNew: _new,
            onSelect: (d) {
              ws.selectDiagram(d.id);
              setState(() => _fit++);
            },
            onToggleEditor: current == null ? null : () => setState(() => _editing = !_editing),
            onRename: _rename,
            onDelete: _delete,
            onDuplicate: _duplicate,
            onCopySource: _copySource,
          ),
          Expanded(
            child: current == null
                ? _Empty(onNew: _new)
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_editing) ...[
                        SizedBox(
                          width: 380,
                          child: _SourceEditor(
                            key: ValueKey('editor-${current.id}'),
                            diagram: current,
                            // The controller saves without notifying on every
                            // keystroke: only this view repaints.
                            onChanged: (s) => setState(() => ws.setDiagramSource(current.id, s)),
                            onClose: () => setState(() => _editing = false),
                          ),
                        ),
                        const VerticalDivider(width: 1),
                      ],
                      Expanded(
                        child: ClipRect(
                          child: DiagramViewport(
                            key: ValueKey('viewport-${current.id}'),
                            source: current.source,
                            fitSignal: _fit,
                          ),
                        ),
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.workspace,
    required this.current,
    required this.editing,
    required this.onNew,
    required this.onSelect,
    required this.onToggleEditor,
    required this.onRename,
    required this.onDelete,
    required this.onDuplicate,
    required this.onCopySource,
  });

  final WorkspaceController workspace;
  final ReviewDiagram? current;
  final bool editing;
  final ValueChanged<DiagramKind> onNew;
  final ValueChanged<ReviewDiagram> onSelect;
  final VoidCallback? onToggleEditor;
  final ValueChanged<ReviewDiagram> onRename, onDelete, onDuplicate, onCopySource;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final d = current;
    return Container(
      height: 42,
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        border: Border(bottom: BorderSide(color: theme.dividerColor)),
      ),
      padding: const EdgeInsets.only(left: 12, right: 6),
      child: Row(
        children: [
          Icon(Icons.schema_outlined, size: 18, color: muted),
          const SizedBox(width: 6),
          Text('Diagramas', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
          const SizedBox(width: 12),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final x in workspace.diagrams)
                    _DiagramTab(diagram: x, selected: x.id == d?.id, onTap: () => onSelect(x)),
                  MenuAnchor(
                    alignmentOffset: const Offset(0, 4),
                    menuChildren: [
                      MenuItemButton(
                        leadingIcon: const Icon(Icons.account_tree_outlined, size: 16),
                        onPressed: () => onNew(DiagramKind.flowchart),
                        child: const Text('Diagrama de flujo'),
                      ),
                      MenuItemButton(
                        leadingIcon: const Icon(Icons.swap_horiz, size: 16),
                        onPressed: () => onNew(DiagramKind.sequence),
                        child: const Text('Diagrama de secuencia'),
                      ),
                    ],
                    builder: (context, ctrl, _) => IconButton(
                      tooltip: 'Nuevo diagrama',
                      iconSize: 18,
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.add),
                      onPressed: () => ctrl.isOpen ? ctrl.close() : ctrl.open(),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (d != null) ...[
            const SizedBox(width: 8),
            TextButton.icon(
              style: TextButton.styleFrom(
                visualDensity: const VisualDensity(horizontal: -2, vertical: -3),
                foregroundColor: editing ? theme.colorScheme.primary : null,
              ),
              onPressed: onToggleEditor,
              icon: const Icon(Icons.code, size: 16),
              label: Text(editing ? 'Ocultar código' : 'Código'),
            ),
            MenuAnchor(
              alignmentOffset: const Offset(0, 4),
              menuChildren: [
                MenuItemButton(
                  leadingIcon: const Icon(Icons.edit_outlined, size: 16),
                  onPressed: () => onRename(d),
                  child: const Text('Renombrar'),
                ),
                MenuItemButton(
                  leadingIcon: const Icon(Icons.copy_all_outlined, size: 16),
                  onPressed: () => onDuplicate(d),
                  child: const Text('Duplicar'),
                ),
                MenuItemButton(
                  leadingIcon: const Icon(Icons.content_copy, size: 16),
                  onPressed: () => onCopySource(d),
                  child: const Text('Copiar código Mermaid'),
                ),
                const Divider(),
                MenuItemButton(
                  leadingIcon: Icon(Icons.delete_outline, size: 16, color: theme.colorScheme.error),
                  onPressed: () => onDelete(d),
                  child: Text('Eliminar', style: TextStyle(color: theme.colorScheme.error)),
                ),
              ],
              builder: (context, ctrl, _) => IconButton(
                tooltip: 'Más acciones',
                iconSize: 18,
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.more_horiz),
                onPressed: () => ctrl.isOpen ? ctrl.close() : ctrl.open(),
              ),
            ),
          ],
          IconButton(
            tooltip: 'Cerrar (Esc · ${shortcutLabel('D')})',
            iconSize: 18,
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.close),
            onPressed: workspace.closeDiagrams,
          ),
        ],
      ),
    );
  }
}

class _DiagramTab extends StatelessWidget {
  const _DiagramTab({required this.diagram, required this.selected, required this.onTap});
  final ReviewDiagram diagram;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fg = selected ? theme.colorScheme.onSurface : theme.colorScheme.onSurfaceVariant;
    final icon = switch (diagram.kind) {
      DiagramKind.flowchart => Icons.account_tree_outlined,
      DiagramKind.sequence => Icons.swap_horiz,
      DiagramKind.unknown => Icons.help_outline,
    };
    return Padding(
      padding: const EdgeInsets.only(right: 4),
      child: Tooltip(
        message: diagram.title,
        waitDuration: const Duration(milliseconds: 700),
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(maxWidth: 220),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: selected ? theme.colorScheme.surfaceContainerHigh : null,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: selected ? theme.dividerColor : Colors.transparent),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 15, color: fg),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    diagram.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                      color: fg,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Mermaid source of the selected diagram; the drawing updates as you type.
class _SourceEditor extends StatefulWidget {
  const _SourceEditor({super.key, required this.diagram, required this.onChanged, required this.onClose});
  final ReviewDiagram diagram;
  final ValueChanged<String> onChanged;
  final VoidCallback onClose;

  @override
  State<_SourceEditor> createState() => _SourceEditorState();
}

class _SourceEditorState extends State<_SourceEditor> {
  late final TextEditingController _ctrl = TextEditingController(text: widget.diagram.source);

  @override
  void didUpdateWidget(_SourceEditor old) {
    super.didUpdateWidget(old);
    // Rewritten elsewhere (e.g. by the MCP server) while open.
    final s = widget.diagram.source;
    if (s != old.diagram.source && s != _ctrl.text) {
      _ctrl.value = TextEditingValue(
        text: s,
        selection: TextSelection.collapsed(offset: s.length),
      );
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return Material(
      color: theme.colorScheme.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 4, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Mermaid · flowchart / graph o sequenceDiagram',
                    style: TextStyle(fontSize: 11.5, color: muted),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                IconButton(
                  tooltip: 'Ocultar código',
                  iconSize: 16,
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.chevron_left),
                  onPressed: widget.onClose,
                ),
              ],
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
              child: TextField(
                controller: _ctrl,
                onChanged: widget.onChanged,
                maxLines: null,
                expands: true,
                autofocus: true,
                textAlignVertical: TextAlignVertical.top,
                style: TextStyle(
                  fontFamily: monoFamily,
                  fontFamilyFallback: monoFallback,
                  fontSize: 12.5,
                  height: 1.45,
                ),
                decoration: const InputDecoration(
                  hintText: 'flowchart TD\n  A[Inicio] --> B{¿Condición?}\n  B -- sí --> C[Fin]',
                  contentPadding: EdgeInsets.all(10),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.onNew});
  final ValueChanged<DiagramKind> onNew;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.schema_outlined, size: 56, color: muted),
            const SizedBox(height: 12),
            Text('Esta review no tiene diagramas', style: theme.textTheme.titleMedium),
            const SizedBox(height: 6),
            Text(
              'Dibuja cómo está estructurado el código o cómo funciona un flujo, con un diagrama de flujo o de '
              'secuencia (sintaxis Mermaid). Claude también puede crearlos con el servidor MCP.',
              textAlign: TextAlign.center,
              style: TextStyle(color: muted, height: 1.4),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                FilledButton.icon(
                  onPressed: () => onNew(DiagramKind.flowchart),
                  icon: const Icon(Icons.account_tree_outlined),
                  label: const Text('Diagrama de flujo'),
                ),
                OutlinedButton.icon(
                  onPressed: () => onNew(DiagramKind.sequence),
                  icon: const Icon(Icons.swap_horiz),
                  label: const Text('Diagrama de secuencia'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
