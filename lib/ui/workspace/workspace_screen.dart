import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app_scope.dart';
import '../../models/app_settings.dart';
import '../../models/review.dart';
import '../../state/code_selection.dart';
import '../../state/diff_search.dart';
import '../../state/review_export.dart';
import '../../state/selection_controller.dart';
import '../../state/view_history.dart';
import '../../state/workspace_controller.dart';
import '../comments/comment_actions.dart';
import '../common/dialogs.dart';
import '../common/markdown_panel.dart';
import '../diff/comment_callbacks.dart';
import '../diff/comment_composer.dart';
import '../diagrams/diagrams_view.dart';
import '../diff/panes_view.dart';
import '../finalize/finalize_screen.dart';
import '../references/references_panel.dart';
import '../shell/title_bar.dart';

import 'add_patch_dialog.dart';
import 'file_tab_bar.dart';
import 'file_view.dart';
import 'folder_file_picker.dart';
import 'left_panel.dart';
import 'patch_tab_bar.dart';
import 'search_bar.dart';
import 'side_panel.dart';
import '../common/platform_keys.dart';

class WorkspaceScreen extends StatefulWidget {
  const WorkspaceScreen({super.key, required this.reviewId});
  final String reviewId;

  @override
  State<WorkspaceScreen> createState() => _WorkspaceScreenState();
}

class _WorkspaceScreenState extends State<WorkspaceScreen> {
  WorkspaceController? _ws;
  final SelectionController _selection = SelectionController();
  final DiffSearchController _search = DiffSearchController();
  final CodeSelection _codeSelection = CodeSelection();
  bool _notFound = false;
  late final AppScope _scope = AppScope.of(context);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_ws == null && !_notFound) _load();
  }

  Future<void> _load() async {
    final scope = _scope;
    final review = await scope.reviewRepo.load(widget.reviewId);
    if (!mounted) return;
    if (review == null) {
      setState(() => _notFound = true);
      return;
    }
    final ws = WorkspaceController(
      repo: scope.reviewRepo,
      review: review,
      highlight: scope.settings.settings.syntaxHighlight,
      // Keep the sidebar (titles, counts) in sync with saved changes.
      onSaved: scope.reviews.refresh,
    );
    scope.settings.addListener(_onSettings);
    ws.addListener(_onWorkspace);
    setState(() => _ws = ws);
  }

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  /// Keeps search results in sync with the visible patches.
  void _onWorkspace() => _search.sync(_ws!);

  /// Ctrl+P with a file of the folder open: pick another file of the folder.
  Future<void> _openFolderFile(WorkspaceController ws) async {
    final root = ws.folder;
    if (root == null) return;
    final rel = await showFolderFilePicker(context, root);
    if (rel == null || !mounted || ws.folder != root) return;
    ws.openFile('$root${Platform.pathSeparator}${rel.replaceAll('/', Platform.pathSeparator)}');
  }

  /// Opens the search; a single-line code selection becomes the query and
  /// the search lands on that very occurrence.
  void _openSearch(WorkspaceController ws) {
    // The code selection belongs to the diff, not to an opened file.
    final sel = ws.openedFile != null ? '' : _codeSelection.text;
    if (sel.isNotEmpty && !sel.contains('\n') && sel.trim().isNotEmpty) {
      _search.show(prefill: sel);
      _search.setQuery(ws, sel);
      _search.sync(ws);
      final key = _codeSelection.startKey;
      if (key == null || !_search.selectAt(key, _codeSelection.startCol)) {
        final m = _search.step(1);
        if (m != null) ws.revealMatch(m.key, column: m.start);
      }
      return;
    }
    _search.show();
    _search.sync(ws);
  }

  /// Global workspace shortcuts. A keyboard handler (rather than Shortcuts)
  /// so they work wherever the focus is, including inside the text editors.
  bool _onKey(KeyEvent e) {
    final ws = _ws;
    if (e is! KeyDownEvent || ws == null || ws.finalizing || !mounted) return false;
    // Not while a dialog or menu is on top.
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return false;
    final hk = HardwareKeyboard.instance;
    // Esc closes the view over the diff (a file of the folder, the diagrams,
    // the references panel), wherever the focus is, going back to the one
    // that was showing before it. With files open it first closes the search
    // bar, then the tab on screen.
    if (ws.page is! DiffPage &&
        e.logicalKey == LogicalKeyboardKey.escape &&
        !hk.isControlPressed &&
        !hk.isShiftPressed &&
        !hk.isAltPressed &&
        !hk.isMetaPressed) {
      if (ws.openedFile != null && _search.isOpen) {
        _search.hide();
      } else {
        ws.back();
      }
      return true;
    }
    if (!isOnlyPrimaryModifierPressed) return false;
    switch (e.logicalKey) {
      case LogicalKeyboardKey.keyF:
        // The diff (and so its search) is covered by the references panel.
        // An opened file of the folder is searched instead of the patches.
        if (ws.openedFile == null && (ws.patches.isEmpty || ws.referencesOpen || ws.diagramsOpen)) return false;
        _openSearch(ws);
      case LogicalKeyboardKey.keyD:
        ws.toggleDiagrams();
      case LogicalKeyboardKey.keyL:
        ws.toggleLeft();
      case LogicalKeyboardKey.keyR:
        ws.toggleRight();
      case LogicalKeyboardKey.keyE:
        ws.toggleLeftTab(WorkspaceController.tabFiles);
      case LogicalKeyboardKey.keyG:
        // macOS: with the search bar open, ⌘G is "next match" (search bar).
        if (isMacOS && _search.isOpen) return false;
        ws.toggleLeftTab(WorkspaceController.tabDiff);
      case LogicalKeyboardKey.keyP:
        if (ws.openedFile != null) {
          _openFolderFile(ws);
        } else if (ws.referencesOpen || ws.diagramsOpen || !ws.openFileMenu()) {
          return false;
        }
      default:
        return false;
    }
    return true;
  }

  void _onSettings() => _ws?.setHighlight(_scope.settings.settings.syntaxHighlight);

  @override
  void dispose() {
    final scope = _scope;
    HardwareKeyboard.instance.removeHandler(_onKey);
    scope.settings.removeListener(_onSettings);
    final ws = _ws;
    if (ws != null) {
      ws.removeListener(_onWorkspace);
      ws.flush().then((_) => scope.reviews.refresh());
      ws.dispose();
    }
    _selection.dispose();
    _search.dispose();
    _codeSelection.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------- actions

  Future<void> _addPatch() async {
    final ws = _ws!;
    final r = await showDialog<NewPatch>(
      context: context,
      builder: (_) => AddPatchDialog(suggestedName: ws.suggestedPatchName),
    );
    if (r != null) ws.addPatch(r.name, r.raw);
  }

  Future<void> _renamePatch(PatchEntry p) async {
    final name = await promptText(context, title: 'Renombrar patch', initial: p.name);
    if (name != null) _ws!.renamePatch(p.id, name);
  }

  Future<void> _deletePatch(PatchEntry p) async {
    final n = _ws!.comments.where((c) => c.anchors.any((a) => a.patchId == p.id)).length;
    final ok = await confirmDialog(
      context,
      title: 'Eliminar patch ${p.name}',
      message: n == 0 ? '¿Eliminar este patch?' : '¿Eliminar este patch? $n comentario(s) apuntan a sus líneas.',
    );
    if (!ok) return;
    _selection.removeWhere((k) => k.$1 == p.id);
    _ws!.removePatch(p.id);
  }

  void _editComment(ReviewComment c) => _selection.setSelection(_ws!.keysFor(c), editing: c.id);

  CommentCallbacks _callbacks() {
    final actions = CommentActions(context, _ws!);
    return CommentCallbacks(
      edit: _editComment,
      delete: (c) => actions.delete(
        c,
        afterDelete: () {
          if (_selection.editingCommentId == c.id) _selection.clear();
        },
      ),
      copy: (c, patchId) => actions.copyOne(c, patchId: patchId),
      copyLocation: (c, patchId) => actions.copyLocation(c, patchId: patchId),
      toggleDismissed: actions.toggleDismissed,
    );
  }

  void _openFinalize() {
    _selection.clear();
    _ws!.openFinalize();
  }

  /// From the "Finalizar review" screen: jumps into the diff (which closes
  /// every view over it, that screen included).
  void _openInDiff(ReviewComment c, String patchId) {
    final ws = _ws!;
    final k = ws.firstKeyOf(c, patchId) ?? ws.firstKeyOf(c);
    if (k != null) ws.reveal(k, showComment: c.id);
    _selection.setSelection(ws.keysFor(c), editing: c.id);
  }

  Future<void> _renameReview() async {
    final t = await promptText(context, title: 'Renombrar review', initial: _ws!.review.title, label: 'Título');
    if (t != null) _ws!.rename(t);
  }

  void _copyMarkdown() {
    final settings = AppScope.of(context).settings;
    Clipboard.setData(ClipboardData(text: exportReviewMarkdown(_ws!.review, settings.labelById)));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Resumen en Markdown copiado al portapapeles'),
        behavior: SnackBarBehavior.floating,
        width: 420,
      ),
    );
  }

  // ------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    if (_notFound) {
      return const Column(
        children: [
          AppTopBar(),
          Expanded(child: Center(child: Text('No se encontró la review'))),
        ],
      );
    }
    final ws = _ws;
    if (ws == null) {
      return const Column(
        children: [
          AppTopBar(),
          Expanded(child: Center(child: CircularProgressIndicator())),
        ],
      );
    }
    final settings = _scope.settings;

    return ListenableBuilder(
      listenable: Listenable.merge([ws, settings]),
      builder: (context, _) {
        if (ws.finalizing) {
          return FinalizeScreen(workspace: ws, onClose: ws.closeFinalize, onOpenInDiff: _openInDiff);
        }
        final mode = settings.settings.diffMode;
        final theme = Theme.of(context);
        return CallbackShortcuts(
          bindings: {const SingleActivator(LogicalKeyboardKey.escape): _selection.clear},
          child: Focus(
            autofocus: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AppTopBar(
                  title: Tooltip(
                    message: 'Renombrar',
                    child: InkWell(
                      onTap: _renameReview,
                      borderRadius: BorderRadius.circular(6),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                        child: Text(ws.review.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                      ),
                    ),
                  ),
                  actions: [
                    SegmentedButton<DiffMode>(
                      showSelectedIcon: false,
                      style: ButtonStyle(
                        visualDensity: const VisualDensity(horizontal: -2, vertical: -3),
                        textStyle: WidgetStatePropertyAll(theme.textTheme.labelMedium),
                        padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 10)),
                      ),
                      segments: const [
                        ButtonSegment(
                          value: DiffMode.unified,
                          icon: Icon(Icons.view_agenda_outlined, size: 15),
                          label: Text('Unificada'),
                        ),
                        ButtonSegment(
                          value: DiffMode.split,
                          icon: Icon(Icons.vertical_split_outlined, size: 15),
                          label: Text('Dividida'),
                        ),
                      ],
                      selected: {mode},
                      onSelectionChanged: (s) => settings.setDiffMode(s.first),
                    ),
                    const SizedBox(width: 6),
                    TitleBarIconButton(
                      tooltip: 'Buscar (${shortcutLabel('F')})',
                      icon: const Icon(Icons.search),
                      onPressed: ws.patches.isEmpty && ws.openedFile == null ? null : () => _openSearch(ws),
                    ),
                    TitleBarIconButton(
                      tooltip: ws.allCommentsHidden ? 'Mostrar todos los comentarios' : 'Ocultar todos los comentarios',
                      selected: ws.allCommentsHidden,
                      icon: Icon(ws.allCommentsHidden ? Icons.comments_disabled_outlined : Icons.comment_outlined),
                      onPressed: ws.comments.isEmpty ? null : ws.toggleAllComments,
                    ),
                    TitleBarIconButton(
                      tooltip: 'Copiar resumen (Markdown)',
                      icon: const Icon(Icons.ios_share),
                      onPressed: _copyMarkdown,
                    ),
                    TitleBarIconButton(
                      tooltip: ws.diagramsOpen
                          ? 'Ocultar diagramas (${shortcutLabel('D')})'
                          : 'Diagramas de flujo y de secuencia (${shortcutLabel('D')})',
                      selected: ws.diagramsOpen,
                      icon: Icon(ws.diagramsOpen ? Icons.schema : Icons.schema_outlined),
                      onPressed: ws.toggleDiagrams,
                    ),
                    TitleBarIconButton(
                      tooltip: ws.leftOpen
                          ? 'Ocultar panel izquierdo (${shortcutLabel('L')})'
                          : 'Mostrar contexto, comentarios y archivos (${shortcutLabel('L')})',
                      selected: ws.leftOpen,
                      icon: Icon(ws.leftOpen ? Icons.forum : Icons.forum_outlined),
                      onPressed: ws.toggleLeft,
                    ),
                    TitleBarIconButton(
                      tooltip: ws.rightOpen ? 'Ocultar notas (${shortcutLabel('R')})' : 'Mostrar notas (${shortcutLabel('R')})',
                      selected: ws.rightOpen,
                      icon: Icon(ws.rightOpen ? Icons.sticky_note_2 : Icons.sticky_note_2_outlined),
                      onPressed: ws.toggleRight,
                    ),
                    const SizedBox(width: 6),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        visualDensity: const VisualDensity(horizontal: -2, vertical: -3),
                        textStyle: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w600),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                      ),
                      onPressed: _openFinalize,
                      icon: const Icon(Icons.task_alt, size: 16),
                      label: const Text('Finalizar review'),
                    ),
                  ],
                ),
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      LeftPanel(workspace: ws, selection: _selection),
                      Expanded(child: _center(ws, mode)),
                      SidePanel(
                        header: const PanelTitle(icon: Icons.sticky_note_2_outlined, title: 'Notas'),
                        rail: SimpleRail(
                          icon: Icons.sticky_note_2_outlined,
                          title: 'Notas',
                          onTap: ws.toggleRight,
                          isLeft: false,
                        ),
                        side: AxisDirection.right,
                        open: ws.rightOpen,
                        onToggle: ws.toggleRight,
                        initialWidth: 320,
                        child: MarkdownPanel(
                          initialText: ws.review.notesMarkdown,
                          onChanged: ws.setNotes,
                          hint: 'Tus anotaciones libres (Markdown)',
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// What [WorkspaceController.page] says: the diff area, or the
  /// references panel (Ctrl+click on a comment) or the diagrams view drawn
  /// over it, or a file of the folder in its place. Under the references and
  /// the diagrams the diff stays mounted, only inert, so closing them leaves
  /// every pane (collapsed files, composer text) exactly as it was. Views
  /// that are unmounted get their scroll back from the workspace's
  /// [WorkspaceController.scrollMemory]. The left panel and the notes stay
  /// usable beside them.
  Widget _center(WorkspaceController ws, DiffMode mode) {
    final page = ws.page;
    // A file of the folder replaces the diff (which is unmounted).
    if (page is FilePage) return _fileArea(ws);
    final over = switch (page) {
      ReferencesPage() => switch (ws.referencesComment) {
        final c? => ReferencesPanel(key: ValueKey('references/${c.id}'), workspace: ws, comment: c),
        null => null,
      },
      DiagramsPage() => DiagramsView(key: const ValueKey('diagrams'), workspace: ws),
      _ => null,
    };
    return Stack(
      children: [
        Positioned.fill(child: _inert(over != null, _diffArea(ws, mode))),
        if (over != null) Positioned.fill(child: over),
      ],
    );
  }

  /// Keeps [child] mounted but out of reach (focus, pointer, animations).
  Widget _inert(bool covered, Widget child) => ExcludeFocus(
    excluding: covered,
    child: IgnorePointer(
      ignoring: covered,
      child: TickerMode(enabled: !covered, child: child),
    ),
  );

  /// The open files of the "Archivos" folder: their tabs, the search bar
  /// and the current one.
  Widget _fileArea(WorkspaceController ws) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      FileTabBar(workspace: ws),
      ListenableBuilder(
        listenable: _search,
        builder: (context, _) =>
            _search.isOpen ? DiffSearchBar(search: _search, workspace: ws) : const SizedBox.shrink(),
      ),
      Expanded(
        // A new State per tab (and per re-read): the one closed saves its scroll and
        // the one opened starts where it was left (see ScrollMemory).
        child: FileView(key: ValueKey('file/${ws.openedFileVersion}'), workspace: ws, search: _search),
      ),
    ],
  );

  Widget _diffArea(WorkspaceController ws, DiffMode mode) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PatchTabBar(workspace: ws, onAdd: _addPatch, onRename: _renamePatch, onDelete: _deletePatch),
        ListenableBuilder(
          listenable: _search,
          builder: (context, _) => _search.isOpen && ws.patches.isNotEmpty
              ? DiffSearchBar(search: _search, workspace: ws)
              : const SizedBox.shrink(),
        ),
        Expanded(
          child: ws.patches.isEmpty
              ? _NoPatches(onAdd: _addPatch)
              : Stack(
                  children: [
                    Positioned.fill(
                      child: PanesView(
                        workspace: ws,
                        selection: _selection,
                        mode: mode,
                        callbacks: _callbacks(),
                        search: _search,
                        codeSelection: _codeSelection,
                      ),
                    ),
                    ListenableBuilder(
                      listenable: _selection,
                      builder: (context, _) {
                        if (_selection.isEmpty) return const SizedBox.shrink();
                        return Positioned(
                          left: 16,
                          right: 16,
                          bottom: 16,
                          child: Center(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 760),
                              // Hidden (not removed, so typed text survives a
                              // Ctrl+drag) while a range is being dragged.
                              child: Offstage(
                                offstage: _selection.isDragging,
                                child: CommentComposer(
                                  key: ValueKey('composer-${_selection.session}'),
                                  workspace: ws,
                                  selection: _selection,
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                ),
        ),
      ],
    );
  }
}

class _NoPatches extends StatelessWidget {
  const _NoPatches({required this.onAdd});
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.difference_outlined, size: 56, color: muted),
          const SizedBox(height: 12),
          Text('Esta review no tiene patches', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
          Text(
            'Agrega la salida de git diff / git format-patch. Cada patch se abre en su propia pestaña.',
            style: TextStyle(color: muted),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(onPressed: onAdd, icon: const Icon(Icons.add), label: const Text('Agregar patch')),
        ],
      ),
    );
  }
}
